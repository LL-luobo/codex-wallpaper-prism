using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Threading;

namespace CodexPrism
{
    // WinEvents run out of process. The callback only schedules work on our renderer's dispatcher.
    public sealed class PrismWindowMotion : IDisposable
    {
        private const uint LocationChanged = 0x800B, MoveStart = 0x000A, MoveEnd = 0x000B;
        private const uint Previous = 3;
        private readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
        private readonly WinEventProc callback;
        private readonly Action align;
        private readonly DispatcherTimer moving;
        private IntPtr locationHook, dragHook, lastAbove;
        private DispatcherOperation pending;
        private Rect lastBounds;
        private bool hasBounds, dragging, releasePending, disposed;
        private long lastMotion;
        public IntPtr Target { get; private set; }

        public PrismWindowMotion(Action alignSurfaces)
        {
            if (alignSurfaces == null) throw new ArgumentNullException("alignSurfaces");
            align = alignSurfaces;
            callback = OnEvent;
            moving = new DispatcherTimer(DispatcherPriority.Render, dispatcher);
            moving.Interval = TimeSpan.FromMilliseconds(12);
            moving.Tick += OnMovingFrame;
        }

        // The ordinary discovery timer selects the verified Codex HWND, including when paused.
        public void Watch(IntPtr target)
        {
            dispatcher.VerifyAccess();
            if (disposed) return;
            if (target != Target)
            {
                Detach();
                uint process;
                uint thread = GetWindowThreadProcessId(target, out process);
                if (target == IntPtr.Zero || thread == 0) return;
                Target = target;
                locationHook = SetWinEventHook(LocationChanged, LocationChanged, IntPtr.Zero, callback, process, thread, 0);
                dragHook = SetWinEventHook(MoveStart, MoveEnd, IntPtr.Zero, callback, process, thread, 0);
                hasBounds = TryBounds(out lastBounds);
                lastAbove = GetWindow(target, Previous);
            }
            else if (target != IntPtr.Zero)
            {
                // Some window managers coalesce location events. Use a short frame timer once
                // the discovery pass notices movement, and stop it again when the window settles.
                if (NoticeMotion()) StartFrameTracking();
            }
        }

        private void OnEvent(IntPtr hook, uint kind, IntPtr window, int objectId, int childId, uint thread, uint time)
        {
            if (disposed || window != Target || window == IntPtr.Zero) return;
            if (kind == LocationChanged && (objectId != 0 || childId != 0)) return;
            if (kind == MoveStart)
            {
                dragging = true;
                releasePending = false;
            }
            if (kind == MoveEnd)
            {
                dragging = false;
                releasePending = true;
            }
            StartFrameTracking();
            if (pending == null)
                pending = dispatcher.BeginInvoke(DispatcherPriority.Render, new Action(Flush));
        }

        private void StartFrameTracking()
        {
            lastMotion = Stopwatch.GetTimestamp();
            if (!moving.IsEnabled) moving.Start();
        }

        private void Flush()
        {
            pending = null;
            if (!disposed) AlignIfNeeded();
        }

        private void AlignIfNeeded()
        {
            if (Target == IntPtr.Zero) return;
            // Windows can raise the host at button-up, or a few frames later,
            // without issuing another location change. Keep checking its z-order
            // neighbour until the existing frame timer goes idle.
            bool moved = NoticeMotion();
            if (!moved && !releasePending && GetWindow(Target, Previous) == lastAbove) return;
            releasePending = false;
            align();
            lastAbove = GetWindow(Target, Previous);
        }

        private void OnMovingFrame(object sender, EventArgs args)
        {
            AlignIfNeeded();
            // A missed move-end must not leave a permanent high-rate timer running.
            long idle = Stopwatch.GetTimestamp() - lastMotion;
            if (idle > Stopwatch.Frequency * (dragging ? 2.0 : 0.18))
            {
                dragging = false;
                moving.Stop();
            }
        }

        private bool NoticeMotion()
        {
            Rect bounds;
            if (!TryBounds(out bounds) || (hasBounds && bounds.Equals(lastBounds))) return false;
            hasBounds = true;
            lastBounds = bounds;
            lastMotion = Stopwatch.GetTimestamp();
            return true;
        }

        private bool TryBounds(out Rect bounds)
        {
            bounds = new Rect();
            return Target != IntPtr.Zero && IsWindowVisible(Target) && !IsIconic(Target) &&
                DwmGetWindowAttribute(Target, 9, out bounds, Marshal.SizeOf(typeof(Rect))) == 0 &&
                bounds.Right > bounds.Left && bounds.Bottom > bounds.Top;
        }

        private void Detach()
        {
            Target = IntPtr.Zero;
            if (locationHook != IntPtr.Zero) { UnhookWinEvent(locationHook); locationHook = IntPtr.Zero; }
            if (dragHook != IntPtr.Zero) { UnhookWinEvent(dragHook); dragHook = IntPtr.Zero; }
            if (pending != null) { pending.Abort(); pending = null; }
            moving.Stop();
            dragging = false;
            releasePending = false;
            hasBounds = false;
        }

        public void Dispose()
        {
            dispatcher.VerifyAccess();
            if (disposed) return;
            disposed = true;
            Detach();
            moving.Tick -= OnMovingFrame;
        }

        [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
        private delegate void WinEventProc(IntPtr hook, uint kind, IntPtr window, int obj, int child, uint thread, uint time);
        [DllImport("user32.dll")] private static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr module, WinEventProc proc, uint process, uint thread, uint flags);
        [DllImport("user32.dll")] private static extern bool UnhookWinEvent(IntPtr hook);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int attr, out Rect rect, int size);
    }
}
