using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace CodexPrism
{
    // Host handles are used for geometry and z-order lookup only.
    public static class PrismDockNative
    {
        private const int ExStyle = -20, Topmost = 8, ToolWindow = 0x80, NoActivate = 0x08000000;
        private static readonly uint ProcessId = (uint)Process.GetCurrentProcess().Id;
        [StructLayout(LayoutKind.Sequential)]
        public struct Rect {
            public int Left, Top, Right, Bottom;
            public Rect Offset(int x, int y) {
                return new Rect { Left = Left + x, Right = Right + x, Top = Top + y, Bottom = Bottom + y };
            }
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct MonitorInfo { public int Size; public Rect Monitor, Work; public int Flags; }
        public sealed class Layout {
            public Rect Chip, Panel, Dialog;
            public int TitleBottom;
            public bool HasChip { get { return Chip.Right > Chip.Left; } }
        }
        private static IntPtr cachedCaptionHost;
        private static Rect cachedBand, cachedChip;
        private static int cachedTitleLength, cachedDpi;
        private static long nextCaptionCheck;

        public static void Prepare(IntPtr hwnd, bool interactiveChip)
        {
            RequireOwned(hwnd);
            int style = (GetWindowLong(hwnd, ExStyle) | ToolWindow) & ~0x40000;
            if (interactiveChip) style |= NoActivate;
            SetWindowLong(hwnd, ExStyle, style);
            if (GetWindowLong(hwnd, ExStyle) != style) throw new Win32Exception(Marshal.GetLastWin32Error());
            // WPF synthesizes an invisible taskbar owner. Release our own hidden owner
            // so coasting along Codex's z-order cannot reorder another application.
            IntPtr owner = GetWindow(hwnd, 4);
            if (owner != IntPtr.Zero && !IsWindowVisible(owner) && IsOurs(owner)) {
                if (IntPtr.Size == 8) SetWindowLongPtr(hwnd, -8, IntPtr.Zero);
                else SetWindowLong(hwnd, -8, 0);
            }
        }

        public static Layout GetLayout(IntPtr host, bool requireForeground)
        {
            if (host == IntPtr.Zero || !IsWindowVisible(host) || IsIconic(host) ||
                (GetWindowLong(host, ExStyle) & Topmost) != 0) return null;
            IntPtr foreground = GetForegroundWindow();
            if (requireForeground && foreground != host && !IsOurs(foreground)) return null;
            int cloaked;
            if (GetCloaked(host, 14, out cloaked, 4) != 0 || cloaked != 0) return null;
            IntPtr previousDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {
                Rect frame;
                MonitorInfo monitor = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
                if (GetBounds(host, 9, out frame, Marshal.SizeOf(typeof(Rect))) != 0 ||
                    !GetMonitorInfo(MonitorFromWindow(host, 2), ref monitor)) return null;
                int left = Math.Max(frame.Left, monitor.Work.Left);
                int right = Math.Min(frame.Right, monitor.Work.Right);
                int top = Math.Max(frame.Top, monitor.Work.Top);
                int bottom = Math.Min(frame.Bottom, monitor.Work.Bottom);
                int dpi = Math.Max(96, (int)GetDpiForWindow(host));
                double scale = dpi / 96.0;
                if (right - left < Px(200, scale) || bottom - top < Px(170, scale)) return null;

                int inset = Px(10, scale);
                int edge = right - inset;
                Rect band = GetCaptionBand(host, frame, dpi);
                int panelY = Math.Max(top + inset, band.Bottom + Px(6, scale));
                return new Layout {
                    Chip = FindCaptionChip(host, frame, band, monitor.Work, dpi),
                    TitleBottom = band.Bottom,
                    Panel = new Rect { Left = Math.Max(left + inset, edge - Px(418, scale)), Top = panelY,
                                       Right = edge, Bottom = Math.Min(bottom - inset, panelY + Px(530, scale)) },
                    Dialog = new Rect { Left = Math.Max(left + inset, edge - Px(824, scale)), Top = panelY,
                                        Right = edge, Bottom = Math.Min(bottom - inset, panelY + Px(566, scale)) }
                };
            } finally {
                if (previousDpi != IntPtr.Zero) SetThreadDpiAwarenessContext(previousDpi);
            }
        }

        // DWM reports caption buttons in window-relative coordinates. Custom Electron
        // frames can omit this attribute; system caption metrics then only delimit
        // the search. The host must positively identify both its buttons and drag area.
        private static Rect GetCaptionBand(IntPtr host, Rect frame, int dpi)
        {
            double scale = dpi / 96.0;
            Rect buttons, window;
            if (GetWindowRect(host, out window) && GetBounds(host, 5, out buttons, Marshal.SizeOf(typeof(Rect))) == 0) {
                int left = window.Left + buttons.Left, bottom = window.Top + buttons.Bottom;
                if (buttons.Right > buttons.Left && left > frame.Left && left < frame.Right &&
                    Math.Abs(window.Left + buttons.Right - frame.Right) < Px(16, scale) &&
                    bottom >= frame.Top + Px(22, scale) && bottom <= frame.Top + Px(58, scale)) {
                    return new Rect { Left = frame.Left, Right = left, Top = frame.Top, Bottom = bottom };
                }
            }
            int buttonWidth = Math.Max(Px(48, scale), GetSystemMetricsForDpi(30, (uint)dpi));
            int barHeight = GetSystemMetricsForDpi(4, (uint)dpi) + GetSystemMetricsForDpi(33, (uint)dpi)
                + GetSystemMetricsForDpi(92, (uint)dpi); // caption, size frame, padded border
            return new Rect { Left = frame.Left, Right = frame.Right - 3 * buttonWidth, Top = frame.Top,
                              Bottom = frame.Top + Math.Min(Px(48, scale), Math.Max(Px(28, scale), barHeight)) };
        }

        private static Rect FindCaptionChip(IntPtr host, Rect frame, Rect band, Rect work, int dpi)
        {
            double scale = dpi / 96.0;
            int width = Px(54, scale), height = Px(22, scale), gap = Px(8, scale);
            int titleLength = GetWindowTextLength(host);
            // Reserve both the center title and the left menu. A conservative glyph
            // width also covers text that is draggable and therefore reports HTCAPTION.
            int halfTitle = Px(Math.Min(titleLength, 512) * 9, scale);
            int start = Math.Max(work.Left, frame.Left + (frame.Right - frame.Left) / 2 + halfTitle + gap);
            int end = Math.Min(band.Right - gap, work.Right);
            if (end - start < width || work.Top > band.Top || work.Bottom < band.Bottom) return new Rect();
            // A window translation preserves its caption controls. Cache in host coordinates
            // so dragging does not repeat cross-process hit tests for every screen position.
            Rect search = new Rect { Left = start - frame.Left, Right = end - frame.Left,
                Top = band.Top - frame.Top, Bottom = band.Bottom - frame.Top };
            long now = Stopwatch.GetTimestamp();
            if (host == cachedCaptionHost && search.Equals(cachedBand) && cachedDpi == dpi &&
                titleLength == cachedTitleLength && now < nextCaptionCheck)
                return cachedChip.Right > cachedChip.Left ? cachedChip.Offset(frame.Left, frame.Top) : new Rect();
            cachedCaptionHost = host; cachedBand = search; cachedDpi = dpi; cachedTitleLength = titleLength;
            nextCaptionCheck = now + Stopwatch.Frequency / 3;
            cachedChip = new Rect();
            int centerY = (band.Top + band.Bottom + Px(5, scale)) / 2;
            // Fullscreen and collapsed title bars may still expose stale DWM bounds.
            int captionButton = HitTest(host, frame.Right - Px(23, scale), centerY);
            if (captionButton != 8 && captionButton != 9 && captionButton != 20) return cachedChip;
            // Keep the resize border free; restored native frames may leave only
            // 20 DIP of usable caption below it. Keep the chip legible or suppress it.
            int top = Math.Max(centerY - height / 2, band.Top + Px(10, scale));
            height = Math.Min(height, band.Bottom - top);
            if (height < Px(18, scale)) return cachedChip;
            for (int right = end; right - width >= start; right -= Px(14, scale)) {
                Rect candidate = new Rect { Left = right - width, Right = right, Top = top, Bottom = top + height };
                // Sample across the complete 54x22 DIP footprint, not just its center:
                // Electron reports menus, view actions and resize handles as non-caption.
                bool free = true;
                for (int row = 0; free && row <= 2; ++row) {
                    for (int col = 0; col <= 6; ++col) {
                        int hit = HitTest(host, candidate.Left + (width - 1) * col / 6, top + (height - 1) * row / 2);
                        if (hit == Int32.MinValue) return cachedChip;
                        if (hit != 2) { free = false; break; }
                    }
                }
                if (free) {
                    cachedChip = candidate.Offset(-frame.Left, -frame.Top);
                    return candidate;
                }
            }
            return cachedChip;
        }

        private static int HitTest(IntPtr hwnd, int x, int y)
        {
            if (x < Int16.MinValue || x > Int16.MaxValue || y < Int16.MinValue || y > Int16.MaxValue) return Int32.MinValue;
            IntPtr result;
            IntPtr point = new IntPtr(unchecked((int)((uint)(ushort)x | ((uint)(ushort)y << 16))));
            return SendMessageTimeout(hwnd, 0x84, IntPtr.Zero, point, 3, 20, out result) != IntPtr.Zero ?
                result.ToInt32() : Int32.MinValue;
        }

        public static IntPtr SurfaceAboveHost(IntPtr host, IntPtr wallpaper)
        {
            return wallpaper != IntPtr.Zero && IsOurs(wallpaper) && IsWindowVisible(wallpaper) &&
                GetWindow(host, 3) == wallpaper ? wallpaper : host;
        }

        public static void ReturnFocus(IntPtr host, IntPtr panel)
        {
            RequireOwned(panel);
            if (GetForegroundWindow() == panel && GetLayout(host, true) != null) SetForegroundWindow(host);
        }

        public static void Place(IntPtr hwnd, IntPtr surface, Rect bounds)
        {
            RequireOwned(hwnd);
            if (surface == IntPtr.Zero) return;
            IntPtr previousDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {
                IntPtr above = GetWindow(surface, 3); // GW_HWNDPREV
                bool ordered = above == hwnd;
                Rect now;
                bool positioned = GetWindowRect(hwnd, out now) && now.Left == bounds.Left &&
                    now.Top == bounds.Top && now.Right == bounds.Right && now.Bottom == bounds.Bottom;
                if (positioned && ordered) return;
                // HWND_TOP inserts into the normal band when the immediately preceding window is topmost.
                if (!ordered && above != IntPtr.Zero && (GetWindowLong(above, ExStyle) & Topmost) != 0) above = IntPtr.Zero;
                uint flags = 0x10u | 0x200u; // SWP_NOACTIVATE | SWP_NOOWNERZORDER
                if (positioned) flags |= 3;
                if (ordered) flags |= 4;
                if (!SetWindowPos(hwnd, above, bounds.Left, bounds.Top, bounds.Right - bounds.Left, bounds.Bottom - bounds.Top, flags))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
            } finally {
                if (previousDpi != IntPtr.Zero) SetThreadDpiAwarenessContext(previousDpi);
            }
        }

        private static int Px(int value, double scale) { return (int)Math.Round(value * scale); }
        private static bool IsOurs(IntPtr hwnd) {
            uint pid;
            return hwnd != IntPtr.Zero && GetWindowThreadProcessId(hwnd, out pid) != 0 && pid == ProcessId;
        }
        private static void RequireOwned(IntPtr hwnd) {
            if (!IsOurs(hwnd)) throw new ArgumentException("Expected a Prism-owned window.");
        }

        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr hwnd, uint command);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
        [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern int GetSystemMetricsForDpi(int index, uint dpi);
        [DllImport("user32.dll", EntryPoint="GetWindowTextLengthW")] private static extern int GetWindowTextLength(IntPtr hwnd);
        [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW")]
        private static extern IntPtr SendMessageTimeout(IntPtr hwnd, uint message, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
        [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);
        [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
        [DllImport("user32.dll", EntryPoint="GetWindowLongW")] private static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll", EntryPoint="SetWindowLongW", SetLastError=true)] private static extern int SetWindowLong(IntPtr hwnd, int index, int value);
        [DllImport("user32.dll", EntryPoint="SetWindowLongPtrW", SetLastError=true)] private static extern IntPtr SetWindowLongPtr(IntPtr hwnd, int index, IntPtr value);
        [DllImport("user32.dll", SetLastError=true)] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
        [DllImport("dwmapi.dll", EntryPoint="DwmGetWindowAttribute")] private static extern int GetBounds(IntPtr hwnd, int attribute, out Rect rect, int bytes);
        [DllImport("dwmapi.dll", EntryPoint="DwmGetWindowAttribute")] private static extern int GetCloaked(IntPtr hwnd, int attribute, out int value, int bytes);
    }
}
