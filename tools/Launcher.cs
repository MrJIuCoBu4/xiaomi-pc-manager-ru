using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Diagnostics;
using System.Management;
using System.Threading;
using System.Windows.Forms;
using System.Collections.Generic;

class Launcher {
    static readonly string root=AppDomain.CurrentDomain.BaseDirectory;
    static readonly string app=Path.Combine(root,"App");
    static readonly string version=File.ReadAllText(Path.Combine(root,"install-ru-2.txt")).Trim();
    static readonly int session=Process.GetCurrentProcess().SessionId;
    static bool Same(string a,string b){return String.Equals(a,b,StringComparison.OrdinalIgnoreCase);}
    static bool Auto(Process p){
        using(var w=new ManagementObject("Win32_Process.Handle='"+p.Id+"'")){
            return (Convert.ToString(w["CommandLine"])+" ").IndexOf(" --AutoRun=1 ",StringComparison.OrdinalIgnoreCase)>=0;
        }
    }

    // Only touch a tray icon owned by this instance of XiaomiPcManager.
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct Tip {
        public int size;
        public System.IntPtr window;
        public int id, flags, message;
        public System.IntPtr icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string text;
        public int state, mask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=256)] public string info;
        public int timeout;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=64)] public string title;
        public int infoFlags;
        public System.Guid guid;
        public System.IntPtr balloon;
    }
    delegate bool Visit(System.IntPtr h, System.IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visit visitor, System.IntPtr data);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(System.IntPtr h, out uint pid);
    [DllImport("shell32.dll",CharSet=CharSet.Unicode)] static extern bool Shell_NotifyIconW(int action, ref Tip tip);
    static bool Rename(uint owner){
        bool found=false;
        EnumWindows(delegate(System.IntPtr h, System.IntPtr data){
            uint pid;
            GetWindowThreadProcessId(h,out pid);
            if(pid==owner){
                Tip tip=new Tip{size=Marshal.SizeOf(typeof(Tip)),window=h,id=318,flags=4|128,text="XiaomiPcManager"};
                found=Shell_NotifyIconW(1,ref tip);
            }
            return !found;
        },System.IntPtr.Zero);
        return found;
    }

    static void UpdateTip(Process manager){
        if(version!="5.8.1.140" || manager==null)return;
        // Registration happens asynchronously after startup.
        using(manager){
            for(int i=0;i<60 && !manager.HasExited;i++){
                if(Rename((uint)manager.Id))return;
                if(manager.WaitForExit(500))return;
            }
        }
    }
    static Process Start(string arg){
        var info=new ProcessStartInfo(Path.Combine(app,"XiaomiPcManager.exe"),arg);
        info.UseShellExecute=false;
        info.WorkingDirectory=app;
        if(version=="5.8.1.140"){
            string hook=Path.Combine(root,"Language.dll");
            if(!File.Exists(hook))throw new FileNotFoundException("Не найден Language.dll");
            info.EnvironmentVariables["DOTNET_STARTUP_HOOKS"]=hook;
        }
        return Process.Start(info);
    }
    static Process Run(bool login,bool center){
        string original=File.ReadAllText(Path.Combine(root,"original-path.txt")).Trim();
        var victims=new List<Process>();
        bool automatic=true, ours=false;
        foreach(string name in new[]{"XiaomiPcManager","PcClipboard"}){
            foreach(Process p in Process.GetProcessesByName(name)){
                if(p.SessionId!=session || p.HasExited)continue;
                string path=p.MainModule.FileName;
                string rel=name=="PcClipboard"?@"PcClipboard\PcClipboard.exe":"XiaomiPcManager.exe";
                if(Same(path,Path.Combine(app,rel))){
                    if(name=="XiaomiPcManager")ours=true;
                    continue;
                }
                bool stock=Same(path,Path.Combine(original,rel));
                if(!stock && !path.StartsWith(Path.GetDirectoryName(root.TrimEnd('\\'))+"\\",StringComparison.OrdinalIgnoreCase))
                    throw new Exception("Закройте другую копию Xiaomi PC Manager и буфер обмена в трее.");
                if(!stock || (login && name=="XiaomiPcManager" && !Auto(p)))automatic=false;
                victims.Add(p);
            }
        }
        if(ours && login)return null;
        if(victims.Count>0){
            bool autoSwitch=login && automatic && victims.Exists(p=>p.ProcessName=="XiaomiPcManager");
            if(!autoSwitch && MessageBox.Show("Уже работает другая копия Xiaomi. Завершить её процессы и переключиться на русскую? Дождитесь окончания передачи файлов перед переключением.",
                "Xiaomi PC Manager RU",MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)!=DialogResult.Yes)return null;
            foreach(Process p in victims){
                if(p.HasExited)continue;
                try{p.Kill();if(!p.WaitForExit(5000))throw new Exception("Не удалось завершить "+p.ProcessName);}
                catch(InvalidOperationException){if(!p.HasExited)throw;}
            }
            Thread.Sleep(900);
        }
        return Start(center?"--open_controlcenter":login?"--AutoRun=1":"");
    }
    [STAThread] static void Main(string[] args){
        try{
            bool login=Array.IndexOf(args,"--login")>=0;

            Process manager;
            using(var guard=new Mutex(false,@"Local\XiaomiPcManagerRU21")){
                if(!guard.WaitOne(0))return;
                try{manager=Run(login,Array.IndexOf(args,"--center")>=0);}
                finally{guard.ReleaseMutex();}
            }
            UpdateTip(manager);
        }catch(Exception e){MessageBox.Show(e.Message,"Xiaomi PC Manager RU",MessageBoxButtons.OK,MessageBoxIcon.Warning);}
    }
}
