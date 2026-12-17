using System;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Windows.Forms;

[assembly: AssemblyTitle("VPN Meter")]
[assembly: AssemblyVersion("0.3.1.0")]

internal static class Launcher
{
    static string Read(string name)
    {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (var reader = new StreamReader(stream)) return reader.ReadToEnd();
    }

    [STAThread]
    static int Main(string[] args)
    {
        bool worker = args.Length > 0 && args[0] == "--worker";
        string folder = null;
        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            Environment.CurrentDirectory = root;
            using (var space = RunspaceFactory.CreateRunspace())
            using (var shell = PowerShell.Create())
            {
                space.ApartmentState = ApartmentState.STA;
                space.ThreadOptions = PSThreadOptions.UseCurrentThread;
                space.Open();
                shell.Runspace = space;
                var state = space.SessionStateProxy;
                state.Path.SetLocation(root);
                state.SetVariable("PortableRoot", root);
                state.SetVariable("PortableExe", Assembly.GetExecutingAssembly().Location);
                if (worker)
                {
                    Guid id;
                    if ((args.Length != 2 && args.Length != 3) || !Guid.TryParseExact(args[1], "D", out id)
                        || (args.Length == 3 && args[2] != "-Refresh")) return 2;
                    folder = Path.Combine(root, "results", id.ToString());
                    if (!Directory.Exists(folder)) return 2;
                    state.SetVariable("EmbeddedLocations", ScriptBlock.Create(Read("locations.ps1")));
                    state.SetVariable("EmbeddedPilot", ScriptBlock.Create(Read("pilot.ps1")));
                    shell.AddScript(Read("measure.ps1"), false).AddStatement();
                    shell.AddScript(Read("worker.ps1")).AddParameter("Id", id)
                         .AddParameter("Refresh", args.Length == 3);
                }
                else
                {
                    if (args.Length != 0 && (args.Length != 1 || args[0] != "--self-test")) return 2;
                    state.SetVariable("EmbeddedWindow", Read("window.xaml"));
                    if (args.Length == 1)
                    {
                        shell.AddScript(Read("measure.ps1"), false).AddStatement();
                        shell.AddScript(Read("measure.test.ps1")).AddStatement();
                    }
                    shell.AddScript(Read("app.ps1")).AddParameter("SelfTest", args.Length == 1);
                }
                shell.Invoke();
                if (shell.Streams.Error.Count > 0) throw new Exception(shell.Streams.Error[0].ToString());
                return worker && File.Exists(Path.Combine(folder, "error.txt")) ? 1 : 0;
            }
        }
        catch (Exception ex)
        {
            if (worker && folder != null)
            {
                try { File.WriteAllText(Path.Combine(folder, "error.txt"), ex.Message); }
                catch (IOException) { return 1; }
            }
            else if (args.Length == 0) MessageBox.Show(ex.Message, "VPN Meter");
            return 1;
        }
    }
}
