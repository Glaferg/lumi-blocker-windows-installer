using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Lumi")]
[assembly: AssemblyProduct("Lumi")]
[assembly: AssemblyCompany("Lumi")]
[assembly: AssemblyFileVersion("1.2.0.0")]
[assembly: AssemblyVersion("1.2.0.0")]

static class LumiSetup
{
    const string PackageMarker = "1.2.0";
    static readonly Color Bg = Color.FromArgb(30, 34, 42);
    static readonly Color Cream = Color.FromArgb(229, 233, 240);
    static readonly Color Sage = Color.FromArgb(163, 190, 140);
    static readonly Color Accent = Color.FromArgb(106, 140, 175);
    static Mutex windowGate;

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindow(string className, string windowName);

    [DllImport("user32.dll")]
    static extern bool SetForegroundWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    static extern bool ShowWindow(IntPtr hwnd, int command);

    [STAThread]
    static int Main(string[] args)
    {
        bool uninstall = false;
        bool removeOllama = false;
        bool silent = false;
        bool draw = false;
        bool hold = false;
        string drawWhich = "consent";
        string drawPath = "";
        string holdPath = "";
        string installRoot = "";
        string exeName = Path.GetFileName(Assembly.GetExecutingAssembly().Location);
        if (exeName.StartsWith("Uninstall", StringComparison.OrdinalIgnoreCase)) uninstall = true;
        for (int i = 0; i < args.Length; i++)
        {
            string a = args[i];
            if (Same(a, "/uninstall") || Same(a, "-uninstall")) uninstall = true;
            else if (Same(a, "/remove-ollama") || Same(a, "-RemoveOllama")) removeOllama = true;
            else if (Same(a, "/silent") || Same(a, "-Silent")) silent = true;
            else if (Same(a, "/draw") && i + 2 < args.Length)
            {
                draw = true;
                drawWhich = args[i + 1];
                drawPath = args[i + 2];
                i += 2;
            }
            else if (Same(a, "/hold") && i + 1 < args.Length)
            {
                hold = true;
                holdPath = args[i + 1];
                i++;
            }
            else if (Same(a, "-InstallRoot") && i + 1 < args.Length)
            {
                installRoot = args[i + 1];
                i++;
            }
        }
        if (draw)
        {
            try
            {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                using (LumiWindow window = new LumiWindow(false, false))
                {
                    window.ShowScreen(drawWhich);
                    window.StartPosition = FormStartPosition.Manual;
                    window.Location = new Point(-2400, -2400);
                    window.Show();
                    Application.DoEvents();
                    window.Refresh();
                    int width = window.ClientSize.Width;
                    int height = window.ClientSize.Height;
                    using (Bitmap bmp = new Bitmap(width, height))
                    {
                        window.DrawToBitmap(bmp, new Rectangle(0, 0, width, height));
                        string dir = Path.GetDirectoryName(drawPath);
                        if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
                        bmp.Save(drawPath, System.Drawing.Imaging.ImageFormat.Png);
                    }
                    window.Close();
                }
                return 0;
            }
            catch (Exception ex)
            {
                try
                {
                    string dir = Path.GetDirectoryName(drawPath);
                    if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
                    File.WriteAllText(drawPath + ".err", ex.ToString());
                }
                catch (Exception) { }
                return 1;
            }
        }
        if (uninstall && MovedUninstallOut(installRoot, args)) return 0;
        if (!silent)
        {
            if (!TakeWindow()) return 2;
        }
        try
        {
            if (silent)
            {
                return RunEngine(uninstall, removeOllama, installRoot, null);
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (LumiWindow window = new LumiWindow(uninstall, removeOllama))
            {
                window.InstallRoot = installRoot;
                if (hold)
                {
                    window.StartPosition = FormStartPosition.Manual;
                    window.Location = new Point(-2400, -2400);
                    window.Show();
                    Application.DoEvents();
                    string dir = Path.GetDirectoryName(holdPath);
                    if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
                    File.WriteAllText(holdPath, "shown");
                    string stop = holdPath + ".stop";
                    while (!File.Exists(stop) && window.Visible)
                    {
                        Application.DoEvents();
                        Thread.Sleep(50);
                    }
                    window.Close();
                    return 0;
                }
                Application.Run(window);
                return window.ExitCode;
            }
        }
        finally
        {
            ReleaseWindow();
        }
    }

    static bool Same(string a, string b)
    {
        return string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
    }

    static bool TakeWindow()
    {
        windowGate = new Mutex(false, @"Local\Lumi.Setup.Window");
        try
        {
            if (windowGate.WaitOne(0)) return true;
        }
        catch (AbandonedMutexException)
        {
            return true;
        }
        try { windowGate.Close(); } catch (Exception) { }
        windowGate = null;
        WakeExisting();
        return false;
    }

    static void ReleaseWindow()
    {
        if (windowGate == null) return;
        try { windowGate.ReleaseMutex(); } catch (Exception) { }
        try { windowGate.Close(); } catch (Exception) { }
        windowGate = null;
    }

    static void WakeExisting()
    {
        IntPtr hwnd = FindWindow(null, "Lumi");
        if (hwnd == IntPtr.Zero) hwnd = FindWindow(null, "Remove Lumi");
        if (hwnd == IntPtr.Zero) return;
        ShowWindow(hwnd, 9);
        SetForegroundWindow(hwnd);
    }

    static bool MovedUninstallOut(string installRoot, string[] args)
    {
        string self = Assembly.GetExecutingAssembly().Location;
        string root = installRoot;
        if (string.IsNullOrEmpty(root))
        {
            root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lumi");
        }
        if (!IsUnder(self, root)) return false;
        string destDir = Path.Combine(Path.GetTempPath(), "Lumi");
        Directory.CreateDirectory(destDir);
        string dest = Path.Combine(destDir, "Uninstall-Lumi.exe");
        if (SamePath(self, dest)) return false;
        File.Copy(self, dest, true);
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = dest;
        psi.UseShellExecute = false;
        psi.Arguments = JoinArgs(args);
        Process.Start(psi);
        return true;
    }

    static bool IsUnder(string path, string root)
    {
        try
        {
            string fullPath = Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar);
            string fullRoot = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar);
            return fullPath.StartsWith(fullRoot + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception)
        {
            return false;
        }
    }

    static bool SamePath(string left, string right)
    {
        try
        {
            return string.Equals(Path.GetFullPath(left), Path.GetFullPath(right), StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception)
        {
            return false;
        }
    }

    static string JoinArgs(string[] args)
    {
        StringBuilder text = new StringBuilder();
        for (int i = 0; i < args.Length; i++)
        {
            if (i > 0) text.Append(' ');
            text.Append(QuoteArg(args[i]));
        }
        return text.ToString();
    }

    static string QuoteArg(string value)
    {
        if (string.IsNullOrEmpty(value)) return "\"\"";
        if (value.IndexOf(' ') < 0 && value.IndexOf('\t') < 0 && value.IndexOf('"') < 0) return value;
        return "\"" + value.Replace("\"", "\\\"") + "\"";
    }

    internal static int RunEngine(bool uninstall, bool removeOllama, string installRoot, Action<string> onLine)
    {
        string home = EnsurePackage();
        string script = Path.Combine(home, "Install-Lumi.ps1");
        if (!File.Exists(script))
        {
            if (onLine != null) onLine("LUMIUI|error|Lumi could not find its setup files.||");
            return 1;
        }
        string self = Assembly.GetExecutingAssembly().Location;
        string folder = Path.GetDirectoryName(self);
        string installExe = Path.Combine(folder, "Install-Lumi.exe");
        string uninstallExe = Path.Combine(folder, "Uninstall-Lumi.exe");
        if (!File.Exists(installExe)) installExe = self;
        if (!File.Exists(uninstallExe)) uninstallExe = self;
        Environment.SetEnvironmentVariable("LUMI_UI", "1");
        Environment.SetEnvironmentVariable("LUMI_HOSTED", "1");
        Environment.SetEnvironmentVariable("LUMI_HOME", home);
        Environment.SetEnvironmentVariable("LUMI_SETUP_EXE", self);
        Environment.SetEnvironmentVariable("LUMI_INSTALL_EXE", installExe);
        Environment.SetEnvironmentVariable("LUMI_UNINSTALL_EXE", uninstallExe);
        if (!uninstall)
        {
            Environment.SetEnvironmentVariable("LUMI_SILENT", "1");
            Environment.SetEnvironmentVariable("LUMI_ACCEPT", "1");
        }
        TextWriter oldOut = Console.Out;
        TextWriter oldErr = Console.Error;
        Console.SetOut(new LineWriter(onLine, false));
        Console.SetError(new LineWriter(onLine, true));
        try
        {
            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                int code = 1;
                Exception caught = null;
                Thread engine = new Thread(delegate()
                {
                    try { code = InvokeScript(script, uninstall, removeOllama, installRoot); }
                    catch (Exception ex) { caught = ex; }
                });
                engine.IsBackground = true;
                engine.Start();
                engine.Join();
                if (caught != null) throw caught;
                return code;
            }
            return InvokeScript(script, uninstall, removeOllama, installRoot);
        }
        catch (PolicyBlockedException blocked)
        {
            if (onLine != null) onLine("LUMIUI|error|" + PolicyBlockedTitle + "|" + PolicyBlockedDetail + "|");
            else
            {
                try { oldErr.WriteLine(PolicyBlockedTitle + " " + PolicyBlockedDetail); } catch (Exception) { }
            }
            WriteEngineLog(installRoot, "Blocked by a computer-wide script rule. " + DescribePolicyRules() + Environment.NewLine + blocked.InnerException);
            return 1;
        }
        catch (Exception ex)
        {
            if (onLine != null) onLine("LUMIUI|error|Lumi could not finish. Run setup again.|" + ex.Message + "|");
            try
            {
                string dir = string.IsNullOrEmpty(installRoot)
                    ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lumi", "logs")
                    : Path.Combine(installRoot, "logs");
                Directory.CreateDirectory(dir);
                File.AppendAllText(Path.Combine(dir, "install.log"), ex.ToString() + Environment.NewLine);
            }
            catch (Exception) { }
            return 1;
        }
        finally
        {
            Console.SetOut(oldOut);
            Console.SetError(oldErr);
        }
    }

    internal const string PolicyBlockedTitle = "Scripts are turned off on this computer.";
    internal const string PolicyBlockedDetail = "An administrator has blocked PowerShell scripts, so Lumi cannot set up here. Ask them to allow it, then run setup again.";

    static void WriteEngineLog(string installRoot, string text)
    {
        try
        {
            string dir = string.IsNullOrEmpty(installRoot)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lumi", "logs")
                : Path.Combine(installRoot, "logs");
            Directory.CreateDirectory(dir);
            File.AppendAllText(Path.Combine(dir, "install.log"), text + Environment.NewLine);
        }
        catch (Exception) { }
    }

    static int InvokeScript(string script, bool uninstall, bool removeOllama, string installRoot)
    {
        string dll = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\System.Management.Automation.dll");
        Assembly sma;
        try
        {
            sma = Assembly.Load("System.Management.Automation, Version=3.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35");
        }
        catch (Exception)
        {
            if (!File.Exists(dll)) throw new InvalidOperationException("Windows PowerShell is not available.");
            sma = Assembly.LoadFrom(dll);
        }
        Type psType = sma.GetType("System.Management.Automation.PowerShell");
        object ps = CreateEngineHost(sma, psType);
        try
        {
            FindMethod(psType, "AddCommand", typeof(string)).Invoke(ps, new object[] { script });
            MethodInfo addValue = null;
            foreach (MethodInfo method in psType.GetMethods())
            {
                if (method.Name != "AddParameter") continue;
                ParameterInfo[] parameters = method.GetParameters();
                if (parameters.Length == 2 && parameters[0].ParameterType == typeof(string) && parameters[1].ParameterType == typeof(object))
                {
                    addValue = method;
                    break;
                }
            }
            if (uninstall) addValue.Invoke(ps, new object[] { "Uninstall", true });
            if (removeOllama) addValue.Invoke(ps, new object[] { "RemoveOllama", true });
            if (!uninstall)
            {
                addValue.Invoke(ps, new object[] { "Silent", true });
                addValue.Invoke(ps, new object[] { "AcceptConsent", true });
            }
            if (!string.IsNullOrEmpty(installRoot)) addValue.Invoke(ps, new object[] { "InstallRoot", installRoot });
            object results = FindMethod(psType, "Invoke").Invoke(ps, null);
            int code = 1;
            IEnumerable list = results as IEnumerable;
            if (list != null)
            {
                object last = null;
                foreach (object item in list) last = item;
                if (last != null)
                {
                    object value = last;
                    PropertyInfo baseObject = last.GetType().GetProperty("BaseObject");
                    if (baseObject != null) value = baseObject.GetValue(last, null);
                    int.TryParse(Convert.ToString(value), out code);
                }
            }
            return code;
        }
        catch (TargetInvocationException ex)
        {
            Exception inner = ex.InnerException != null ? ex.InnerException : ex;
            if (LooksLikePolicyBlock(inner)) throw new PolicyBlockedException(inner);
            throw inner;
        }
        catch (Exception ex)
        {
            if (LooksLikePolicyBlock(ex)) throw new PolicyBlockedException(ex);
            throw;
        }
        finally
        {
            IDisposable disposable = ps as IDisposable;
            if (disposable != null) disposable.Dispose();
        }
    }

    // The engine runs inside this program. Its runspace is told, for this run only, to
    // ignore the computer's script setting (the same effect as starting PowerShell with its policy switch set to Bypass).
    // Nothing on the computer is changed. A rule set by an administrator (Group Policy)
    // still wins over this, and that case gets its own plain message.
    static object CreateEngineHost(Assembly sma, Type psType)
    {
        Type issType = sma.GetType("System.Management.Automation.Runspaces.InitialSessionState");
        MethodInfo createDefault = issType != null ? issType.GetMethod("CreateDefault", Type.EmptyTypes) : null;
        PropertyInfo policy = issType != null ? issType.GetProperty("ExecutionPolicy") : null;
        MethodInfo withState = issType != null ? psType.GetMethod("Create", new Type[] { issType }) : null;
        if (createDefault == null || policy == null || withState == null || !policy.PropertyType.IsEnum)
        {
            return FindMethod(psType, "Create").Invoke(null, null);
        }
        object state = createDefault.Invoke(null, null);
        policy.SetValue(state, Enum.Parse(policy.PropertyType, "Bypass"), null);
        return withState.Invoke(null, new object[] { state });
    }

    internal static bool LooksLikePolicyBlock(Exception ex)
    {
        for (Exception e = ex; e != null; e = e.InnerException)
        {
            string name = e.GetType().Name;
            string text = e.Message ?? "";
            if (name == "PSSecurityException") return true;
            if (text.IndexOf("running scripts is disabled", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            if (text.IndexOf("is not digitally signed", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            if (text.IndexOf("about_Execution_Policies", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        }
        return false;
    }

    // For the log only: which rules the administrator set, never anything about the person.
    internal static string DescribePolicyRules()
    {
        StringBuilder text = new StringBuilder();
        string[] hives = new string[] { "HKEY_LOCAL_MACHINE", "HKEY_CURRENT_USER" };
        foreach (string hive in hives)
        {
            string key = hive + @"\SOFTWARE\Policies\Microsoft\Windows\PowerShell";
            object enable = null;
            object level = null;
            try { enable = Microsoft.Win32.Registry.GetValue(key, "EnableScripts", null); } catch (Exception) { }
            try { level = Microsoft.Win32.Registry.GetValue(key, "ExecutionPolicy", null); } catch (Exception) { }
            text.Append(hive).Append(" EnableScripts=").Append(enable == null ? "(not set)" : enable.ToString());
            text.Append(" ExecutionPolicy=").Append(level == null ? "(not set)" : level.ToString()).Append("; ");
        }
        return text.ToString();
    }

    static MethodInfo FindMethod(Type type, string name, params Type[] types)
    {
        if (types == null) types = new Type[0];
        foreach (MethodInfo method in type.GetMethods())
        {
            if (method.Name != name || method.IsGenericMethodDefinition) continue;
            ParameterInfo[] parameters = method.GetParameters();
            if (parameters.Length != types.Length) continue;
            bool match = true;
            for (int i = 0; i < types.Length; i++)
            {
                if (parameters[i].ParameterType != types[i])
                {
                    match = false;
                    break;
                }
            }
            if (match) return method;
        }
        throw new MissingMethodException(type.FullName, name);
    }

    static string EnsurePackage()
    {
        string beside = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Install-Lumi.ps1");
        if (File.Exists(beside)) return AppDomain.CurrentDomain.BaseDirectory;
        string dest = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lumi", "package");
        string marker = Path.Combine(dest, "package.ok");
        string script = Path.Combine(dest, "Install-Lumi.ps1");
        if (File.Exists(marker) && File.Exists(script) && File.ReadAllText(marker).Trim() == PackageMarker) return dest;
        if (Directory.Exists(dest))
        {
            try { Directory.Delete(dest, true); } catch (Exception) { }
        }
        Directory.CreateDirectory(dest);
        Stream packed = Assembly.GetExecutingAssembly().GetManifestResourceStream("Lumi.Payload");
        if (packed == null) throw new InvalidOperationException("Lumi Setup is missing its files.");
        string zipPath = Path.Combine(Path.GetTempPath(), "lumi-setup-payload.zip");
        using (packed)
        using (FileStream file = File.Create(zipPath))
        {
            byte[] buf = new byte[8192];
            int n;
            while ((n = packed.Read(buf, 0, buf.Length)) > 0) file.Write(buf, 0, n);
        }
        ZipFile.ExtractToDirectory(zipPath, dest);
        try { File.Delete(zipPath); } catch (Exception) { }
        File.WriteAllText(marker, PackageMarker);
        return dest;
    }
}

sealed class PolicyBlockedException : Exception
{
    public PolicyBlockedException(Exception inner) : base(inner.Message, inner) { }
}

sealed class LumiWindow : Form
{
    readonly bool uninstall;
    readonly bool removeOllama;
    readonly PictureBox face;
    readonly Label kicker;
    readonly Label title;
    readonly Label detail;
    readonly ProgressBar bar;
    readonly PillButton primary;
    readonly PillButton secondary;
    readonly Queue<string> pending = new Queue<string>();
    readonly System.Windows.Forms.Timer pump;
    Bitmap resting;
    Bitmap happy;
    Bitmap active;
    Bitmap dashed;
    string screen;
    Thread worker;
    int exitCode;
    bool started;
    bool finished;
    bool sawError;
    string blockedTitle;
    string blockedDetail;

    public string InstallRoot = "";
    public int ExitCode { get { return exitCode; } }
    protected override bool ShowFocusCues { get { return false; } }

    public LumiWindow(bool uninstall, bool removeOllama)
    {
        this.uninstall = uninstall;
        this.removeOllama = removeOllama;
        this.DoubleBuffered = true;
        this.FormBorderStyle = FormBorderStyle.FixedSingle;
        this.MaximizeBox = false;
        this.MinimizeBox = true;
        this.StartPosition = FormStartPosition.CenterScreen;
        this.Text = uninstall ? "Remove Lumi" : "Lumi";
        this.BackColor = Color.FromArgb(30, 34, 42);
        this.ForeColor = Color.FromArgb(229, 233, 240);
        this.Font = new Font("Segoe UI", 11f);
        this.ClientSize = new Size(520, 660);
        this.ShowIcon = true;
        try
        {
            Stream iconSource = Assembly.GetExecutingAssembly().GetManifestResourceStream("Lumi.Icon");
            if (iconSource != null)
            {
                MemoryStream kept = new MemoryStream();
                iconSource.CopyTo(kept);
                iconSource.Dispose();
                kept.Position = 0;
                this.Icon = new Icon(kept);
            }
        }
        catch (Exception) { }
        resting = LoadBitmap("Lumi.Resting");
        happy = LoadBitmap("Lumi.Happy");
        active = LoadBitmap("Lumi.Active");
        dashed = DrawDashedFace();

        face = new PictureBox();
        face.Size = new Size(128, 128);
        face.Location = new Point(196, 36);
        face.SizeMode = PictureBoxSizeMode.Zoom;
        face.BackColor = this.BackColor;
        face.Image = active != null ? active : resting;

        kicker = MakeLabel(13f, Color.FromArgb(106, 140, 175), 176, 28);
        kicker.Visible = false;
        title = MakeLabel(20f, Color.FromArgb(229, 233, 240), 208, 90);
        title.Font = new Font("Segoe UI", 20f, FontStyle.Bold);
        detail = MakeLabel(13f, Color.FromArgb(153, 157, 165), 308, 200);

        bar = new ProgressBar();
        bar.Location = new Point(160, 530);
        bar.Size = new Size(200, 6);
        bar.Style = ProgressBarStyle.Continuous;
        bar.Minimum = 0;
        bar.Maximum = 100;
        bar.Visible = false;
        bar.HandleCreated += delegate
        {
            try { LumiSetupHandle.Theme(bar.Handle); } catch (Exception) { }
            try
            {
                bar.ForeColor = Color.FromArgb(163, 190, 140);
                bar.BackColor = Color.FromArgb(42, 48, 58);
            }
            catch (Exception) { }
        };

        primary = MakeButton("Yes, install", true);
        secondary = MakeButton("Not now", false);
        primary.Click += delegate { OnPrimary(); };
        secondary.Click += delegate { Cancel(); };
        this.Controls.Add(face);
        this.Controls.Add(kicker);
        this.Controls.Add(title);
        this.Controls.Add(detail);
        this.Controls.Add(bar);
        this.Controls.Add(primary);
        this.Controls.Add(secondary);
        this.AcceptButton = primary;
        this.CancelButton = secondary;
        pump = new System.Windows.Forms.Timer();
        pump.Interval = 80;
        pump.Tick += delegate { Drain(); };
        ShowScreen(uninstall ? "remove" : "consent");
    }

    static Label MakeLabel(float size, Color color, int y, int height)
    {
        Label label = new Label();
        label.Font = new Font("Segoe UI", size);
        label.ForeColor = color;
        label.BackColor = Color.FromArgb(30, 34, 42);
        label.TextAlign = ContentAlignment.MiddleCenter;
        label.Location = new Point(36, y);
        label.Size = new Size(448, height);
        return label;
    }

    static PillButton MakeButton(string text, bool filled)
    {
        PillButton button = new PillButton();
        button.Text = text;
        button.Filled = filled;
        button.Font = new Font("Segoe UI", 13f);
        button.Size = new Size(168, 40);
        return button;
    }

    static Bitmap DrawDashedFace()
    {
        Bitmap bmp = new Bitmap(128, 128);
        using (Graphics g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);
            Color ink = Color.FromArgb(97, 110, 136);
            using (Pen ring = new Pen(ink, 8f))
            {
                ring.DashStyle = System.Drawing.Drawing2D.DashStyle.Dash;
                ring.StartCap = System.Drawing.Drawing2D.LineCap.Round;
                ring.EndCap = System.Drawing.Drawing2D.LineCap.Round;
                g.DrawEllipse(ring, 10, 10, 108, 108);
            }
            using (Pen eye = new Pen(ink, 16f))
            {
                eye.StartCap = System.Drawing.Drawing2D.LineCap.Round;
                eye.EndCap = System.Drawing.Drawing2D.LineCap.Round;
                g.DrawLine(eye, 44, 36, 56, 56);
                g.DrawLine(eye, 78, 28, 89, 46);
            }
        }
        return bmp;
    }

    void PlaceButtons(bool two)
    {
        int y = 588;
        if (!two)
        {
            primary.Size = new Size(280, 40);
            primary.Location = new Point(ClientSize.Width - 36 - primary.Width, y);
            secondary.Visible = false;
            return;
        }
        primary.Size = new Size(168, 40);
        secondary.Size = new Size(148, 40);
        int primaryX = ClientSize.Width - 36 - primary.Width;
        primary.Location = new Point(primaryX, y);
        secondary.Location = new Point(primaryX - 12 - secondary.Width, y);
        secondary.Visible = true;
    }

    static void WriteBrowserStatus(string screenName, int step, int total, string titleText, string detailText)
    {
        try
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lumi");
            Directory.CreateDirectory(dir);
            string json = "{\"screen\":\"" + Json(screenName) + "\",\"step\":" + step + ",\"total\":" + total
                + ",\"title\":\"" + Json(titleText) + "\",\"detail\":\"" + Json(detailText)
                + "\",\"updated\":\"" + DateTime.UtcNow.ToString("o") + "\"}";
            File.WriteAllText(Path.Combine(dir, "install-status.json"), json);
        }
        catch (Exception) { }
    }

    static string Json(string value)
    {
        if (value == null) return "";
        return value.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", "").Replace("\n", "\\n");
    }

    public void ShowScreen(string which)
    {
        screen = which;
        kicker.Visible = false;
        kicker.Text = "";
        bar.Visible = false;
        primary.Visible = true;
        title.Font = new Font("Segoe UI", 20f, FontStyle.Bold);
        title.ForeColor = Color.FromArgb(229, 233, 240);
        detail.ForeColor = Color.FromArgb(153, 157, 165);
        if (which == "remove")
        {
            face.Image = active != null ? active : resting;
            title.Text = removeOllama ? "Remove Lumi and Ollama?" : "Remove Lumi from this computer?";
            detail.Text = removeOllama
                ? "Lumi's files go away. Ollama goes away too, if Lumi installed it."
                : "Lumi's files and its Firefox registration go away. Ollama stays.";
            primary.Text = "Remove";
            secondary.Text = "Not now";
            PlaceButtons(true);
            return;
        }
        if (which == "complete")
        {
            WriteBrowserStatus("complete", 5, 5, "Installation Complete!", "");
            face.Image = happy != null ? happy : active;
            title.Text = "Installation Complete!";
            detail.Text = "";
            primary.Text = "Press Enter to continue";
            PlaceButtons(false);
            return;
        }
        if (which == "ready")
        {
            WriteBrowserStatus("ready", 5, 5, "Ready.", "Press Ctrl+Alt+S to bring back the last tab.");
            face.Image = active != null ? active : happy;
            title.Text = "Ready.";
            detail.Text = "Press Ctrl+Alt+S to bring back the last tab.";
            primary.Text = "Close";
            PlaceButtons(false);
            return;
        }
        if (which == "removed")
        {
            face.Image = happy != null ? happy : active;
            title.Text = "Lumi has been removed.";
            detail.Text = removeOllama ? "Ollama was removed too, if Lumi had installed it." : "Ollama is still on this computer.";
            primary.Text = "Close";
            PlaceButtons(false);
            return;
        }
        if (which == "error")
        {
            face.Image = resting != null ? resting : active;
            title.Text = "We can try that once more. Run setup again.";
            detail.ForeColor = Color.FromArgb(163, 190, 140);
            detail.Text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lumi", "logs", "install.log");
            primary.Text = "Close";
            PlaceButtons(false);
            return;
        }
        if (which == "working" || which == "progress")
        {
            WriteBrowserStatus("working", which == "progress" ? 2 : 1, 5, which == "progress" ? "Downloading Ollama" : "Getting ready", "");
            face.Image = dashed != null ? dashed : active;
            kicker.Visible = true;
            kicker.Text = which == "progress" ? "Step 2 of 5" : "Step 1 of 5";
            if (which == "progress")
            {
                title.Text = "Downloading Ollama";
                detail.Text = "Downloading Ollama... 40%";
                bar.Visible = true;
                bar.Value = 40;
            }
            primary.Visible = false;
            secondary.Visible = false;
            return;
        }
        ShowTalk();
    }

    void ShowTalk()
    {
        screen = "ask";
        WriteBrowserStatus("ask", 0, 5, "May I set this up?", "Ollama, an app for running AI models, and Gemma, a small language model");
        face.Image = active != null ? active : resting;
        bar.Visible = false;
        primary.Visible = true;
        detail.ForeColor = Color.FromArgb(153, 157, 165);
        title.Text = "May I set this up?";
        detail.Text = "This will install Ollama, an app for running AI models, and Gemma, a small language model.\nThey stay on this computer. Nothing else here changes.\nYou can say not now, and you can remove them later.";
        primary.Text = "Yes, install";
        secondary.Text = "Not now";
        PlaceButtons(true);
    }

    void OnPrimary()
    {
        if (screen == "complete")
        {
            ShowScreen("ready");
            return;
        }
        if (finished || screen == "ready" || screen == "removed" || screen == "error")
        {
            if (exitCode == 0 && screen == "error") exitCode = 1;
            Close();
            return;
        }
        Begin();
    }

    static string ReadConsent()
    {
        try
        {
            Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("Lumi.Consent");
            if (stream == null) return "Lumi stays on this computer. Continue when you are ready.";
            using (stream)
            using (StreamReader reader = new StreamReader(stream, Encoding.UTF8))
            {
                return reader.ReadToEnd().Trim();
            }
        }
        catch (Exception)
        {
            return "Lumi stays on this computer. Continue when you are ready.";
        }
    }

    static Bitmap LoadBitmap(string name)
    {
        Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        if (stream == null) return null;
        using (stream)
        using (Bitmap temp = new Bitmap(stream))
        {
            return new Bitmap(temp);
        }
    }

    void Begin()
    {
        if (finished)
        {
            exitCode = 0;
            Close();
            return;
        }
        if (started) return;
        started = true;
        ShowScreen("working");
        if (uninstall)
        {
            kicker.Visible = false;
            kicker.Text = "";
            title.Text = "Removing Lumi";
            detail.Text = "This only changes this Windows user.";
        }
        else
        {
            kicker.Text = "Step 1 of 5";
            title.Text = "Saving Lumi on this computer";
            detail.Text = "";
        }
        pump.Start();
        bool doUninstall = uninstall;
        bool doOllama = removeOllama;
        string root = InstallRoot;
        worker = new Thread(delegate()
        {
            int code = 1;
            try
            {
                code = LumiSetup.RunEngine(doUninstall, doOllama, root, delegate(string line)
                {
                    lock (pending) { pending.Enqueue(line); }
                });
            }
            catch (Exception ex)
            {
                lock (pending) { pending.Enqueue("LUMIUI|error|Lumi could not finish. Run setup again.|" + ex.Message + "|"); }
                code = 1;
            }
            lock (pending) { pending.Enqueue("LUMIUI|exit|" + code.ToString() + "||"); }
        });
        worker.IsBackground = true;
        worker.Start();
    }

    void Cancel()
    {
        if (!started)
        {
            exitCode = uninstall ? 0 : 3;
            Close();
        }
    }

    void Drain()
    {
        while (true)
        {
            string line = null;
            lock (pending)
            {
                if (pending.Count == 0) break;
                line = pending.Dequeue();
            }
            Apply(line);
        }
    }

    void Apply(string line)
    {
        if (line == null) return;
        if (line.StartsWith("LUMIUI|"))
        {
            string[] parts = line.Split('|');
            string kind = parts.Length > 1 ? parts[1] : "";
            string one = parts.Length > 2 ? parts[2] : "";
            string two = parts.Length > 3 ? parts[3] : "";
            string three = parts.Length > 4 ? parts[4] : "";
            if (kind == "step" || kind == "detail")
            {
                if (dashed != null) face.Image = dashed;
                if (one.Length > 0)
                {
                    kicker.Visible = true;
                    kicker.Text = one;
                }
                if (two.Length > 0) title.Text = two;
                if (three.Length > 0) detail.Text = three;
                int percent = FindPercent(three);
                if (percent >= 0)
                {
                    bar.Visible = true;
                    bar.Style = ProgressBarStyle.Continuous;
                    if (percent > 100) percent = 100;
                    bar.Value = percent;
                }
            }
            else if (kind == "error")
            {
                sawError = true;
                bar.Visible = false;
                ShowScreen("error");
                title.Text = one.Length > 0 ? one : "We can try that once more. Run setup again.";
                detail.Text = two;
                if (one == LumiSetup.PolicyBlockedTitle)
                {
                    blockedTitle = one;
                    blockedDetail = two;
                }
                exitCode = 1;
            }
            else if (kind == "exit")
            {
                int code = 1;
                int.TryParse(one, out code);
                exitCode = code;
                finished = true;
                pump.Stop();
                bar.Visible = false;
                if (code == 0 && uninstall) ShowScreen("removed");
                else if (code == 0) ShowScreen("complete");
                else if (!title.Text.StartsWith("We can") && !title.Text.StartsWith("Lumi set") && !title.Text.StartsWith("Balanced") && !title.Text.StartsWith("Ollama can") && !title.Text.StartsWith("The download"))
                {
                    ShowScreen("error");
                    title.Text = "We can try that once more. Run setup again.";
                }
                else ShowScreen("error");
                if (blockedTitle != null && code != 0)
                {
                    title.Text = blockedTitle;
                    detail.Text = blockedDetail;
                }
            }
            return;
        }
        if (line.Length > 0 && !finished && !sawError) detail.Text = line;
    }

    static int FindPercent(string text)
    {
        if (string.IsNullOrEmpty(text)) return -1;
        int mark = text.LastIndexOf('%');
        if (mark <= 0) return -1;
        int start = mark - 1;
        while (start >= 0 && char.IsDigit(text[start])) start--;
        start++;
        if (start >= mark) return -1;
        int value;
        if (!int.TryParse(text.Substring(start, mark - start), out value)) return -1;
        return value;
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        pump.Stop();
        if (resting != null) resting.Dispose();
        if (happy != null) happy.Dispose();
        if (active != null) active.Dispose();
        if (dashed != null) dashed.Dispose();
        base.OnFormClosed(e);
    }
}

static class LumiSetupHandle
{
    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
    static extern int SetWindowTheme(IntPtr hwnd, string app, string id);
    public static void Theme(IntPtr hwnd)
    {
        SetWindowTheme(hwnd, "", "");
    }
}

sealed class PillButton : Button
{
    public bool Filled;

    public PillButton()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        UseVisualStyleBackColor = false;
        BackColor = Color.FromArgb(30, 34, 42);
        ForeColor = Color.FromArgb(229, 233, 240);
        TabStop = true;
        Cursor = Cursors.Hand;
    }

    protected override bool ShowFocusCues { get { return false; } }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.Clear(Parent != null ? Parent.BackColor : Color.FromArgb(30, 34, 42));
        Rectangle bounds = new Rectangle(1, 1, Math.Max(1, Width - 3), Math.Max(1, Height - 3));
        int diameter = bounds.Height;
        using (GraphicsPath path = PillPath(bounds, diameter))
        {
            Color accent = Color.FromArgb(106, 140, 175);
            Color cream = Color.FromArgb(229, 233, 240);
            if (Filled)
            {
                using (SolidBrush brush = new SolidBrush(accent)) g.FillPath(brush, path);
            }
            else
            {
                using (Pen pen = new Pen(accent, 2f)) g.DrawPath(pen, path);
            }
            TextRenderer.DrawText(g, Text, Font, bounds, cream, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
        }
    }

    static GraphicsPath PillPath(Rectangle bounds, int diameter)
    {
        int d = Math.Min(diameter, bounds.Height);
        GraphicsPath path = new GraphicsPath();
        path.AddArc(bounds.X, bounds.Y, d, bounds.Height, 90, 180);
        path.AddArc(bounds.Right - d, bounds.Y, d, bounds.Height, 270, 180);
        path.CloseFigure();
        return path;
    }
}

sealed class LineWriter : TextWriter
{
    readonly Action<string> onLine;
    readonly bool error;

    public LineWriter(Action<string> onLine, bool error)
    {
        this.onLine = onLine;
        this.error = error;
    }

    public override Encoding Encoding { get { return new UTF8Encoding(false); } }

    public override void WriteLine(string value)
    {
        if (onLine == null || value == null) return;
        if (error) onLine("LUMIUI|log||" + value.Replace("|", "/") + "|");
        else onLine(value);
    }
}
