using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace CodexPrism
{
    // DWM does not round per-pixel layered WPF windows. Clip the color backing,
    // the blurred wallpaper's overscan and the material together on Prism's window.
    public sealed class PrismWindowShape
    {
        private readonly FrameworkElement surface;
        private readonly Border rim, prismRim;
        private int pixelWidth, pixelHeight;
        private double radius = 8;
        private Rect[] region;

        public PrismWindowShape(FrameworkElement surface, Border rim, Border prismRim)
        {
            this.surface = surface;
            this.rim = rim;
            this.prismRim = prismRim;
            surface.SizeChanged += delegate { ClipSurface(); };
            ClipSurface();
        }

        public void Update(IntPtr target)
        {
            if (target == IntPtr.Zero) return;
            IntPtr previous = SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {
                Bounds frame;
                if (DwmFrame(target, 9, out frame, 16) != 0 || frame.Right <= frame.Left || frame.Bottom <= frame.Top) return;
                Rect[] custom = ReadWindowRegion(target, frame);
                double nextRadius = custom == null ? SystemRadius(target, frame) : 0;
                int width = frame.Right - frame.Left, height = frame.Bottom - frame.Top;
                if (pixelWidth == width && pixelHeight == height && radius == nextRadius && SameRegion(custom, region)) return;
                pixelWidth = width;
                pixelHeight = height;
                radius = nextRadius;
                region = custom;
                ClipSurface();
            } finally {
                if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous);
            }
        }

        private static double SystemRadius(IntPtr target, Bounds frame)
        {
            int preference;
            if (DwmInt(target, 33, out preference, 4) != 0) {
                int thickness;
                if (DwmInt(target, 37, out thickness, 4) != 0) return 0; // pre-Windows 11
                preference = 0;
            }
            if (preference == 1 || IsZoomed(target) || GetSystemMetrics(0x1000) != 0) return 0;
            if (IsWindowArranged(target)) return 0; // available on Windows versions with DWM rounding
            MonitorInfo info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
            IntPtr monitor = MonitorFromWindow(target, 2);
            if (GetMonitorInfo(monitor, ref info) && frame.Covers(info.Monitor)) return 0;
            int percent;
            if (GetScaleFactorForMonitor(monitor, out percent) == 0 && percent > 0)
                return (preference == 3 ? 4 : 8) * percent / 100.0;
            uint dpi = GetDpiForWindow(target);
            return (preference == 3 ? 4 : 8) * (dpi == 0 ? 96 : dpi) / 96.0;
        }

        // An explicit HWND region supersedes DWM rounding. Translate it from the
        // raw HWND origin (which includes invisible resize borders) into visible-frame pixels.
        private static Rect[] ReadWindowRegion(IntPtr target, Bounds frame)
        {
            Bounds box, raw;
            int type = GetWindowRgnBox(target, out box);
            if (type == 0 || !GetWindowRect(target, out raw)) return null;
            if (type == 1) return new Rect[0];
            int x = raw.Left - frame.Left, y = raw.Top - frame.Top;
            if (type == 2) return new[] { new Rect(box.Left + x, box.Top + y, box.Right - box.Left, box.Bottom - box.Top) };
            IntPtr handle = CreateRectRgn(0, 0, 0, 0);
            if (handle == IntPtr.Zero) return null;
            try {
                if (GetWindowRgn(target, handle) == 0) return null;
                uint bytes = GetRegionData(handle, 0, null);
                if (bytes < 32) return null;
                int[] data = new int[bytes / 4];
                if (GetRegionData(handle, bytes, data) != bytes) return null;
                int count = data[2], start = data[0] / 4;
                if (start < 8 || start > data.Length || count < 0 || count > (data.Length - start) / 4) return null;
                Rect[] rects = new Rect[count];
                for (int i = 0; i < count; ++i, start += 4) {
                    rects[i] = new Rect(data[start] + x, data[start + 1] + y,
                        data[start + 2] - data[start], data[start + 3] - data[start + 1]);
                }
                return rects;
            } finally { DeleteObject(handle); }
        }

        private static bool SameRegion(Rect[] a, Rect[] b)
        {
            if (a == b) return true;
            if (a == null || b == null || a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; ++i) if (a[i] != b[i]) return false;
            return true;
        }

        private void ClipSurface()
        {
            double w = surface.ActualWidth, h = surface.ActualHeight;
            if (w <= 0 || h <= 0) return;
            double sx = pixelWidth > 0 ? w / pixelWidth : 1, sy = pixelHeight > 0 ? h / pixelHeight : 1;
            double rx = radius * sx, ry = radius * sy;
            Rect bounds = new Rect(0, 0, w, h);
            Geometry clip;
            if (region == null) {
                clip = new RectangleGeometry(bounds, rx, ry);
            } else {
                GeometryGroup group = new GeometryGroup();
                foreach (Rect r in region) {
                    Rect visible = Rect.Intersect(new Rect(r.X*sx, r.Y*sy, r.Width*sx, r.Height*sy), bounds);
                    if (!visible.IsEmpty) group.Children.Add(new RectangleGeometry(visible));
                }
                clip = group;
            }
            clip.Freeze();
            surface.Clip = clip;
            double corner = Math.Min(rx, ry);
            rim.CornerRadius = new CornerRadius(Math.Max(0, corner - 1));
            prismRim.CornerRadius = new CornerRadius(corner);
        }

        [StructLayout(LayoutKind.Sequential)] private struct Bounds {
            public int Left, Top, Right, Bottom;
            public bool Covers(Bounds b) { return Left <= b.Left && Top <= b.Top && Right >= b.Right && Bottom >= b.Bottom; }
        }
        [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo { public int Size; public Bounds Monitor, Work; public int Flags; }
        [DllImport("dwmapi", EntryPoint="DwmGetWindowAttribute")] private static extern int DwmFrame(IntPtr hwnd, int attr, out Bounds bounds, int size);
        [DllImport("dwmapi", EntryPoint="DwmGetWindowAttribute")] private static extern int DwmInt(IntPtr hwnd, int attr, out int value, int size);
        [DllImport("user32")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32")] private static extern uint GetDpiForWindow(IntPtr hwnd);
        [DllImport("user32")] private static extern bool IsZoomed(IntPtr hwnd);
        [DllImport("user32")] private static extern bool IsWindowArranged(IntPtr hwnd);
        [DllImport("user32")] private static extern int GetSystemMetrics(int index);
        [DllImport("user32")] private static extern IntPtr MonitorFromWindow(IntPtr hwnd, int flags);
        [DllImport("shcore")] private static extern int GetScaleFactorForMonitor(IntPtr monitor, out int percent);
        [DllImport("user32", CharSet=CharSet.Unicode)] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
        [DllImport("user32")] private static extern bool GetWindowRect(IntPtr hwnd, out Bounds bounds);
        [DllImport("user32")] private static extern int GetWindowRgnBox(IntPtr hwnd, out Bounds bounds);
        [DllImport("user32")] private static extern int GetWindowRgn(IntPtr hwnd, IntPtr region);
        [DllImport("gdi32")] private static extern IntPtr CreateRectRgn(int left, int top, int right, int bottom);
        [DllImport("gdi32")] private static extern uint GetRegionData(IntPtr region, uint bytes, [Out] int[] data);
        [DllImport("gdi32")] private static extern bool DeleteObject(IntPtr handle);
    }
}
