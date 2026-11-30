using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Threading;

namespace CodexPrism
{
    // The event pump is independent of the media/settings dispatcher: Steam scans and
    // WPF layout must not leave a detached wallpaper visible during a native move.
    public sealed class PrismWindowMotion : IDisposable
    {
        private const uint LocationChanged = 0x800B, MoveStart = 0x000A, MoveEnd = 0x000B;
        private const int SettleMs = 85;
        private static readonly uint OwnProcess = (uint)Process.GetCurrentProcess().Id;
        private readonly Dispatcher renderer = Dispatcher.CurrentDispatcher;
        private readonly Action align;
        private readonly IntPtr[] surfaces;
        private readonly WinEventProc callback;
        private readonly Thread thread;
        private readonly object gate = new object();
        private Dispatcher observer;
        private DispatcherTimer timer;
        private IntPtr locationHook, dragHook;
        private uint targetThread;
        private Rect lastBounds;
        private bool hasBounds, moveLoop;
        private long lastChange;
        private IntPtr target;
        private bool suppressed, queued, needsLayout, disposed;
        private readonly bool[] cloaked;
        private int revision;
        public IntPtr Target { get { lock (gate) return target; } }
        public bool SuppressSurfaces { get { lock (gate) return suppressed; } }

        public PrismWindowMotion(Action alignSurfaces) : this(alignSurfaces, new IntPtr[0]) {}

        public PrismWindowMotion(Action alignSurfaces, IntPtr[] ownedSurfaces)
        {
            if (alignSurfaces == null) throw new ArgumentNullException("alignSurfaces");
            if (ownedSurfaces == null) throw new ArgumentNullException("ownedSurfaces");
            align = alignSurfaces;
            surfaces = (IntPtr[])ownedSurfaces.Clone();
            cloaked = new bool[surfaces.Length];
            foreach (IntPtr surface in surfaces)
                if (!IsOurs(surface)) throw new ArgumentException("Expected a live Prism-owned window.");
            callback = OnEvent;
            using (var ready = new ManualResetEvent(false))
            {
                thread = new Thread(delegate() {
                    observer = Dispatcher.CurrentDispatcher;
                    timer = new DispatcherTimer(DispatcherPriority.Normal, observer);
                    timer.Tick += OnTimer;
                    ready.Set();
                    Dispatcher.Run();
                });
                thread.IsBackground = true;
                thread.Name = "Prism window motion";
                thread.SetApartmentState(ApartmentState.STA);
                thread.Start();
                ready.WaitOne();
            }
        }

        // The renderer supplies the verified main HWND. Changing the target also
        // moves the WinEvent subscriptions to the corresponding input thread.
        public void Watch(IntPtr window)
        {
            renderer.VerifyAccess();
            lock (gate) { if (disposed || target == window) return; }
            observer.Invoke(new Action(delegate() {
                Unhook();
                lock (gate)
                {
                    target = window;
                    revision++;
                    if (needsLayout) QueueLayout();
                }
                uint process;
                targetThread = GetWindowThreadProcessId(window, out process);
                hasBounds = TryBounds(window, out lastBounds);
                if (window != IntPtr.Zero && targetThread != 0)
                {
                    locationHook = SetWinEventHook(LocationChanged, LocationChanged, IntPtr.Zero, callback, process, targetThread, 0);
                    dragHook = SetWinEventHook(MoveStart, MoveEnd, IntPtr.Zero, callback, process, targetThread, 0);
                    if (InMoveLoop(window)) StartMotion();
                    else SetSuppression(false);
                    SetCadence();
                }
                else
                {
                    SetSuppression(false);
                    lock (gate) { if (needsLayout) SetCadence(); }
                }
            }));
        }

        private void OnEvent(IntPtr hook, uint kind, IntPtr window, int objectId, int childId, uint ownerThread, uint time)
        {
            if (window == IntPtr.Zero || window != Target) return;
            if (kind == MoveStart) { moveLoop = true; StartMotion(); }
            else if (kind == MoveEnd) { moveLoop = false; StartMotion(); }
            else if (objectId == 0 && childId == 0) Observe(window);
        }

        private void StartMotion()
        {
            lastChange = Stopwatch.GetTimestamp();
            SetSuppression(true);
            SetCadence();
        }

        private void SetCadence()
        {
            var interval = TimeSpan.FromMilliseconds(SuppressSurfaces ? 16 : 100);
            if (timer.Interval != interval) timer.Interval = interval;
            if (!timer.IsEnabled) timer.Start();
        }

        private void OnTimer(object sender, EventArgs args)
        {
            Observe(Target);
            lock (gate)
            {
                if (needsLayout) QueueLayout();
                else if (targetThread == 0) timer.Stop();
            }
        }

        private void Observe(IntPtr window)
        {
            if (window == IntPtr.Zero) return;
            Rect bounds;
            if (TryBounds(window, out bounds))
            {
                bool changed = hasBounds && !bounds.Equals(lastBounds);
                hasBounds = true;
                lastBounds = bounds;
                if (changed) { StartMotion(); return; }
            }
            else hasBounds = false;
            if (InMoveLoop(window)) { StartMotion(); return; }
            if (!SuppressSurfaces) return;
            double idle = (Stopwatch.GetTimestamp() - lastChange) * 1000.0 / Stopwatch.Frequency;
            // A missing END may be recovered once GUI_INMOVESIZE has cleared.
            // Holding a native drag motionless keeps the real loop active.
            if (idle < (moveLoop ? 450 : SettleMs)) return;
            moveLoop = false;
            SetSuppression(false);
            SetCadence();
        }

        private bool InMoveLoop(IntPtr window)
        {
            var info = new GuiThreadInfo { Size = Marshal.SizeOf(typeof(GuiThreadInfo)) };
            return targetThread != 0 && GetGUIThreadInfo(targetThread, ref info) &&
                (info.Flags & 2) != 0 && info.MoveSize == window;
        }

        private void SetSuppression(bool value)
        {
            lock (gate)
            {
                if (disposed || suppressed == value) return;
                suppressed = value;
                revision++;
                needsLayout = true;
                if (value) SetCloak(true);
                QueueLayout();
            }
        }

        // Caller holds gate. Coalesce new WinEvents behind at most one UI request.
        private void QueueLayout()
        {
            if (queued || disposed) return;
            queued = true;
            renderer.BeginInvoke(DispatcherPriority.Render, new Action(ApplyLayout));
        }

        private void ApplyLayout()
        {
            int version;
            IntPtr window;
            lock (gate) { queued = false; if (disposed || !needsLayout) return; version = revision; window = target; }
            Rect before, after;
            bool visibleBefore = TryBounds(window, out before);
            // May enter WPF or access the media engine. Never hold the observer lock here.
            try { align(); }
            catch (Exception) { return; } // The timer retries; keep the old rectangle cloaked.
            bool visibleAfter = TryBounds(window, out after);
            lock (gate)
            {
                if (disposed || revision != version) return;
                if (!suppressed)
                {
                    if (visibleBefore != visibleAfter || !before.Equals(after)) return;
                    // Entry zero is the wallpaper. Paused/minimized sessions leave it hidden.
                    if (surfaces.Length != 0 && IsOurs(surfaces[0]) && IsWindowVisible(surfaces[0]))
                    {
                        Rect actual;
                        IntPtr previousDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
                        bool positioned;
                        try { positioned = visibleAfter && GetWindowRect(surfaces[0], out actual) && actual.Equals(after); }
                        finally { if (previousDpi != IntPtr.Zero) SetThreadDpiAwarenessContext(previousDpi); }
                        if (!positioned) return;
                    }
                    SetCloak(false);
                    foreach (bool stillCloaked in cloaked) if (stillCloaked) return;
                }
                needsLayout = false;
            }
        }

        private void SetCloak(bool value)
        {
            int flag = value ? 1 : 0;
            for (int i = 0; i < surfaces.Length; i++)
                if (!IsOurs(surfaces[i])) cloaked[i] = false;
                else if (cloaked[i] != value &&
                    DwmSetWindowAttribute(surfaces[i], 13, ref flag, sizeof(int)) == 0)
                    cloaked[i] = value;
        }

        private static bool TryBounds(IntPtr window, out Rect bounds)
        {
            bounds = new Rect();
            return window != IntPtr.Zero && IsWindowVisible(window) && !IsIconic(window) &&
                DwmGetWindowAttribute(window, 9, out bounds, Marshal.SizeOf(typeof(Rect))) == 0 &&
                bounds.Right > bounds.Left && bounds.Bottom > bounds.Top;
        }

        private static bool IsOurs(IntPtr window)
        {
            uint process;
            return window != IntPtr.Zero && GetWindowThreadProcessId(window, out process) != 0 && process == OwnProcess;
        }

        private void Unhook()
        {
            if (locationHook != IntPtr.Zero) { UnhookWinEvent(locationHook); locationHook = IntPtr.Zero; }
            if (dragHook != IntPtr.Zero) { UnhookWinEvent(dragHook); dragHook = IntPtr.Zero; }
            timer.Stop();
            moveLoop = false;
        }

        public void Dispose()
        {
            renderer.VerifyAccess();
            lock (gate) { if (disposed) return; disposed = true; }
            observer.Invoke(new Action(delegate() {
                Unhook();
                lock (gate) { target = IntPtr.Zero; suppressed = false; SetCloak(false); }
                observer.BeginInvokeShutdown(DispatcherPriority.Send);
            }));
            thread.Join();
        }

        [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] private struct GuiThreadInfo
        {
            public int Size, Flags;
            public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
            public Rect CaretRect;
        }
        private delegate void WinEventProc(IntPtr hook, uint kind, IntPtr window, int obj, int child, uint thread, uint time);
        [DllImport("user32.dll")] private static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr module, WinEventProc proc, uint process, uint thread, uint flags);
        [DllImport("user32.dll")] private static extern bool UnhookWinEvent(IntPtr hook);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
        [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Rect bounds);
        [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int attr, out Rect rect, int size);
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr window, int attr, ref int value, int size);
    }
}
