using System.Threading;
using Crab.Core;

namespace Crab.App;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        using var mutex = new Mutex(true, @"Local\Crab.Dictation.SingleInstance", out var isFirstInstance);
        if (!isFirstInstance) return;

        Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
        Application.ThreadException += (_, e) => AppPaths.Log("ui exception: " + e.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, e) => AppPaths.Log("unhandled exception: " + e.ExceptionObject);

        ApplicationConfiguration.Initialize();
        AppPaths.Log($"app start version={CrabInfo.Version} os={Environment.OSVersion.VersionString} arch={System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture}");

        using var context = new TrayAppContext(background: args.Contains("--background"));
        Application.Run(context);
    }
}
