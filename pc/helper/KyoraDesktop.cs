// KyoraDesktop: Kyora's small Windows helper, for what Electron cannot do by itself.
//
//   • desktop.attach / fit / detach: the HUD behind the desktop icons, as the wallpaper (WorkerW on
//     classic desktops, a child of Progman between the icons and the wallpaper on Windows 11 24H2).
//   • window.bottom: the fallback, a window kept just above the desktop.
//   • mouse.watch: clicks, moves and the wheel on the bare desktop, read with Raw Input (no hooks)
//     and sent to Kyora, which hands them to the HUD. Clicks on desktop icons are left alone.
//   • fullscreen.watch: a full-screen app (a game, a video) covers the desktop: the HUD rests.
//   • power.status, volume.get/set (Core Audio), brightness.get/set (WMI), media.key,
//     wallpaper.set, clipboard.files, speech.voices / speech.synthesize (Windows' own voices).
//
// Protocol: one JSON object per line. Kyora writes {id, method, params} to stdin; the helper answers
// {id, result} or {id, error} and sends events {event, data}: mouse, desktop, fullscreen.
//
// It is compiled on the user's PC at setup by the C# compiler that comes with Windows
// (.NET Framework 4, C# 5), so nothing here is downloaded as a program: keep to C# 5 (no string
// interpolation, no ?. operator, no nameof, no expression-bodied members, no property initialisers).
using System;
using System.Collections;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Security;
using System.Speech.AudioFormat;
using System.Speech.Synthesis;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Automation;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("KyoraDesktop")]
[assembly: System.Reflection.AssemblyDescription("Kyora's desktop helper")]
[assembly: System.Reflection.AssemblyProduct("Kyora")]
[assembly: System.Reflection.AssemblyVersion("2026.12.8.0")]

namespace Kyora
{
    static class Program
    {
        public const string Version = "2026.12.08";

        [STAThread]
        static int Main(string[] args)
        {
            if (args.Length == 0 || args[0] != "--serve")
            {
                Console.Error.WriteLine("KyoraDesktop " + Version + " - started by Kyora (KyoraDesktop.exe --serve).");
                return 2;
            }
            Native.EnableDpiAwareness();
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs e) { Host.Warn("UI thread: " + e.Exception); };
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs e) { Host.Warn("unhandled: " + e.ExceptionObject); };
            return new Host().Run();
        }
    }

    /// <summary>Thrown for a request that cannot be carried out; its message goes back to Kyora.</summary>
    class HelperException : Exception
    {
        public HelperException(string message) : base(message) { }
    }

    sealed class Host
    {
        static readonly object writeLock = new object();
        static Stream stdout;
        static readonly UTF8Encoding utf8 = new UTF8Encoding(false);

        SynchronizationContext ui;
        HelperWindow window;
        readonly Desktop desktop = new Desktop();
        MouseWatcher mouse;
        FullscreenWatcher fullscreen;

        public int Run()
        {
            stdout = Console.OpenStandardOutput();
            window = new HelperWindow(this);
            // A Windows Forms context for this thread, so the stdin reader can hand requests over.
            WindowsFormsSynchronizationContext.AutoInstall = true;
            ui = new WindowsFormsSynchronizationContext();
            SynchronizationContext.SetSynchronizationContext(ui);
            mouse = new MouseWatcher(this, window);
            fullscreen = new FullscreenWatcher();

            Thread reader = new Thread(ReadLoop);
            reader.IsBackground = true;
            reader.Name = "stdin";
            reader.Start();

            System.Windows.Forms.Timer health = new System.Windows.Forms.Timer();
            health.Interval = 2000;
            health.Tick += delegate { CheckDesktop(); };
            health.Start();

            Application.Run();
            window.DestroyHandle();
            return 0;
        }

        // Lines from Kyora: parsed on the reader thread, carried out on the window thread (or the
        // thread pool for slow work).
        void ReadLoop()
        {
            try
            {
                StreamReader input = new StreamReader(Console.OpenStandardInput(), utf8);
                string line;
                while ((line = input.ReadLine()) != null)
                {
                    line = line.Trim();
                    if (line.Length == 0) continue;
                    Dictionary<string, object> request;
                    try { request = new JavaScriptSerializer().DeserializeObject(line) as Dictionary<string, object>; }
                    catch (Exception e) { Warn("bad request line: " + e.Message); continue; }
                    if (request == null) continue;
                    Dispatch(request);
                }
            }
            catch (Exception e) { Warn("stdin: " + e.Message); }
            // Kyora has gone (or closed the pipe): end.
            ui.Post(delegate { Application.ExitThread(); }, null);
        }

        static readonly HashSet<string> backgroundMethods = new HashSet<string> {
            "ping", "power.status", "volume.get", "volume.set", "brightness.get", "brightness.set",
            "speech.voices", "speech.synthesize", "wallpaper.set", "media.key",
        };

        void Dispatch(Dictionary<string, object> request)
        {
            object id = request.ContainsKey("id") ? request["id"] : null;
            string method = request.ContainsKey("method") ? request["method"] as string : null;
            Dictionary<string, object> p = request.ContainsKey("params") ? request["params"] as Dictionary<string, object> : null;
            if (p == null) p = new Dictionary<string, object>();
            if (method == null) { Reply(id, null, "no method"); return; }
            WaitCallback run = delegate
            {
                object result;
                try { result = Handle(method, p); }
                catch (HelperException e) { Reply(id, null, e.Message); return; }
                catch (Exception e) { Reply(id, null, method + ": " + e.GetType().Name + ": " + e.Message); return; }
                Reply(id, result, null);
            };
            if (backgroundMethods.Contains(method)) ThreadPool.QueueUserWorkItem(run);
            else ui.Post(delegate { run(null); }, null);
        }

        object Handle(string method, Dictionary<string, object> p)
        {
            switch (method)
            {
                case "ping":
                    return Obj("pong", true, "version", Program.Version);
                case "desktop.attach":
                    return desktop.Attach(Json.Handle(p, "hwnd"), Json.Bool(p, "child", true), Json.Str(p, "layered", "auto"));
                case "desktop.fit":
                    return desktop.Fit(Json.Handle(p, "hwnd"));
                case "desktop.detach":
                    desktop.Detach(Json.Handle(p, "hwnd"));
                    return Obj("ok", true);
                case "desktop.info":
                    return desktop.Info();
                case "desktop.visibleAt":
                    return desktop.VisibleAt(Json.Handle(p, "hwnd"), Json.Points(p, "points"));
                case "window.bottom":
                    desktop.KeepAtBottom(Json.Handle(p, "hwnd"));
                    return Obj("ok", true);
                case "mouse.watch":
                    mouse.Watch(Json.Handle(p, "hwnd"));
                    return Obj("ok", true);
                case "mouse.stop":
                    mouse.Stop();
                    return Obj("ok", true);
                case "fullscreen.watch":
                    fullscreen.Watch(Json.Int(p, "pid", 0));
                    return Obj("active", fullscreen.Active);
                case "clipboard.files":
                    return Obj("files", ClipboardFiles());
                case "power.status":
                    return Power.Status();
                case "volume.get":
                    return Volume.Get();
                case "volume.set":
                    return Volume.Set(Json.Double(p, "level", -1), p.ContainsKey("muted") ? (object)Json.Bool(p, "muted", false) : null);
                case "brightness.get":
                    return Obj("level", Brightness.Get());
                case "brightness.set":
                    Brightness.Set(Json.Double(p, "level", 0.5));
                    return Obj("ok", true);
                case "media.key":
                    Media.Press(Json.Str(p, "key", ""));
                    return Obj("ok", true);
                case "wallpaper.set":
                    Wallpaper.Set(Json.Str(p, "path", ""));
                    return Obj("ok", true);
                case "speech.voices":
                    return Obj("voices", Speech.Voices());
                case "speech.synthesize":
                    return Speech.Synthesize(Json.Str(p, "text", ""), Json.Str(p, "voice", ""), Json.Int(p, "rate", 0), Json.Double(p, "pitch", 1.0), Json.Int(p, "sampleRate", 24000));
                default:
                    throw new HelperException("unknown method " + method);
            }
        }

        static List<string> ClipboardFiles()
        {
            List<string> files = new List<string>();
            for (int attempt = 0; attempt < 4; attempt++)
            {
                try
                {
                    if (Clipboard.ContainsFileDropList())
                        foreach (string f in Clipboard.GetFileDropList()) files.Add(f);
                    return files;
                }
                catch (ExternalException) { Thread.Sleep(60); } // another app holds the clipboard
            }
            return files;
        }

        // Explorer restarted, or the desktop window Kyora sat in is gone: tell Kyora to attach again.
        public void OnExplorerRestarted()
        {
            desktop.Forget();
            Event("desktop", Obj("event", "lost", "reason", "explorer restarted"));
        }

        void CheckDesktop()
        {
            string why = desktop.CheckAttached();
            if (why != null) Event("desktop", Obj("event", "lost", "reason", why));
        }

        public IntPtr AttachedHud { get { return desktop.AttachedWindow; } }

        // Output ------------------------------------------------------------------------------------

        public static Dictionary<string, object> Obj(params object[] pairs)
        {
            Dictionary<string, object> d = new Dictionary<string, object>();
            for (int i = 0; i + 1 < pairs.Length; i += 2) d[(string)pairs[i]] = pairs[i + 1];
            return d;
        }

        static void Reply(object id, object result, string error)
        {
            Dictionary<string, object> msg = new Dictionary<string, object>();
            msg["id"] = id;
            if (error != null) msg["error"] = error; else msg["result"] = result;
            Write(msg);
        }

        public static void Event(string name, object data)
        {
            Write(Obj("event", name, "data", data));
        }

        static void Write(Dictionary<string, object> msg)
        {
            JavaScriptSerializer json = new JavaScriptSerializer();
            json.MaxJsonLength = int.MaxValue;
            byte[] bytes = utf8.GetBytes(json.Serialize(msg) + "\n");
            lock (writeLock)
            {
                try { stdout.Write(bytes, 0, bytes.Length); stdout.Flush(); }
                catch (IOException) { /* Kyora has gone */ }
            }
        }

        public static void Warn(string text)
        {
            try { Console.Error.WriteLine(text); } catch (Exception) { }
        }
    }

    /// <summary>The helper's hidden top-level window: Raw Input arrives here, and so does
    /// "TaskbarCreated", which Windows broadcasts when Explorer restarts (a message-only window would
    /// not hear it).</summary>
    sealed class HelperWindow : NativeWindow
    {
        readonly Host host;
        readonly int taskbarCreated;
        public Action<IntPtr> RawInput;

        public HelperWindow(Host host)
        {
            this.host = host;
            taskbarCreated = Native.RegisterWindowMessage("TaskbarCreated");
            CreateParams cp = new CreateParams();
            cp.Caption = "KyoraDesktopHelper";
            cp.Style = unchecked((int)Native.WS_POPUP);
            cp.ExStyle = Native.WS_EX_TOOLWINDOW;
            CreateHandle(cp);
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == Native.WM_INPUT)
            {
                if (RawInput != null) RawInput(m.LParam);
            }
            else if (taskbarCreated != 0 && m.Msg == taskbarCreated)
            {
                host.OnExplorerRestarted();
            }
            base.WndProc(ref m);
        }
    }

    // MARK: The desktop ---------------------------------------------------------------------------

    sealed class Desktop
    {
        IntPtr attached = IntPtr.Zero;
        IntPtr parent = IntPtr.Zero;
        string mode = "none";

        public IntPtr AttachedWindow { get { return attached; } }

        public void Forget()
        {
            attached = IntPtr.Zero;
            parent = IntPtr.Zero;
            mode = "none";
        }

        /// <summary>Asks Progman for the wallpaper window (WorkerW). Every wallpaper program sends this
        /// undocumented message; Explorer then splits the desktop into icons and wallpaper.</summary>
        static IntPtr SummonWorkerW(out IntPtr progman)
        {
            progman = Native.FindWindow("Progman", null);
            if (progman == IntPtr.Zero) return IntPtr.Zero;
            UIntPtr result;
            Native.SendMessageTimeout(progman, 0x052C, new UIntPtr(0xD), new IntPtr(0x1), Native.SMTO_NORMAL, 1000, out result);
            Native.SendMessageTimeout(progman, 0x052C, UIntPtr.Zero, IntPtr.Zero, Native.SMTO_NORMAL, 1000, out result);
            return progman;
        }

        /// <summary>The top-level window holding the icons (SHELLDLL_DefView): a WorkerW on classic
        /// desktops, Progman on Windows 11 24H2 or when no WorkerW was made.</summary>
        static IntPtr IconsHost()
        {
            IntPtr found = IntPtr.Zero;
            Native.EnumWindowsProc each = delegate(IntPtr top, IntPtr l)
            {
                if (Native.FindWindowEx(top, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero) { found = top; return false; }
                return true;
            };
            Native.EnumWindows(each, IntPtr.Zero);
            GC.KeepAlive(each);
            return found;
        }

        public Dictionary<string, object> Attach(IntPtr hwnd, bool childStyle, string layered)
        {
            if (!Native.IsWindow(hwnd)) throw new HelperException("not a window");
            IntPtr progman;
            if (SummonWorkerW(out progman) == IntPtr.Zero) return Host.Obj("mode", "none", "detail", "no Progman (is Explorer running?)");

            // Windows 11 24H2 and later: the icons (SHELLDLL_DefView) and the wallpaper (WorkerW) are
            // both children of Progman. Kyora goes between them: under the icons, over the wallpaper.
            IntPtr defView = Native.FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
            IntPtr innerWorker = Native.FindWindowEx(progman, IntPtr.Zero, "WorkerW", null);
            if (defView != IntPtr.Zero && innerWorker != IntPtr.Zero)
            {
                bool useLayered = layered == "auto" || layered == "true" || layered == "on";
                MakeChild(hwnd, childStyle, useLayered);
                Native.SetParent(hwnd, progman);
                Native.SetWindowPos(hwnd, defView, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
                Native.SetWindowPos(innerWorker, hwnd, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
                attached = hwnd; parent = progman; mode = "progman";
                Fit(hwnd);
                return Host.Obj("mode", mode, "detail", "24H2 desktop" + (useLayered ? ", layered" : "") + (childStyle ? ", child" : ", popup"));
            }

            // Classic desktops: the top-level WorkerW right after the one holding the icons draws the
            // wallpaper. Kyora becomes its child.
            IntPtr iconsHost = IconsHost();
            IntPtr worker = iconsHost == IntPtr.Zero ? IntPtr.Zero : Native.FindWindowEx(IntPtr.Zero, iconsHost, "WorkerW", null);
            if (worker == IntPtr.Zero)
            {
                // Some builds keep the icons in Progman and put the WorkerW before it.
                IntPtr candidate = IntPtr.Zero;
                while ((candidate = Native.FindWindowEx(IntPtr.Zero, candidate, "WorkerW", null)) != IntPtr.Zero)
                {
                    if (Native.FindWindowEx(candidate, IntPtr.Zero, "SHELLDLL_DefView", null) == IntPtr.Zero) { worker = candidate; break; }
                }
            }
            if (worker == IntPtr.Zero) return Host.Obj("mode", "none", "detail", "no wallpaper window (WorkerW) after asking Progman");
            MakeChild(hwnd, childStyle, layered == "true" || layered == "on");
            Native.SetParent(hwnd, worker);
            attached = hwnd; parent = worker; mode = "workerw";
            Fit(hwnd);
            return Host.Obj("mode", mode, "detail", "classic desktop" + (childStyle ? ", child" : ", popup"));
        }

        static void MakeChild(IntPtr hwnd, bool childStyle, bool layered)
        {
            long style = Native.GetWindowLongPtr(hwnd, Native.GWL_STYLE).ToInt64();
            style &= ~(long)(Native.WS_CAPTION | Native.WS_THICKFRAME | Native.WS_SYSMENU | Native.WS_MAXIMIZEBOX | Native.WS_MINIMIZEBOX);
            if (childStyle) { style &= ~(long)Native.WS_POPUP; style |= Native.WS_CHILD; }
            style |= Native.WS_VISIBLE;
            Native.SetWindowLongPtr(hwnd, Native.GWL_STYLE, new IntPtr(style));
            long ex = Native.GetWindowLongPtr(hwnd, Native.GWL_EXSTYLE).ToInt64();
            ex &= ~(long)Native.WS_EX_APPWINDOW;
            ex |= Native.WS_EX_NOACTIVATE;
            if (layered) ex |= Native.WS_EX_LAYERED; else ex &= ~(long)Native.WS_EX_LAYERED;
            Native.SetWindowLongPtr(hwnd, Native.GWL_EXSTYLE, new IntPtr(ex));
            if (layered) Native.SetLayeredWindowAttributes(hwnd, 0, 255, Native.LWA_ALPHA);
        }

        /// <summary>Covers the primary screen, in the parent's coordinates (the parent spans every screen).</summary>
        public Dictionary<string, object> Fit(IntPtr hwnd)
        {
            if (!Native.IsWindow(hwnd)) throw new HelperException("not a window");
            Native.RECT screen = Native.PrimaryMonitor();
            IntPtr owner = Native.GetParent(hwnd);
            Native.POINT[] corners = new Native.POINT[2];
            corners[0].X = screen.Left; corners[0].Y = screen.Top;
            corners[1].X = screen.Right; corners[1].Y = screen.Bottom;
            if (owner != IntPtr.Zero) Native.MapWindowPoints(IntPtr.Zero, owner, corners, 2);
            int w = corners[1].X - corners[0].X, h = corners[1].Y - corners[0].Y;
            Native.SetWindowPos(hwnd, IntPtr.Zero, corners[0].X, corners[0].Y, w, h,
                Native.SWP_NOZORDER | Native.SWP_NOACTIVATE | Native.SWP_FRAMECHANGED | Native.SWP_SHOWWINDOW);
            return Host.Obj("x", corners[0].X, "y", corners[0].Y, "width", w, "height", h);
        }

        public void Detach(IntPtr hwnd)
        {
            if (!Native.IsWindow(hwnd)) return;
            Native.SetParent(hwnd, IntPtr.Zero);
            long style = Native.GetWindowLongPtr(hwnd, Native.GWL_STYLE).ToInt64();
            style &= ~(long)Native.WS_CHILD;
            style |= Native.WS_POPUP;
            Native.SetWindowLongPtr(hwnd, Native.GWL_STYLE, new IntPtr(style));
            long ex = Native.GetWindowLongPtr(hwnd, Native.GWL_EXSTYLE).ToInt64();
            ex &= ~(long)(Native.WS_EX_LAYERED | Native.WS_EX_NOACTIVATE);
            Native.SetWindowLongPtr(hwnd, Native.GWL_EXSTYLE, new IntPtr(ex));
            Native.RECT screen = Native.PrimaryMonitor();
            Native.SetWindowPos(hwnd, IntPtr.Zero, screen.Left, screen.Top, screen.Right - screen.Left, screen.Bottom - screen.Top,
                Native.SWP_NOZORDER | Native.SWP_NOACTIVATE | Native.SWP_FRAMECHANGED);
            if (attached == hwnd) Forget();
        }

        /// <summary>The fallback: a normal window directly above the desktop (icons hidden under it).</summary>
        public void KeepAtBottom(IntPtr hwnd)
        {
            if (!Native.IsWindow(hwnd)) throw new HelperException("not a window");
            IntPtr host = IconsHost();
            if (host == IntPtr.Zero) host = Native.FindWindow("Progman", null);
            IntPtr above = host == IntPtr.Zero ? IntPtr.Zero : Native.GetWindow(host, Native.GW_HWNDPREV);
            if (above == hwnd) return;
            IntPtr after = above == IntPtr.Zero ? Native.HWND_BOTTOM : above;
            Native.SetWindowPos(hwnd, after, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        }

        /// <summary>Null while Kyora is still in place; otherwise why it is not.</summary>
        public string CheckAttached()
        {
            if (attached == IntPtr.Zero) return null;
            if (!Native.IsWindow(attached)) { Forget(); return "the HUD window is gone"; }
            if (!Native.IsWindow(parent)) { Forget(); return "the desktop window is gone"; }
            if (Native.GetParent(attached) != parent) { Forget(); return "the HUD left the desktop"; }
            return null;
        }

        /// <summary>For each point (screen pixels): does the desktop, or the HUD itself, show there, rather
        /// than another app's window, the taskbar or a menu? Only there can a look at the screen tell
        /// whether the HUD is really drawn.</summary>
        public Dictionary<string, object> VisibleAt(IntPtr hud, List<Native.POINT> points)
        {
            List<object> visible = new List<object>();
            foreach (Native.POINT pt in points)
            {
                IntPtr w = Native.WindowFromPoint(pt);
                bool seen = false;
                if (w != IntPtr.Zero)
                {
                    IntPtr root = Native.GetAncestor(w, Native.GA_ROOT);
                    string cls = Native.ClassOf(root);
                    seen = root == hud || cls == "Progman" || cls == "WorkerW";
                }
                visible.Add(seen);
            }
            return Host.Obj("visible", visible);
        }

        public Dictionary<string, object> Info()
        {
            IntPtr progman = Native.FindWindow("Progman", null);
            IntPtr host = IconsHost();
            return Host.Obj(
                "mode", mode,
                "progman", progman.ToInt64().ToString(CultureInfo.InvariantCulture),
                "iconsHost", Native.ClassOf(host),
                "innerWorkerW", progman != IntPtr.Zero && Native.FindWindowEx(progman, IntPtr.Zero, "WorkerW", null) != IntPtr.Zero,
                "build", Native.WindowsVersion());
        }
    }

    // MARK: Mouse on the desktop --------------------------------------------------------------------

    /// <summary>Raw Input (RIDEV_INPUTSINK: also while another app is in front) tells the helper about
    /// every mouse event; those over the bare desktop go to Kyora.</summary>
    sealed class MouseWatcher
    {
        readonly Host host;
        readonly HelperWindow window;
        bool registered;
        IntPtr hud = IntPtr.Zero;
        readonly System.Windows.Forms.Timer flush = new System.Windows.Forms.Timer();
        Native.POINT pending;
        bool hasPending;
        int lastMoveTick;
        Native.POINT lastSent;
        bool inside;
        readonly Dictionary<string, bool> pressed = new Dictionary<string, bool>();
        readonly Dictionary<string, int> lastDownTick = new Dictionary<string, int>();
        readonly Dictionary<string, Native.POINT> lastDownAt = new Dictionary<string, Native.POINT>();
        readonly Dictionary<string, int> clicks = new Dictionary<string, int>();

        public MouseWatcher(Host host, HelperWindow window)
        {
            this.host = host;
            this.window = window;
            window.RawInput = OnRawInput;
            flush.Interval = 30;
            flush.Tick += delegate { if (hasPending) SendMove(); };
        }

        public void Watch(IntPtr hudWindow)
        {
            hud = hudWindow;
            if (!registered)
            {
                Native.RAWINPUTDEVICE[] devices = new Native.RAWINPUTDEVICE[1];
                devices[0].usUsagePage = 0x01; // generic desktop
                devices[0].usUsage = 0x02;     // mouse
                devices[0].dwFlags = Native.RIDEV_INPUTSINK;
                devices[0].hwndTarget = window.Handle;
                if (!Native.RegisterRawInputDevices(devices, 1, (uint)Marshal.SizeOf(typeof(Native.RAWINPUTDEVICE))))
                    throw new HelperException("Raw Input registration failed: " + new Win32Exception(Marshal.GetLastWin32Error()).Message);
                registered = true;
            }
            flush.Start();
        }

        public void Stop()
        {
            if (registered)
            {
                Native.RAWINPUTDEVICE[] devices = new Native.RAWINPUTDEVICE[1];
                devices[0].usUsagePage = 0x01;
                devices[0].usUsage = 0x02;
                devices[0].dwFlags = Native.RIDEV_REMOVE;
                devices[0].hwndTarget = IntPtr.Zero;
                Native.RegisterRawInputDevices(devices, 1, (uint)Marshal.SizeOf(typeof(Native.RAWINPUTDEVICE)));
                registered = false;
            }
            flush.Stop();
        }

        void OnRawInput(IntPtr handle)
        {
            if (!registered) return;
            Native.RAWINPUT raw;
            uint size = (uint)Marshal.SizeOf(typeof(Native.RAWINPUT));
            uint got = Native.GetRawInputData(handle, Native.RID_INPUT, out raw, ref size, (uint)Marshal.SizeOf(typeof(Native.RAWINPUTHEADER)));
            if (got == uint.MaxValue || raw.header.dwType != Native.RIM_TYPEMOUSE) return;
            Native.POINT pt;
            if (!Native.GetCursorPos(out pt)) return;
            ushort f = raw.mouse.usButtonFlags;
            if ((f & 0x0001) != 0) Down("left", pt);
            if ((f & 0x0002) != 0) Up("left", pt);
            if ((f & 0x0004) != 0) Down("right", pt);
            if ((f & 0x0008) != 0) Up("right", pt);
            if ((f & 0x0010) != 0) Down("middle", pt);
            if ((f & 0x0020) != 0) Up("middle", pt);
            if ((f & 0x0400) != 0) Wheel((short)raw.mouse.usButtonData, pt);
            if (pt.X != lastSent.X || pt.Y != lastSent.Y)
            {
                pending = pt;
                hasPending = true;
                if (unchecked(Environment.TickCount - lastMoveTick) >= 16) SendMove();
            }
        }

        bool AnyPressed()
        {
            foreach (KeyValuePair<string, bool> kv in pressed) if (kv.Value) return true;
            return false;
        }

        void SendMove()
        {
            hasPending = false;
            lastMoveTick = Environment.TickCount;
            Native.POINT pt = pending;
            lastSent = pt;
            if (AnyPressed() || DesktopAt(pt))
            {
                inside = true;
                Host.Event("mouse", Host.Obj("kind", "move", "x", pt.X, "y", pt.Y));
            }
            else if (inside)
            {
                inside = false;
                Host.Event("mouse", Host.Obj("kind", "leave", "x", pt.X, "y", pt.Y));
            }
        }

        void Down(string button, Native.POINT pt)
        {
            if (!DesktopAt(pt) || IconAt(pt)) { pressed[button] = false; return; }
            int now = Environment.TickCount;
            int count = 1;
            int last;
            Native.POINT at;
            if (lastDownTick.TryGetValue(button, out last) && lastDownAt.TryGetValue(button, out at)
                && unchecked(now - last) <= Native.GetDoubleClickTime()
                && Math.Abs(at.X - pt.X) <= Native.GetSystemMetrics(Native.SM_CXDOUBLECLK) / 2
                && Math.Abs(at.Y - pt.Y) <= Native.GetSystemMetrics(Native.SM_CYDOUBLECLK) / 2)
            {
                int previous;
                clicks.TryGetValue(button, out previous);
                count = Math.Min(3, previous + 1);
            }
            lastDownTick[button] = now;
            lastDownAt[button] = pt;
            clicks[button] = count;
            pressed[button] = true;
            inside = true;
            Host.Event("mouse", Host.Obj("kind", "down", "x", pt.X, "y", pt.Y, "button", button, "clicks", count));
        }

        void Up(string button, Native.POINT pt)
        {
            bool was;
            if (!pressed.TryGetValue(button, out was) || !was) return;
            pressed[button] = false;
            int count;
            clicks.TryGetValue(button, out count);
            Host.Event("mouse", Host.Obj("kind", "up", "x", pt.X, "y", pt.Y, "button", button, "clicks", Math.Max(1, count)));
        }

        void Wheel(short delta, Native.POINT pt)
        {
            if (!DesktopAt(pt)) return;
            Host.Event("mouse", Host.Obj("kind", "wheel", "x", pt.X, "y", pt.Y, "delta", (int)delta));
        }

        /// <summary>The point is on the desktop itself (not on an app's window).</summary>
        bool DesktopAt(Native.POINT pt)
        {
            if (hud == IntPtr.Zero || host.AttachedHud == IntPtr.Zero) return false;
            IntPtr w = Native.WindowFromPoint(pt);
            if (w == IntPtr.Zero) return false;
            IntPtr root = Native.GetAncestor(w, Native.GA_ROOT);
            string cls = Native.ClassOf(root);
            return cls == "Progman" || cls == "WorkerW";
        }

        /// <summary>A desktop icon (or its name being edited) is under the point: UI Automation, on a
        /// worker thread with a short timeout, because Explorer may be busy.</summary>
        static bool IconAt(Native.POINT pt)
        {
            bool result = false;
            ManualResetEvent done = new ManualResetEvent(false);
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    AutomationElement e = AutomationElement.FromPoint(new System.Windows.Point(pt.X, pt.Y));
                    if (e != null)
                    {
                        ControlType t = e.Current.ControlType;
                        if (t == ControlType.ListItem || t == ControlType.Edit) result = true;
                        else
                        {
                            AutomationElement parent = TreeWalker.ControlViewWalker.GetParent(e);
                            if (parent != null && parent.Current.ControlType == ControlType.ListItem) result = true;
                        }
                    }
                }
                catch (Exception) { /* no answer: treat as bare desktop */ }
                done.Set();
            });
            done.WaitOne(250);
            return result;
        }
    }

    // MARK: Full-screen apps ---------------------------------------------------------------------------

    sealed class FullscreenWatcher
    {
        readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
        int ownPid;
        bool active;
        bool watching;

        public bool Active { get { return active; } }

        public FullscreenWatcher()
        {
            timer.Interval = 1500;
            timer.Tick += delegate { Poll(); };
        }

        public void Watch(int pid)
        {
            ownPid = pid;
            if (!watching) { watching = true; timer.Start(); }
            Poll();
        }

        void Poll()
        {
            bool now = Measure();
            if (now == active) return;
            active = now;
            Host.Event("fullscreen", Host.Obj("active", now));
        }

        bool Measure()
        {
            IntPtr fg = Native.GetForegroundWindow();
            if (fg == IntPtr.Zero) return false;
            uint pid;
            Native.GetWindowThreadProcessId(fg, out pid);
            // Kyora's own windows (focus mode is full screen too) never count.
            if (ownPid != 0 && pid == (uint)ownPid) return false;
            string cls = Native.ClassOf(fg);
            if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd") return false;
            int state;
            if (Native.SHQueryUserNotificationState(out state) == 0 && (state == 2 || state == 3 || state == 4)) return true;
            // Borderless "full screen" windows (most games and video players).
            Native.RECT r;
            if (!Native.GetWindowRect(fg, out r)) return false;
            IntPtr monitor = Native.MonitorFromWindow(fg, Native.MONITOR_DEFAULTTONEAREST);
            Native.MONITORINFO mi = new Native.MONITORINFO();
            mi.cbSize = Marshal.SizeOf(typeof(Native.MONITORINFO));
            if (!Native.GetMonitorInfo(monitor, ref mi)) return false;
            return r.Left <= mi.rcMonitor.Left && r.Top <= mi.rcMonitor.Top && r.Right >= mi.rcMonitor.Right && r.Bottom >= mi.rcMonitor.Bottom;
        }
    }

    // MARK: Power, volume, brightness, media keys, wallpaper -------------------------------------------

    static class Power
    {
        public static Dictionary<string, object> Status()
        {
            Native.SYSTEM_POWER_STATUS s;
            if (!Native.GetSystemPowerStatus(out s)) throw new HelperException("GetSystemPowerStatus failed");
            bool hasBattery = s.BatteryFlag != 128 && s.BatteryFlag != 255;
            object percent = (s.BatteryLifePercent == 255 || !hasBattery) ? null : (object)(int)s.BatteryLifePercent;
            bool onAC = s.ACLineStatus != 0; // 255 (unknown) counts as plugged in, like a desktop PC
            return Host.Obj("batteryPercent", percent, "onAC", onAC, "batterySaver", s.SystemStatusFlag == 1,
                "charging", (s.BatteryFlag & 8) != 0, "hasBattery", hasBattery);
        }
    }

    static class Volume
    {
        static IAudioEndpointVolume Endpoint()
        {
            IMMDeviceEnumerator enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
            IMMDevice device;
            int hr = enumerator.GetDefaultAudioEndpoint(0 /* render */, 1 /* multimedia */, out device);
            if (hr != 0 || device == null) throw new HelperException("No speakers or headphones are connected");
            Guid iid = typeof(IAudioEndpointVolume).GUID;
            object o;
            hr = device.Activate(ref iid, 23 /* CLSCTX_ALL */, IntPtr.Zero, out o);
            if (hr != 0 || o == null) throw new HelperException("The audio device has no volume control (0x" + hr.ToString("X8") + ")");
            return (IAudioEndpointVolume)o;
        }

        public static Dictionary<string, object> Get()
        {
            IAudioEndpointVolume v = Endpoint();
            float level;
            bool muted;
            Marshal.ThrowExceptionForHR(v.GetMasterVolumeLevelScalar(out level));
            Marshal.ThrowExceptionForHR(v.GetMute(out muted));
            return Host.Obj("level", Math.Round(level, 3), "muted", muted);
        }

        public static Dictionary<string, object> Set(double level, object muted)
        {
            IAudioEndpointVolume v = Endpoint();
            Guid context = Guid.Empty;
            if (level >= 0)
            {
                float scalar = (float)Math.Max(0, Math.Min(1, level));
                Marshal.ThrowExceptionForHR(v.SetMasterVolumeLevelScalar(scalar, ref context));
                if (scalar > 0 && muted == null) Marshal.ThrowExceptionForHR(v.SetMute(false, ref context));
            }
            if (muted != null) Marshal.ThrowExceptionForHR(v.SetMute((bool)muted, ref context));
            return Get();
        }
    }

    static class Brightness
    {
        // Built-in displays answer through WMI; external monitors usually do not (DDC/CI is not used).
        public static double Get()
        {
            using (ManagementObjectSearcher s = new ManagementObjectSearcher("root\\WMI", "SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE"))
            {
                foreach (ManagementObject o in s.Get())
                {
                    using (o) return Convert.ToDouble(o["CurrentBrightness"], CultureInfo.InvariantCulture) / 100.0;
                }
            }
            throw new HelperException("This display does not let Windows set its brightness");
        }

        public static void Set(double level)
        {
            byte percent = (byte)Math.Round(Math.Max(0, Math.Min(1, level)) * 100);
            using (ManagementObjectSearcher s = new ManagementObjectSearcher("root\\WMI", "SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE"))
            {
                foreach (ManagementObject o in s.Get())
                {
                    using (o) { o.InvokeMethod("WmiSetBrightness", new object[] { (uint)1, percent }); return; }
                }
            }
            throw new HelperException("This display does not let Windows set its brightness");
        }
    }

    static class Media
    {
        public static void Press(string key)
        {
            byte vk;
            switch (key)
            {
                case "playpause": vk = 0xB3; break;
                case "next": vk = 0xB0; break;
                case "previous": vk = 0xB1; break;
                case "stop": vk = 0xB2; break;
                case "mute": vk = 0xAD; break;
                case "volumedown": vk = 0xAE; break;
                case "volumeup": vk = 0xAF; break;
                default: throw new HelperException("unknown media key " + key);
            }
            Native.keybd_event(vk, 0, Native.KEYEVENTF_EXTENDEDKEY, UIntPtr.Zero);
            Native.keybd_event(vk, 0, Native.KEYEVENTF_EXTENDEDKEY | Native.KEYEVENTF_KEYUP, UIntPtr.Zero);
        }
    }

    static class Wallpaper
    {
        public static void Set(string path)
        {
            if (string.IsNullOrEmpty(path) || !File.Exists(path)) throw new HelperException("no such picture: " + path);
            if (!Native.SystemParametersInfo(Native.SPI_SETDESKWALLPAPER, 0, path, Native.SPIF_UPDATEINIFILE | Native.SPIF_SENDCHANGE))
                throw new HelperException("Windows did not take the wallpaper: " + new Win32Exception(Marshal.GetLastWin32Error()).Message);
        }
    }

    // MARK: Windows' own voices (SAPI) -------------------------------------------------------------------

    static class Speech
    {
        public static List<object> Voices()
        {
            List<object> list = new List<object>();
            using (SpeechSynthesizer synth = new SpeechSynthesizer())
            {
                foreach (InstalledVoice v in synth.GetInstalledVoices())
                {
                    if (!v.Enabled) continue;
                    VoiceInfo i = v.VoiceInfo;
                    list.Add(Host.Obj("name", i.Name, "culture", i.Culture == null ? "" : i.Culture.Name,
                        "gender", i.Gender.ToString().ToLowerInvariant(), "age", i.Age.ToString().ToLowerInvariant()));
                }
            }
            return list;
        }

        /// <summary>Text to 16-bit mono PCM (base64), for Kyora's voice effects and the HUD's player.
        /// rate: SAPI steps (-10..10, each about 11.6% faster); pitch: a multiplier, spoken through SSML
        /// prosody in the chosen voice's own language (plain text if the voice will not take it).</summary>
        public static Dictionary<string, object> Synthesize(string text, string voice, int rate, double pitch, int sampleRate)
        {
            if (string.IsNullOrEmpty(text)) return Host.Obj("sampleRate", sampleRate, "pcm16", "");
            if (sampleRate != 8000 && sampleRate != 11025 && sampleRate != 16000 && sampleRate != 22050 && sampleRate != 24000 && sampleRate != 44100 && sampleRate != 48000)
                sampleRate = 24000;
            using (SpeechSynthesizer synth = new SpeechSynthesizer())
            using (MemoryStream pcm = new MemoryStream())
            {
                if (!string.IsNullOrEmpty(voice))
                {
                    try { synth.SelectVoice(voice); }
                    catch (ArgumentException) { throw new HelperException("voice not installed: " + voice); }
                }
                synth.Rate = Math.Max(-10, Math.Min(10, rate));
                synth.SetOutputToAudioStream(pcm, new SpeechAudioFormatInfo(sampleRate, AudioBitsPerSample.Sixteen, AudioChannel.Mono));
                bool pitched = false;
                int percent = (int)Math.Round((pitch - 1.0) * 100.0);
                if (percent != 0 && synth.Voice != null && synth.Voice.Culture != null)
                {
                    string ssml = "<speak version=\"1.0\" xmlns=\"http://www.w3.org/2001/10/synthesis\" xml:lang=\"" + synth.Voice.Culture.Name + "\">"
                        + "<prosody pitch=\"" + (percent > 0 ? "+" : "") + percent.ToString(CultureInfo.InvariantCulture) + "%\">"
                        + SecurityElement.Escape(text) + "</prosody></speak>";
                    try { synth.SpeakSsml(ssml); pitched = true; }
                    catch (Exception) { pcm.SetLength(0); }
                }
                if (!pitched) synth.Speak(text);
                synth.SetOutputToNull();
                return Host.Obj("sampleRate", sampleRate, "pcm16", Convert.ToBase64String(pcm.ToArray()),
                    "voice", synth.Voice == null ? "" : synth.Voice.Name, "pitched", pitched);
            }
        }
    }

    // MARK: JSON parameters ---------------------------------------------------------------------------

    static class Json
    {
        public static IntPtr Handle(Dictionary<string, object> p, string key)
        {
            object v;
            if (!p.TryGetValue(key, out v) || v == null) throw new HelperException("missing " + key);
            long n;
            if (v is string) n = long.Parse((string)v, CultureInfo.InvariantCulture);
            else n = Convert.ToInt64(v, CultureInfo.InvariantCulture);
            return new IntPtr(n);
        }

        public static string Str(Dictionary<string, object> p, string key, string fallback)
        {
            object v;
            if (!p.TryGetValue(key, out v) || v == null) return fallback;
            if (v is bool) return (bool)v ? "true" : "false";
            return Convert.ToString(v, CultureInfo.InvariantCulture);
        }

        public static int Int(Dictionary<string, object> p, string key, int fallback)
        {
            object v;
            if (!p.TryGetValue(key, out v) || v == null) return fallback;
            try { return Convert.ToInt32(v, CultureInfo.InvariantCulture); } catch (Exception) { return fallback; }
        }

        public static double Double(Dictionary<string, object> p, string key, double fallback)
        {
            object v;
            if (!p.TryGetValue(key, out v) || v == null) return fallback;
            try { return Convert.ToDouble(v, CultureInfo.InvariantCulture); } catch (Exception) { return fallback; }
        }

        /// <summary>A list of {"x": .., "y": ..} points (screen pixels).</summary>
        public static List<Native.POINT> Points(Dictionary<string, object> p, string key)
        {
            List<Native.POINT> points = new List<Native.POINT>();
            object v;
            if (!p.TryGetValue(key, out v) || v == null || v is string) return points;
            IEnumerable list = v as IEnumerable;
            if (list == null) return points;
            foreach (object item in list)
            {
                Dictionary<string, object> d = item as Dictionary<string, object>;
                if (d == null) continue;
                Native.POINT pt;
                pt.X = Int(d, "x", 0);
                pt.Y = Int(d, "y", 0);
                points.Add(pt);
            }
            return points;
        }

        public static bool Bool(Dictionary<string, object> p, string key, bool fallback)
        {
            object v;
            if (!p.TryGetValue(key, out v) || v == null) return fallback;
            if (v is bool) return (bool)v;
            string s = Convert.ToString(v, CultureInfo.InvariantCulture).ToLowerInvariant();
            return s == "true" || s == "1" || s == "on";
        }
    }

    // MARK: Core Audio COM interfaces ------------------------------------------------------------------

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumeratorComObject { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object instance);
    }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume
    {
        [PreserveSig] int RegisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int UnregisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int GetChannelCount(out uint count);
        [PreserveSig] int SetMasterVolumeLevel(float levelDB, ref Guid context);
        [PreserveSig] int SetMasterVolumeLevelScalar(float level, ref Guid context);
        [PreserveSig] int GetMasterVolumeLevel(out float levelDB);
        [PreserveSig] int GetMasterVolumeLevelScalar(out float level);
        [PreserveSig] int SetChannelVolumeLevel(uint channel, float levelDB, ref Guid context);
        [PreserveSig] int SetChannelVolumeLevelScalar(uint channel, float level, ref Guid context);
        [PreserveSig] int GetChannelVolumeLevel(uint channel, out float levelDB);
        [PreserveSig] int GetChannelVolumeLevelScalar(uint channel, out float level);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid context);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    // MARK: Win32 ---------------------------------------------------------------------------------------

    static class Native
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct OSVERSIONINFOEX
        {
            public int dwOSVersionInfoSize, dwMajorVersion, dwMinorVersion, dwBuildNumber, dwPlatformId;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szCSDVersion;
            public ushort wServicePackMajor, wServicePackMinor, wSuiteMask;
            public byte wProductType, wReserved;
        }
        [DllImport("ntdll.dll")] static extern int RtlGetVersion(ref OSVERSIONINFOEX info);

        /// <summary>The real Windows version (Environment.OSVersion says 6.2.9200 to programs without a manifest).
        /// 26100 and up is 24H2, where the desktop's layers changed.</summary>
        public static string WindowsVersion()
        {
            OSVERSIONINFOEX v = new OSVERSIONINFOEX();
            v.dwOSVersionInfoSize = Marshal.SizeOf(typeof(OSVERSIONINFOEX));
            if (RtlGetVersion(ref v) != 0) return Environment.OSVersion.Version.ToString();
            return v.dwMajorVersion + "." + v.dwMinorVersion + "." + v.dwBuildNumber;
        }

        public const uint WS_POPUP = 0x80000000, WS_CHILD = 0x40000000, WS_VISIBLE = 0x10000000, WS_CAPTION = 0x00C00000,
            WS_THICKFRAME = 0x00040000, WS_SYSMENU = 0x00080000, WS_MAXIMIZEBOX = 0x00010000, WS_MINIMIZEBOX = 0x00020000;
        public const int WS_EX_TOOLWINDOW = 0x00000080;
        public const uint WS_EX_APPWINDOW = 0x00040000, WS_EX_LAYERED = 0x00080000, WS_EX_NOACTIVATE = 0x08000000;
        public const int GWL_STYLE = -16, GWL_EXSTYLE = -20;
        public const uint SWP_NOSIZE = 0x0001, SWP_NOMOVE = 0x0002, SWP_NOZORDER = 0x0004, SWP_NOACTIVATE = 0x0010,
            SWP_FRAMECHANGED = 0x0020, SWP_SHOWWINDOW = 0x0040;
        public static readonly IntPtr HWND_BOTTOM = new IntPtr(1);
        public const uint GW_HWNDPREV = 3;
        public const uint GA_ROOT = 2;
        public const uint LWA_ALPHA = 0x2;
        public const uint SMTO_NORMAL = 0x0;
        public const int WM_INPUT = 0x00FF;
        public const uint RIDEV_REMOVE = 0x00000001, RIDEV_INPUTSINK = 0x00000100;
        public const uint RID_INPUT = 0x10000003;
        public const uint RIM_TYPEMOUSE = 0;
        public const int SM_CXDOUBLECLK = 36, SM_CYDOUBLECLK = 37;
        public const uint MONITOR_DEFAULTTONEAREST = 2, MONITOR_DEFAULTTOPRIMARY = 1;
        public const uint KEYEVENTF_EXTENDEDKEY = 0x1, KEYEVENTF_KEYUP = 0x2;
        public const uint SPI_SETDESKWALLPAPER = 0x0014, SPIF_UPDATEINIFILE = 0x01, SPIF_SENDCHANGE = 0x02;

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT { public int X; public int Y; }

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }

        [StructLayout(LayoutKind.Sequential)]
        public struct RAWINPUTDEVICE { public ushort usUsagePage; public ushort usUsage; public uint dwFlags; public IntPtr hwndTarget; }

        [StructLayout(LayoutKind.Sequential)]
        public struct RAWINPUTHEADER { public uint dwType; public uint dwSize; public IntPtr hDevice; public IntPtr wParam; }

        [StructLayout(LayoutKind.Explicit)]
        public struct RAWMOUSE
        {
            [FieldOffset(0)] public ushort usFlags;
            [FieldOffset(4)] public uint ulButtons;
            [FieldOffset(4)] public ushort usButtonFlags;
            [FieldOffset(6)] public ushort usButtonData;
            [FieldOffset(8)] public uint ulRawButtons;
            [FieldOffset(12)] public int lLastX;
            [FieldOffset(16)] public int lLastY;
            [FieldOffset(20)] public uint ulExtraInformation;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct RAWINPUT { public RAWINPUTHEADER header; public RAWMOUSE mouse; }

        [StructLayout(LayoutKind.Sequential)]
        public struct SYSTEM_POWER_STATUS
        {
            public byte ACLineStatus; public byte BatteryFlag; public byte BatteryLifePercent; public byte SystemStatusFlag;
            public int BatteryLifeTime; public int BatteryFullLifeTime;
        }

        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
        [DllImport("user32.dll", SetLastError = true)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, IntPtr lParam, uint flags, uint timeout, out UIntPtr result);
        [DllImport("user32.dll", SetLastError = true)] public static extern IntPtr SetParent(IntPtr child, IntPtr parent);
        [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hWnd, uint flags);
        [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hWnd, uint cmd);
        [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
        [DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int index);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int index, IntPtr value);
        [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr hWnd, uint key, byte alpha, uint flags);
        [DllImport("user32.dll")] public static extern int MapWindowPoints(IntPtr from, IntPtr to, [In, Out] POINT[] points, int count);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT pt, uint flags);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr hWnd, uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder name, int max);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int RegisterWindowMessage(string name);
        [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT pt);
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT pt);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
        [DllImport("user32.dll")] public static extern uint GetDoubleClickTime();
        [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
        [DllImport("user32.dll", SetLastError = true)] public static extern bool RegisterRawInputDevices(RAWINPUTDEVICE[] devices, uint count, uint size);
        [DllImport("user32.dll")] public static extern uint GetRawInputData(IntPtr rawInput, uint command, out RAWINPUT data, ref uint size, uint headerSize);
        [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool SystemParametersInfo(uint action, uint param, string value, uint winIni);
        [DllImport("kernel32.dll")] public static extern bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS status);
        [DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int state);
        [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

        public static string ClassOf(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero) return "";
            StringBuilder sb = new StringBuilder(256);
            GetClassName(hWnd, sb, sb.Capacity);
            return sb.ToString();
        }

        public static RECT PrimaryMonitor()
        {
            POINT origin = new POINT();
            IntPtr monitor = MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
            MONITORINFO mi = new MONITORINFO();
            mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
            if (!GetMonitorInfo(monitor, ref mi)) throw new HelperException("no primary screen");
            return mi.rcMonitor;
        }

        /// <summary>Physical pixels everywhere (Kyora converts them with Electron's screen API).</summary>
        public static void EnableDpiAwareness()
        {
            try { if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return; } catch (EntryPointNotFoundException) { }
            try { SetProcessDPIAware(); } catch (EntryPointNotFoundException) { }
        }
    }
}
