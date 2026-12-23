using System.Globalization;
using System.Runtime.InteropServices;

public class StartupHook
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool SetProcessPreferredUILanguages(uint flags, string names, out uint count);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool SetThreadPreferredUILanguages(uint flags, string names, out uint count);

    public static void Initialize()
    {
        System.Environment.SetEnvironmentVariable("DOTNET_STARTUP_HOOKS", null);
        uint count;
        const string languages = "zh-CN\0\0";
        SetProcessPreferredUILanguages(8, languages, out count);
        SetThreadPreferredUILanguages(8, languages, out count);
        CultureInfo.DefaultThreadCurrentUICulture = new CultureInfo("zh-CN");
        CultureInfo.CurrentUICulture = CultureInfo.DefaultThreadCurrentUICulture;
    }
}
