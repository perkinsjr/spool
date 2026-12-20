using System.Runtime.InteropServices;

namespace Spool;

internal sealed partial class MainWindow
{
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
    private struct ShellOperation
    {
        public nint Owner;
        public uint Operation;
        public string From;
        public nint To;
        public ushort Flags;
        public int Aborted;
        public nint Mappings, ProgressTitle;
    }

    [DllImport("shell32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]
    private static extern int SHFileOperationW(ref ShellOperation operation);

    private void MoveToRecycleBin(string path)
    {
        if (!OperatingSystem.IsWindows() || TryGetPlatformHandle()?.Handle is not {} hwnd || hwnd == 0)
            throw new UserError("The Windows Recycle Bin is unavailable.");
        // The app has already confirmed recycling. Keep the system warning if
        // Windows cannot recycle this video (e.g. a large file or network drive).
        const ushort Silent=0x0004, NoConfirmation=0x0010, AllowUndo=0x0040,
            NoRecursion=0x1000, NoConnectedElements=0x2000, WantNukeWarning=0x4000;
        var operation = new ShellOperation
        {
            Owner=hwnd, Operation=3, // FO_DELETE
            From=path + '\0', // Shell expects two NULs, including the marshaler's terminator.
            Flags=Silent | NoConfirmation | AllowUndo | NoRecursion | NoConnectedElements | WantNukeWarning
        };
        var result=SHFileOperationW(ref operation);
        if (operation.Aborted != 0) throw new OperationCanceledException();
        if (result != 0) throw new UserError("Windows couldn’t remove this video. Check that it’s closed and you have permission.");
    }
}
