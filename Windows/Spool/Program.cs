using System.IO.Pipes;
using System.Text.Json;
using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Threading;

[assembly: System.Runtime.CompilerServices.InternalsVisibleTo("Spool.Smoke")]

namespace Spool;

internal static class Program
{
    private const string Pipe = "Spool.Media.Open.v1";
    [STAThread]
    public static void Main(string[] args)
    {
        using var single = new Mutex(true,@"Local\Spool.Media.1",out bool first);
        if (!first)
        {
            try
            {
                using var client = new NamedPipeClientStream(".",Pipe,PipeDirection.Out,PipeOptions.CurrentUserOnly);
                client.Connect(3000);
                JsonSerializer.Serialize(client,args);
            }
            catch (Exception ex) when (ex is TimeoutException or IOException or UnauthorizedAccessException) { }
            return;
        }
        Build().StartWithClassicDesktopLifetime(args);
        GC.KeepAlive(single);
    }
    internal static bool CompatibilityRuntime => OperatingSystem.IsWindows() &&
        System.Runtime.InteropServices.NativeLibrary.TryGetExport(GetModuleHandle("ntdll.dll"),"wine_get_version",out _);

    [System.Runtime.InteropServices.DllImport("kernel32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
    private static extern nint GetModuleHandle(string name);

    internal static AppBuilder Build()
    {
        var builder=AppBuilder.Configure<App>().UsePlatformDetect().WithInterFont();
        if (CompatibilityRuntime) builder.With(new Win32PlatformOptions { RenderingMode=[Win32RenderingMode.Software] });
        return builder;
    }
    internal static async Task Listen(MainWindow window, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var server = new NamedPipeServerStream(Pipe,PipeDirection.In,1,PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await server.WaitForConnectionAsync(ct).ConfigureAwait(false);
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(TimeSpan.FromSeconds(5));
                var paths = await JsonSerializer.DeserializeAsync<string[]>(server,cancellationToken:timeout.Token).ConfigureAwait(false);
                Dispatcher.UIThread.Post(() => window.Receive(paths ?? []));
            }
            catch (OperationCanceledException) { }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
            {
                await Task.Delay(500).ConfigureAwait(false);
            }
        }
    }
}

public sealed partial class App : Application
{
    internal static Func<MainWindow>? WindowFactory;
    public override void Initialize() => AvaloniaXamlLoader.Load(this);
    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            var window = WindowFactory?.Invoke() ?? new MainWindow(new Network(), LibraryStore.DefaultDirectory,desktop.Args ?? []);
            desktop.MainWindow = window;
            if (WindowFactory == null) _ = Program.Listen(window,window.Lifetime);
        }
        base.OnFrameworkInitializationCompleted();
    }
}
