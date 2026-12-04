using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Lumi Setup")]
[assembly: AssemblyProduct("Lumi")]
[assembly: AssemblyCompany("Lumi")]
[assembly: AssemblyFileVersion("1.1.0.0")]
[assembly: AssemblyVersion("1.1.0.0")]

static class LumiSetup
{
    static readonly Color Bg = Color.FromArgb(30, 34, 42);
    static readonly Color Cream = Color.FromArgb(229, 233, 240);
    static readonly Color Sage = Color.FromArgb(163, 190, 140);
    static readonly Color Accent = Color.FromArgb(106, 140, 175);
    static readonly Color Muted = Color.FromArgb(213, 219, 228);

    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
    static extern int SetWindowTheme(IntPtr hwnd, string app, string id);

    [STAThread]
    static int Main(string[] args)
    {
        bool uninstall = false;
        bool removeOllama = false;
        bool silent = false;
        bool draw = false;
        string drawWhich = "consent";
        string drawPath = "";
        string installRoot = "";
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
                using (LumiWindow window = new LumiWindow(drawWhich == "remove", false))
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
        if (silent)
        {
            int code = RunEngine(uninstall, removeOllama, installRoot, null);
            return code;
        }
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        using (LumiWindow window = new LumiWindow(uninstall, removeOllama))
        {
            window.InstallRoot = installRoot;
            Application.Run(window);
            return window.ExitCode;
        }
    }

    static bool Same(string a, string b)
    {
        return string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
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
        StringBuilder arg = new StringBuilder();
        arg.Append("-NoProfile -ExecutionPolicy Bypass -STA -File ");
        arg.Append('"');
        arg.Append(script);
        arg.Append('"');
        if (uninstall) arg.Append(" -Uninstall");
        if (removeOllama) arg.Append(" -RemoveOllama");
        if (!uninstall) arg.Append(" -Silent -AcceptConsent");
        if (!string.IsNullOrEmpty(installRoot))
        {
            arg.Append(" -InstallRoot ");
            arg.Append('"');
            arg.Append(installRoot);
            arg.Append('"');
        }
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell\\v1.0\\powershell.exe");
        if (!File.Exists(psi.FileName)) psi.FileName = "powershell.exe";
        psi.Arguments = arg.ToString();
        psi.WorkingDirectory = home;
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.StandardOutputEncoding = new UTF8Encoding(false);
        psi.StandardErrorEncoding = new UTF8Encoding(false);
        psi.EnvironmentVariables["LUMI_UI"] = "1";
        psi.EnvironmentVariables["LUMI_SETUP_EXE"] = Assembly.GetExecutingAssembly().Location;
        if (!uninstall)
        {
            psi.EnvironmentVariables["LUMI_SILENT"] = "1";
            psi.EnvironmentVariables["LUMI_ACCEPT"] = "1";
        }
        Process proc = Process.Start(psi);
        Thread err = new Thread(delegate()
        {
            try
            {
                string line;
                while ((line = proc.StandardError.ReadLine()) != null)
                {
                    if (onLine != null) onLine("LUMIUI|log||" + line + "|");
                }
            }
            catch (Exception) { }
        });
        err.IsBackground = true;
        err.Start();
        string outLine;
        while ((outLine = proc.StandardOutput.ReadLine()) != null)
        {
            if (onLine != null) onLine(outLine);
            else Console.Out.WriteLine(outLine);
        }
        proc.WaitForExit();
        try { err.Join(2000); } catch (Exception) { }
        return proc.ExitCode;
    }

    static string EnsurePackage()
    {
        string beside = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Install-Lumi.ps1");
        if (File.Exists(beside)) return AppDomain.CurrentDomain.BaseDirectory;
        string dest = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lumi", "package");
        string marker = Path.Combine(dest, "package.ok");
        string script = Path.Combine(dest, "Install-Lumi.ps1");
        if (File.Exists(marker) && File.Exists(script) && File.ReadAllText(marker).Trim() == "1.1.0") return dest;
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
        File.WriteAllText(marker, "1.1.0");
        return dest;
    }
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
    readonly Button primary;
    readonly Button secondary;
    readonly Queue<string> pending = new Queue<string>();
    readonly System.Windows.Forms.Timer pump;
    Bitmap resting;
    Bitmap happy;
    Bitmap active;
    Thread worker;
    int exitCode;
    bool started;
    bool finished;
    bool sawError;

    public string InstallRoot = "";
    public int ExitCode { get { return exitCode; } }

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
        this.ClientSize = new Size(520, 560);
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

        face = new PictureBox();
        face.Size = new Size(160, 160);
        face.Location = new Point(180, 28);
        face.SizeMode = PictureBoxSizeMode.Zoom;
        face.BackColor = this.BackColor;
        face.Image = active != null ? active : resting;

        kicker = MakeLabel(12f, Color.FromArgb(163, 190, 140), 200, 28);
        title = MakeLabel(18f, Color.FromArgb(229, 233, 240), 236, 72);
        detail = MakeLabel(11f, Color.FromArgb(163, 190, 140), 318, 88);

        bar = new ProgressBar();
        bar.Location = new Point(60, 420);
        bar.Size = new Size(400, 18);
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

        primary = MakeButton("Continue", true);
        secondary = MakeButton("Not now", false);
        primary.Click += delegate { Begin(); };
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

    static Button MakeButton(string text, bool filled)
    {
        Button button = new Button();
        button.Text = text;
        button.Font = new Font("Segoe UI", 12f);
        button.FlatStyle = FlatStyle.Flat;
        button.FlatAppearance.BorderSize = filled ? 0 : 1;
        button.FlatAppearance.BorderColor = Color.FromArgb(163, 190, 140);
        button.BackColor = filled ? Color.FromArgb(106, 140, 175) : Color.FromArgb(30, 34, 42);
        button.ForeColor = filled ? Color.FromArgb(229, 233, 240) : Color.FromArgb(163, 190, 140);
        button.Size = new Size(180, 40);
        button.TabStop = true;
        return button;
    }

    public void ShowScreen(string which)
    {
        bar.Visible = false;
        primary.Visible = true;
        secondary.Visible = true;
        kicker.Text = "";
        if (which == "remove")
        {
            face.Image = resting != null ? resting : active;
            title.Text = removeOllama ? "Remove Lumi and Ollama?" : "Remove Lumi from this computer?";
            detail.Text = removeOllama
                ? "Lumi's files go away. Ollama goes away too, if Lumi installed it."
                : "Lumi's files and its Firefox registration go away. Ollama stays.";
            primary.Text = "Remove";
            secondary.Text = "Not now";
            primary.Location = new Point(60, 480);
            secondary.Location = new Point(280, 480);
            return;
        }
        if (which == "ready")
        {
            face.Image = happy != null ? happy : active;
            kicker.Text = "";
            title.Text = "Close this tab and let's get started!";
            detail.Text = "Press Ctrl+Alt+S to bring back the last tab.";
            primary.Text = "Close";
            secondary.Visible = false;
            primary.Location = new Point(170, 480);
            return;
        }
        if (which == "removed")
        {
            face.Image = happy != null ? happy : resting;
            title.Text = "Lumi has been removed.";
            detail.Text = removeOllama ? "Ollama was removed too, if Lumi had installed it." : "Ollama is still on this computer.";
            primary.Text = "Close";
            secondary.Visible = false;
            primary.Location = new Point(170, 480);
            return;
        }
        if (which == "error")
        {
            face.Image = resting != null ? resting : active;
            primary.Text = "Close";
            secondary.Visible = false;
            primary.Location = new Point(170, 480);
            return;
        }
        face.Image = active != null ? active : resting;
        title.Font = new Font("Segoe UI", 11f);
        title.Location = new Point(36, 200);
        title.Size = new Size(448, 250);
        title.Text = ReadConsent();
        detail.Text = "";
        primary.Text = "Continue";
        secondary.Text = "Not now";
        primary.Location = new Point(60, 480);
        secondary.Location = new Point(280, 480);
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
        title.Font = new Font("Segoe UI", 18f);
        title.Location = new Point(36, 236);
        title.Size = new Size(448, 72);
        primary.Visible = false;
        secondary.Visible = false;
        bar.Visible = true;
        bar.Style = ProgressBarStyle.Marquee;
        if (uninstall)
        {
            face.Image = resting != null ? resting : active;
            title.Text = "Removing Lumi";
            detail.Text = "This only changes this Windows user.";
        }
        else
        {
            face.Image = active != null ? active : resting;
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
                if (one.Length > 0) kicker.Text = one;
                if (two.Length > 0) title.Text = two;
                detail.Text = three;
                int percent = FindPercent(three);
                if (percent >= 0)
                {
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
                else if (code == 0) ShowScreen("ready");
                else if (!title.Text.StartsWith("We can") && !title.Text.StartsWith("Lumi set") && !title.Text.StartsWith("Balanced") && !title.Text.StartsWith("Ollama can") && !title.Text.StartsWith("The download"))
                {
                    ShowScreen("error");
                    title.Text = "We can try that once more. Run setup again.";
                }
                else ShowScreen("error");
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
