using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace CodexPrism
{
    // Capture only the named pop-out created by Wallpaper Engine for this player.
    // WPF owns the destination bitmap. The renderer and GDI run off the UI thread.
    public sealed class PrismEnginePlayer : IDisposable
    {
        private readonly string executable, project, windowName;
        private readonly int hostPid, width, height, stride;
        private readonly object state = new object(), commands = new object();
        private readonly DispatcherTimer presenter;
        private readonly Thread worker;
        private byte[] latest;
        private int version, presented;
        private bool requested, opened, disposed;
        private string error;
        public WriteableBitmap Frame { get; private set; }
        public bool HasFrame { get { return presented > 0; } }
        public bool HasPrivateWindow { get { return FindSource(windowName) != IntPtr.Zero; } }

        public PrismEnginePlayer(string enginePath, string projectPath, int renderWidth, int renderHeight)
        {
            executable = Path.GetFullPath(enginePath);
            project = Path.GetFullPath(projectPath);
            if ((!executable.EndsWith(@"\wallpaper_engine\wallpaper64.exe", StringComparison.OrdinalIgnoreCase) &&
                 !executable.EndsWith(@"\wallpaper_engine\wallpaper32.exe", StringComparison.OrdinalIgnoreCase)) ||
                !String.Equals(Path.GetFileName(project), "project.json", StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Expected Wallpaper Engine and a wallpaper project.json.");
            if (renderWidth < 160 || renderHeight < 90 || renderWidth > 2560 || renderHeight > 1440)
                throw new ArgumentOutOfRangeException("Invalid render dimensions.");
            hostPid = FindRunningHost(executable);
            if (hostPid == 0) throw new InvalidOperationException("请先在 Steam 中启动 Wallpaper Engine，再选择这张壁纸。");
            width = renderWidth;
            height = renderHeight;
            stride = checked(width * 4);
            latest = new byte[checked(stride * height)];
            using (Process current = Process.GetCurrentProcess())
                windowName = "CodexWallpaperPrism." + current.Id + "." +
                    current.StartTime.ToUniversalTime().Ticks + "." + Guid.NewGuid().ToString("N");
            Frame = new WriteableBitmap(width, height, 96, 96, PixelFormats.Bgr32, null);
            presenter = new DispatcherTimer(DispatcherPriority.Render);
            presenter.Interval = TimeSpan.FromMilliseconds(1000.0 / 24);
            presenter.Tick += Present;
            worker = new Thread(Render) { IsBackground = true, Name = "Prism Wallpaper Engine frames" };
            worker.Start();
        }

        // Called from the usual Prism UI timer. The capture/presentation loop is independent.
        public void Tick(bool active)
        {
            Frame.Dispatcher.VerifyAccess();
            lock (state)
            {
                if (disposed) throw new ObjectDisposedException("PrismEnginePlayer");
                if (error != null) throw new InvalidOperationException(error);
                if (requested == active) return;
                requested = active;
                Monitor.PulseAll(state);
            }
            if (active) presenter.Start(); else presenter.Stop();
        }

        private void Present(object sender, EventArgs e)
        {
            lock (state)
            {
                if (presented == version || disposed || !requested) return;
                Frame.WritePixels(new Int32Rect(0, 0, width, height), latest, stride, 0);
                presented = version;
            }
        }

        private void Render()
        {
            try
            {
                RemoveCrashedPlayerWindows();
                using (CaptureSurface surface = new CaptureSurface(width, height))
                {
                    byte[] staging = new byte[latest.Length];
                    for (;;)
                    {
                        lock (state)
                        {
                            while (!requested && !disposed) Monitor.Wait(state);
                            if (disposed) return;
                        }
                        try
                        {
                            Open();
                            IntPtr source = WaitForSource();
                            int failedFrames = 0;
                            while (source != IntPtr.Zero && ContinuePlaying())
                            {
                                // A destroyed HWND can be reused by Windows. Recheck the exact
                                // class, unique title and host PID before each print request.
                                if (FindSource(windowName) != source)
                                    throw new InvalidOperationException("Wallpaper Engine 的独立播放窗口已关闭。");
                                long started = Stopwatch.GetTimestamp();
                                if (surface.Read(source, staging))
                                {
                                    lock (state)
                                    {
                                        byte[] previous = latest;
                                        latest = staging;
                                        staging = previous;
                                        ++version;
                                    }
                                    failedFrames = 0;
                                }
                                else if (++failedFrames >= 24)
                                    throw new InvalidOperationException("Windows 无法读取 Wallpaper Engine 的播放画面。");
                                int remaining = 42 - (int)((Stopwatch.GetTimestamp() - started) * 1000 / Stopwatch.Frequency);
                                if (remaining > 0) WaitWhilePlaying(remaining);
                            }
                        }
                        finally { Close(); }
                    }
                }
            }
            catch (Exception ex) { lock (state) { error = ex.Message; } }
        }

        private bool ContinuePlaying() { lock (state) { return requested && !disposed; } }

        private void WaitWhilePlaying(int milliseconds)
        {
            lock (state) { if (requested && !disposed) Monitor.Wait(state, milliseconds); }
        }

        private IntPtr WaitForSource()
        {
            Stopwatch timer = Stopwatch.StartNew();
            while (ContinuePlaying())
            {
                IntPtr window = FindSource(windowName);
                if (window != IntPtr.Zero) return window;
                if (timer.ElapsedMilliseconds >= 20000)
                    throw new InvalidOperationException("Wallpaper Engine 未能打开这个项目，请检查资源是否已完整下载。");
                WaitWhilePlaying(70);
            }
            return IntPtr.Zero;
        }

        private IntPtr FindSource(string name)
        {
            IntPtr source = FindWindow("WPEOverlappedWallpaper", name);
            uint pid;
            return source != IntPtr.Zero && GetWindowThreadProcessId(source, out pid) != 0 && pid == hostPid
                ? source : IntPtr.Zero;
        }

        private static int FindRunningHost(string path)
        {
            int found = 0;
            DateTime oldest = DateTime.MaxValue;
            int session;
            using (Process current = Process.GetCurrentProcess()) session = current.SessionId;
            foreach (Process process in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(path)))
                using (process)
                {
                    try
                    {
                        // Control-command senders are short-lived processes of the same executable.
                        // The long-lived renderer in this login session is the oldest instance.
                        if (process.SessionId == session && String.Equals(process.MainModule.FileName, path, StringComparison.OrdinalIgnoreCase)
                            && process.StartTime < oldest)
                        {
                            found = process.Id;
                            oldest = process.StartTime;
                        }
                    }
                    catch (System.ComponentModel.Win32Exception) {}
                    catch (InvalidOperationException) {}
                }
            return found;
        }

        private bool HostStillRunning()
        {
            try
            {
                using (Process process = Process.GetProcessById(hostPid))
                    return String.Equals(process.MainModule.FileName, executable, StringComparison.OrdinalIgnoreCase);
            }
            catch (ArgumentException) { return false; }
            catch (InvalidOperationException) { return false; }
            catch (System.ComponentModel.Win32Exception) { return false; }
        }

        private void Open()
        {
            lock (commands)
            {
                if (!ContinuePlaying()) return;
                if (!HostStillRunning()) throw new InvalidOperationException("Wallpaper Engine 已退出，请重新启动后再选择壁纸。");
                // This positive position is honored by WE even when it clamps negative CLI coordinates.
                int x = Math.Max(30000, GetSystemMetrics(76) + GetSystemMetrics(78) + 2048);
                opened = true;
                SendControl(String.Format(CultureInfo.InvariantCulture,
                    "-control openWallpaper -file \"{0}\" -playInWindow \"{1}\" -width {2} -height {3} -x {4} -y 30000",
                    project, windowName, width, height, x));
            }
        }

        private void Close()
        {
            lock (commands)
            {
                if (!opened) return;
                try
                {
                    if (HostStillRunning()) SendControl("-control closeWallpaper -location \"" + windowName + "\"");
                }
                catch (Exception)
                {
                    // Closing our own independently named pop-out is also supported
                    // when the command sender exits during a renderer shutdown.
                    IntPtr source = FindSource(windowName);
                    if (source != IntPtr.Zero) PostMessage(source, 0x0010, IntPtr.Zero, IntPtr.Zero);
                }
                finally { opened = false; }
            }
        }

        private void SendControl(string arguments)
        {
            ProcessStartInfo info = new ProcessStartInfo(executable, arguments);
            info.WorkingDirectory = Path.GetDirectoryName(executable);
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.WindowStyle = ProcessWindowStyle.Hidden;
            using (Process sender = Process.Start(info))
            {
                if (sender == null || !sender.WaitForExit(1500))
                    throw new InvalidOperationException("Wallpaper Engine 没有及时响应独立窗口命令。");
                if (sender.ExitCode != 0)
                    throw new InvalidOperationException("Wallpaper Engine 拒绝了独立窗口命令。");
            }
        }

        // A forced process exit bypasses Dispose. On the next use reclaim only
        // named player windows belonging to a Prism process that has actually exited.
        private void RemoveCrashedPlayerWindows()
        {
            EnumWindows(delegate(IntPtr hwnd, IntPtr unused)
            {
                uint pid;
                GetWindowThreadProcessId(hwnd, out pid);
                if (pid != hostPid) return true;
                StringBuilder title = new StringBuilder(128);
                GetWindowText(hwnd, title, title.Capacity);
                string name = title.ToString();
                string[] parts = name.Split('.');
                int ownerPid;
                long startTicks;
                Guid unique;
                if (parts.Length != 4 || parts[0] != "CodexWallpaperPrism" || !Int32.TryParse(parts[1], out ownerPid) ||
                    !Int64.TryParse(parts[2], out startTicks) || !Guid.TryParseExact(parts[3], "N", out unique) ||
                    FindSource(name) != hwnd) return true;
                try
                {
                    using (Process owner = Process.GetProcessById(ownerPid))
                        if (owner.StartTime.ToUniversalTime().Ticks == startTicks) return true;
                }
                catch (ArgumentException) {}
                catch (InvalidOperationException) {}
                catch (System.ComponentModel.Win32Exception) { return true; }
                // Send only to this already verified, independently named pop-out.
                PostMessage(hwnd, 0x0010, IntPtr.Zero, IntPtr.Zero);
                return true;
            }, IntPtr.Zero);
        }

        public void Dispose()
        {
            Frame.Dispatcher.VerifyAccess();
            presenter.Stop();
            presenter.Tick -= Present;
            lock (state)
            {
                if (disposed) return;
                disposed = true;
                requested = false;
                Monitor.PulseAll(state);
            }
            // Also release the private player if its capture thread is waiting inside PrintWindow.
            Close();
        }

        private sealed class CaptureSurface : IDisposable
        {
            private readonly IntPtr dc, bitmap, previous, bits;
            public CaptureSurface(int width, int height)
            {
                BitmapInfo header = new BitmapInfo();
                header.Size = (uint)Marshal.SizeOf(typeof(BitmapInfo));
                header.Width = width;
                header.Height = -height;
                header.Planes = 1;
                header.BitCount = 32;
                dc = CreateCompatibleDC(IntPtr.Zero);
                bitmap = CreateDIBSection(dc, ref header, 0, out bits, IntPtr.Zero, 0);
                if (dc == IntPtr.Zero || bitmap == IntPtr.Zero) { Dispose(); throw new InvalidOperationException("无法创建壁纸帧缓冲区。"); }
                previous = SelectObject(dc, bitmap);
            }
            public bool Read(IntPtr source, byte[] destination)
            {
                // PW_CLIENTONLY | PW_RENDERFULLCONTENT, excluding the private player's frame.
                if (!PrintWindow(source, dc, 3)) return false;
                GdiFlush();
                Marshal.Copy(bits, destination, 0, destination.Length);
                return true;
            }
            public void Dispose()
            {
                if (previous != IntPtr.Zero) SelectObject(dc, previous);
                if (bitmap != IntPtr.Zero) DeleteObject(bitmap);
                if (dc != IntPtr.Zero) DeleteDC(dc);
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct BitmapInfo
        {
            public uint Size;
            public int Width, Height;
            public ushort Planes, BitCount;
            public uint Compression, ImageSize;
            public int XPelsPerMeter, YPelsPerMeter;
            public uint ColorsUsed, ColorsImportant;
        }
        private delegate bool WindowCallback(IntPtr hwnd, IntPtr param);
        [DllImport("user32")] private static extern bool EnumWindows(WindowCallback callback, IntPtr unused);
        [DllImport("user32", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hwnd, StringBuilder title, int count);
        [DllImport("user32", CharSet = CharSet.Unicode)] private static extern IntPtr FindWindow(string className, string name);
        [DllImport("user32")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
        [DllImport("user32")] private static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32")] private static extern int GetSystemMetrics(int index);
        [DllImport("user32")] private static extern bool PrintWindow(IntPtr window, IntPtr destination, uint flags);
        [DllImport("gdi32")] private static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32")] private static extern IntPtr CreateDIBSection(IntPtr dc, ref BitmapInfo info, uint usage, out IntPtr pixels, IntPtr section, uint offset);
        [DllImport("gdi32")] private static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
        [DllImport("gdi32")] private static extern bool DeleteObject(IntPtr obj);
        [DllImport("gdi32")] private static extern bool DeleteDC(IntPtr dc);
        [DllImport("gdi32")] private static extern bool GdiFlush();
    }
}
