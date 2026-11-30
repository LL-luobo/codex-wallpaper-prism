using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace CodexPrism
{
    // Only the supplied, process-owned wallpaper HWND is ever modified.
    // Tick and Dispose must run on the window's UI thread.
    public sealed class PrismWindowSession : IDisposable
    {
        private const int ExStyle = -20;
        private const int Child = 0x40000000;
        private const int Topmost = 0x00000008;
        private const int Transparent = 0x00000020;
        private const int ToolWindow = 0x00000080;
        private const int AppWindow = 0x00040000;
        private const int Layered = 0x00080000;
        private const int NoActivate = 0x08000000;
        private const uint NoSize = 1, NoMove = 2, NoZOrder = 4;
        private const uint NoFocus = 0x10, Show = 0x40, HideWindow = 0x80, NoOwnerZOrder = 0x200;
        private const uint Previous = 3, Owner = 4;
        private static readonly uint OwnProcessId = (uint)Process.GetCurrentProcess().Id;
        private readonly IntPtr wallpaper;
        private readonly uint nativeThread;
        private readonly int originalStyle;
        private readonly IntPtr hiddenOwner;
        private readonly Action<double> setPixelOpacity;
        private bool disposed;
        private int lastAlpha = -1;
        private long nextSearch;
        private IntPtr cachedTarget;
        public bool Active { get; private set; }
        public IntPtr TargetHandle { get { return cachedTarget; } }

        // For a WPF Window use AllowsTransparency=true, WindowStyle=None, and
        // pass a setter for Window.Opacity. WPF owns its per-pixel alpha surface.
        public PrismWindowSession(IntPtr wallpaperHandle, Action<double> setPixelOpacity)
        {
            uint pid;
            nativeThread = GetWindowThreadProcessId(wallpaperHandle, out pid);
            if (nativeThread == 0 || nativeThread != GetCurrentThreadId() || pid != OwnProcessId)
                throw new ArgumentException("Create the wallpaper window on the calling UI thread.");
            wallpaper = wallpaperHandle;
            if (setPixelOpacity == null) throw new ArgumentNullException("setPixelOpacity");
            this.setPixelOpacity = setPixelOpacity;
            originalStyle = GetWindowLong(wallpaper, ExStyle);
            if ((GetWindowLong(wallpaper, -16) & Child) != 0 || (originalStyle & Topmost) != 0)
                throw new ArgumentException("Use a top-level wallpaper window with Topmost disabled.");
            // WPF creates a hidden owner for ShowInTaskbar=false. An owned window
            // follows its owner's z-order, which would interfere with tracking Codex.
            hiddenOwner = GetWindow(wallpaper, Owner);
            if (hiddenOwner != IntPtr.Zero && (IsWindowVisible(hiddenOwner) ||
                GetWindowThreadProcessId(hiddenOwner, out pid) != nativeThread || pid != OwnProcessId))
                throw new ArgumentException("Create the wallpaper without a visible owner window.");
            if ((originalStyle & Layered) == 0)
                throw new ArgumentException("Enable AllowsTransparency on the wallpaper before creating its HWND.");
            HideWallpaper();
            int style = (originalStyle & ~AppWindow) | Layered | Transparent | ToolWindow | NoActivate;
            SetStyle(wallpaper, style);
            if (hiddenOwner != IntPtr.Zero)
            {
                SetOwner(wallpaper, IntPtr.Zero);
                if (GetWindow(wallpaper, Owner) != IntPtr.Zero)
                {
                    SetStyle(wallpaper, originalStyle);
                    throw new InvalidOperationException("Could not release the wallpaper's hidden WPF owner.");
                }
            }
        }

        // Public read-only diagnostic. Prefer the foreground main window, then search in z-order.
        public static IntPtr FindTarget()
        {
            IntPtr foreground = GetForegroundWindow();
            if (IsTarget(foreground)) return foreground;
            IntPtr found = IntPtr.Zero;
            EnumWindows(delegate(IntPtr candidate, IntPtr unused)
            {
                if (!IsTarget(candidate)) return true;
                found = candidate;
                return false;
            }, IntPtr.Zero);
            return found;
        }

        public static string DescribeTarget()
        {
            IntPtr target = FindTarget();
            if (target == IntPtr.Zero) return "No visible Microsoft Store Codex main window on this desktop.";
            uint pid;
            GetWindowThreadProcessId(target, out pid);
            return String.Format("OpenAI.Codex desktop | HWND 0x{0:X} | PID {1}", target.ToInt64(), pid);
        }

        // 82 means the original Codex surface retains 82% of the blend. 100 hides the overlay.
        public string Tick(int opacityPercent)
        {
            if (disposed) throw new ObjectDisposedException("PrismWindowSession");
            if (GetCurrentThreadId() != nativeThread) throw new InvalidOperationException("Call Tick on the wallpaper UI thread.");
            if (opacityPercent < 0 || opacityPercent > 100) throw new ArgumentOutOfRangeException("opacityPercent");
            if (opacityPercent == 100) return Hide("Transparent");

            IntPtr foreground = GetForegroundWindow();
            if (foreground != cachedTarget && IsTarget(foreground)) cachedTarget = foreground;
            if (!IsTarget(cachedTarget))
            {
                cachedTarget = IntPtr.Zero;
                long now = Stopwatch.GetTimestamp();
                if (now >= nextSearch)
                {
                    cachedTarget = FindTarget();
                    nextSearch = now + Stopwatch.Frequency / 2;
                }
            }
            if (cachedTarget == IntPtr.Zero) return Hide("Waiting for Codex");
            if ((GetWindowLong(cachedTarget, ExStyle) & Topmost) != 0) return Hide("Codex is set to always on top");

            IntPtr previousDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
            try
            {
                Rect bounds;
                if (GetFrameBounds(cachedTarget, 9, out bounds, Marshal.SizeOf(typeof(Rect))) != 0 ||
                    bounds.Right <= bounds.Left || bounds.Bottom <= bounds.Top)
                    return Hide("Waiting for Codex window bounds");

                byte alpha = (byte)Math.Round((100 - opacityPercent) * 255.0 / 100);
                if (lastAlpha != alpha)
                {
                    setPixelOpacity(alpha / 255.0);
                    lastAlpha = alpha;
                }

                if (!TryPlaceWallpaper(cachedTarget, bounds))
                {
                    // A drop can change foreground and z-order while we are reading
                    // them. Retry from a fresh snapshot before changing visibility or playback.
                    if (!IsTarget(cachedTarget) || (GetWindowLong(cachedTarget, ExStyle) & Topmost) != 0 ||
                        !TryPlaceWallpaper(cachedTarget, bounds))
                        return Hide("Waiting for Codex window order");
                }
                Active = true;
                return "Active";
            }
            finally
            {
                if (previousDpi != IntPtr.Zero) SetThreadDpiAwarenessContext(previousDpi);
            }
        }

        private bool TryPlaceWallpaper(IntPtr target, Rect bounds)
        {
            IntPtr foreground = GetForegroundWindow();
            IntPtr above = GetWindow(target, Previous);
            Rect current;
            bool known = GetWindowRect(wallpaper, out current);
            bool sameOrigin = known && current.Left == bounds.Left && current.Top == bounds.Top;
            int width = bounds.Right - bounds.Left, height = bounds.Bottom - bounds.Top;
            bool sameSize = known && current.Right - current.Left == width && current.Bottom - current.Top == height;
            bool visible = IsWindowVisible(wallpaper);
            if (sameOrigin && sameSize && visible && above == wallpaper) return true;

            uint flags = NoFocus | NoOwnerZOrder;
            if (sameOrigin) flags |= NoMove;
            if (sameSize) flags |= NoSize;
            if (!visible) flags |= Show;
            if (above == wallpaper) flags |= NoZOrder;
            // Use HWND_TOP at the boundary without promoting the wallpaper to topmost.
            else if (above != IntPtr.Zero && (GetWindowLong(above, ExStyle) & Topmost) != 0) above = IntPtr.Zero;
            return GetForegroundWindow() == foreground &&
                SetWindowPos(wallpaper, above, bounds.Left, bounds.Top, width, height, flags) &&
                GetWindow(target, Previous) == wallpaper;
        }

        private string Hide(string reason)
        {
            HideWallpaper();
            Active = false;
            return reason;
        }

        private void HideWallpaper()
        {
            if (IsWindowVisible(wallpaper))
                SetWindowPos(wallpaper, IntPtr.Zero, 0, 0, 0, 0, NoMove | NoSize | NoZOrder | NoFocus | HideWindow);
        }

        public void Dispose()
        {
            if (disposed) return;
            if (GetCurrentThreadId() != nativeThread) throw new InvalidOperationException("Dispose on the wallpaper UI thread.");
            disposed = true;
            Active = false;
            // A WPF Closed event can run after DestroyWindow. Never touch a reused HWND.
            uint pid;
            if (GetWindowThreadProcessId(wallpaper, out pid) != nativeThread || pid != OwnProcessId) return;
            HideWallpaper();
            SetStyle(wallpaper, originalStyle);
            if (hiddenOwner != IntPtr.Zero && GetWindowThreadProcessId(hiddenOwner, out pid) == nativeThread && pid == OwnProcessId)
                SetOwner(wallpaper, hiddenOwner);
            setPixelOpacity(1.0);
        }

        private static void SetOwner(IntPtr hwnd, IntPtr owner)
        {
            const int ownerIndex = -8;
            if (IntPtr.Size == 8) SetWindowLongPtr(hwnd, ownerIndex, owner);
            else SetWindowLong(hwnd, ownerIndex, owner.ToInt32());
        }

        private static void SetStyle(IntPtr hwnd, int style)
        {
            // A zero return can be the old style, so verify the resulting flags.
            SetWindowLong(hwnd, ExStyle, style);
            if (GetWindowLong(hwnd, ExStyle) != style) throw new Win32Exception(Marshal.GetLastWin32Error());
        }

        private static bool IsTarget(IntPtr candidate)
        {
            if (candidate == IntPtr.Zero || !IsWindowVisible(candidate) || IsIconic(candidate) ||
                GetWindow(candidate, Owner) != IntPtr.Zero || (GetWindowLong(candidate, -16) & Child) != 0 ||
                (GetWindowLong(candidate, ExStyle) & (NoActivate | ToolWindow)) != 0) return false;
            int cloaked;
            if (GetDwmInt(candidate, 14, out cloaked, sizeof(int)) != 0 || cloaked != 0) return false;
            StringBuilder className = new StringBuilder(64);
            if (GetClassName(candidate, className, className.Capacity) == 0 ||
                className.ToString() != "Chrome_WidgetWin_1") return false;
            StringBuilder title = new StringBuilder(128);
            if (GetWindowText(candidate, title, title.Capacity) == 0 ||
                title.ToString().StartsWith("DevTools", StringComparison.OrdinalIgnoreCase)) return false;
            uint pid;
            GetWindowThreadProcessId(candidate, out pid);
            return IsCodexDesktopProcess(pid);
        }

        private static bool IsCodexDesktopProcess(uint pid)
        {
            // Query the signed package identity via Windows, not the user-visible title
            // or a substring in an arbitrary executable path. Several Codex builds ship
            // app/ChatGPT.exe as their GUI, alongside an unrelated resources/codex.exe CLI.
            IntPtr process = OpenProcess(0x1000, false, pid);
            if (process == IntPtr.Zero) return false;
            try
            {
                uint familyLength = 256;
                StringBuilder family = new StringBuilder((int)familyLength);
                if (GetPackageFamilyName(process, ref familyLength, family) != 0 ||
                    !String.Equals(family.ToString(), "OpenAI.Codex_2p2nqsd0c76g0", StringComparison.OrdinalIgnoreCase)) return false;
                int length = 1024;
                StringBuilder path = new StringBuilder(length);
                if (!QueryFullProcessImageName(process, 0, path, ref length)) return false;
                string full = path.ToString();
                return full.EndsWith(@"\app\ChatGPT.exe", StringComparison.OrdinalIgnoreCase) ||
                       full.EndsWith(@"\app\Codex.exe", StringComparison.OrdinalIgnoreCase);
            }
            finally { CloseHandle(process); }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Rect { public int Left, Top, Right, Bottom; }
        private delegate bool WindowCallback(IntPtr hwnd, IntPtr param);
        [DllImport("user32.dll")] private static extern bool EnumWindows(WindowCallback callback, IntPtr param);
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr hwnd, uint cmd);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect value);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hwnd, StringBuilder value, int count);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hwnd, StringBuilder value, int count);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW", SetLastError = true)] private static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongW", SetLastError = true)] private static extern int SetWindowLong(IntPtr hwnd, int index, int value);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)] private static extern IntPtr SetWindowLongPtr(IntPtr hwnd, int index, IntPtr value);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
        [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] private static extern int GetDwmInt(IntPtr hwnd, int attribute, out int value, int size);
        [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] private static extern int GetFrameBounds(IntPtr hwnd, int attribute, out Rect value, int size);
        [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
        [DllImport("kernel32.dll")] private static extern IntPtr OpenProcess(uint desiredAccess, bool inherit, uint pid);
        [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern bool QueryFullProcessImageName(IntPtr process, uint flags, StringBuilder name, ref int count);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)] private static extern int GetPackageFamilyName(IntPtr process, ref uint count, StringBuilder name);
    }
}
