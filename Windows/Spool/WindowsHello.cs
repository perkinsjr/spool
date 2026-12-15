using Microsoft.Win32;
using Windows.Security.Credentials.UI;

namespace Spool;

// A second, non-secret preference survives a lost local settings file.
// This is an application lock. DPAPI still protects saved keys separately.
internal sealed class WindowsLaunchPreference : ILaunchPreference
{
    private const string Path = @"Software\Spool";
    private const string Flag = "LockOnLaunch";
    public bool Enabled
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(Path);
            return key?.GetValue(Flag) != null;
        }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(Path);
            if (value) key.SetValue(Flag,1,RegistryValueKind.DWord);
            else key.DeleteValue(Flag,throwOnMissingValue:false);
        }
    }
}

internal sealed partial class MainWindow
{
    private async Task<bool> VerifyWithHello(string reason)
    {
        // The desktop interop call must be owned by this window. The UWP
        // RequestVerificationAsync overload cannot safely parent a Win32 prompt.
        if (!OperatingSystem.IsWindowsVersionAtLeast(10,0,22000) || TryGetPlatformHandle()?.Handle is not { } hwnd || hwnd == 0)
            throw new UserError("The Windows Hello app lock requires Windows 11.");
        try
        {
            var status = await UserConsentVerifier.CheckAvailabilityAsync();
            if (status != UserConsentVerifierAvailability.Available)
                throw new UserError(status switch
                {
                    UserConsentVerifierAvailability.NotConfiguredForUser => "Set up Windows Hello in Windows Settings under Accounts → Sign-in options.",
                    UserConsentVerifierAvailability.DisabledByPolicy => "Your organization has disabled Windows Hello.",
                    UserConsentVerifierAvailability.DeviceBusy => "Windows Hello is busy. Try again in a moment.",
                    _ => "Windows Hello isn’t available on this device."
                });
            Lifetime.ThrowIfCancellationRequested();
            var result = await UserConsentVerifierInterop.RequestVerificationForWindowAsync(hwnd,reason);
            return result == UserConsentVerificationResult.Verified;
        }
        catch (UserError) { throw; }
        catch { throw new UserError("Windows Hello couldn’t verify your identity. Check your sign-in options and try again."); }
    }
}
