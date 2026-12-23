using System;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Reflection;
using System.Diagnostics;
using System.Drawing;
using System.Windows.Forms;
using System.Security.Cryptography;
using System.Threading.Tasks;
using System.Text;
using System.Collections.Generic;

class Setup : Form {
    const string Pack="5.8.1.130.xpr.zip";
    const string Hash="D7B0497324BDF42303060B8F717ED3A0B7C8173756D303E91D8F9AB37D300B56";
    const string Url="https://raw.githubusercontent.com/MrJIuCoBu4/xiaomi-pc-manager-ru/0429cf135c2acaad551d0082cbb36d32b0949dcc/patches/";
    CheckBox startup=new CheckBox();
    CheckBox camera=new CheckBox();
    Button install=new Button(), undo=new Button();
    Label status=new Label();
    ProgressBar bar=new ProgressBar();
    ComboBox copies=new ComboBox();
    bool busy;
    static bool Offline {get{return Assembly.GetExecutingAssembly().GetManifestResourceInfo(Pack)!=null;}}
    static void Extract(string name,string path){
        using(var r=Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using(var w=File.Create(path))r.CopyTo(w);
    }
    static void Prepare(string folder,bool rollback){
        string bundle=Path.Combine(folder,"package.zip");
        Extract("package.zip",bundle);
        ZipFile.ExtractToDirectory(bundle,folder);
        if(rollback)return;
        string pack=Path.Combine(folder,"patches",Pack);
        if(Offline)Extract(Pack,pack);
        else {
            ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
            using(var client=new WebClient())client.DownloadFile(Url+Pack,pack);
        }
        using(var sha=SHA256.Create())
        using(var stream=File.OpenRead(pack))
            if(BitConverter.ToString(sha.ComputeHash(stream)).Replace("-","")!=Hash)
                throw new Exception("Файл перевода повреждён. Установка отменена.");
    }
    void RefreshCopies(){
        copies.Items.Clear();
        string root=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        foreach(string v in new[]{"5.8.1.140","5.8.1.130"})
            foreach(string mode in new[]{"RU","RU-Camera"})
                if(File.Exists(Path.Combine(root,"XiaomiPCManager-RU",v+"-2.0-"+mode,"install-ru-2.txt")))
                    copies.Items.Add(v+(mode=="RU"?"   •   Русская копия":"   •   Скрыто предупреждение камеры"));
        if(File.Exists(Path.Combine(root,"XiaomiLanguage581140","RU","install-ru-2.txt")))
            copies.Items.Add("5.8.1.140   •   Ранняя русская копия");
        if(copies.Items.Count>0)copies.SelectedIndex=0;
        else copies.Items.Add("Установленных копий нет");
        copies.SelectedIndex=0;
        undo.Enabled=copies.Enabled=!copies.Text.StartsWith("Установленных");
    }
    static string Run(string dir,string args){
        var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),
            "-NoProfile -NonInteractive -File \""+Path.Combine(dir,"Install-Copy.ps1")+"\" "+args);
        start.WorkingDirectory=dir;
        start.UseShellExecute=false;
        start.CreateNoWindow=true;
        start.RedirectStandardOutput=start.RedirectStandardError=true;
        start.StandardOutputEncoding=start.StandardErrorEncoding=Encoding.UTF8;
        using(var p=Process.Start(start)){
            var err=p.StandardError.ReadToEndAsync();
            string output=p.StandardOutput.ReadToEnd();
            p.WaitForExit();
            if(p.ExitCode!=0)throw new Exception(err.Result.Length>0?err.Result:output);
            return output;
        }
    }
    async void Apply(bool rollback){
        if(busy)return;
        if(rollback && MessageBox.Show("Переместить выбранную копию и её ярлык в резервную папку?\n"+copies.Text,
            Text,MessageBoxButtons.OKCancel,MessageBoxIcon.Question)!=DialogResult.OK)return;
        string args=rollback?"-Rollback -Choice "+(copies.SelectedIndex+1):(camera.Checked?"-CameraFix":"");
        if(!rollback)args+=" -Startup "+(startup.CheckState==CheckState.Indeterminate?"Keep":startup.Checked?"On":"Off");
        busy=true;
        startup.Enabled=install.Enabled=undo.Enabled=camera.Enabled=copies.Enabled=false;
        status.Text=rollback?"Сохраняем резервную копию…":"Готовим перевод. Это может занять несколько минут…";
        bar.Visible=true;
        string dir=Path.Combine(Path.GetTempPath(),"Xiaomi-RU-"+Guid.NewGuid().ToString("N"));
        try{
            Directory.CreateDirectory(dir);
            string log=await Task.Run(()=>{Prepare(dir,rollback);return Run(dir,args);});
            status.Text=rollback?"Готово. Используйте исходный ярлык Xiaomi.":"Готово. Откройте новый ярлык на рабочем столе.";
            MessageBox.Show(log,Text,MessageBoxButtons.OK,MessageBoxIcon.Information);
        }catch(Exception ex){
            status.Text="Операция не завершена. Оригинал сохранён.";
            MessageBox.Show(ex.Message,Text,MessageBoxButtons.OK,MessageBoxIcon.Warning);
        }finally{
            try{Directory.Delete(dir,true);}catch(IOException){}catch(UnauthorizedAccessException){}
            bar.Visible=busy=false;
            startup.Enabled=install.Enabled=camera.Enabled=true;
            RefreshCopies();
        }
    }
    void Place(Control c,string text,int x,int y,int w,int h){
        c.Text=text;c.SetBounds(x,y,w,h);Controls.Add(c);
    }
    Setup(){
        Text="Xiaomi PC Manager RU  •  2.1";
        Font=new Font("Segoe UI",10);
        AutoScaleMode=AutoScaleMode.Dpi;
        ClientSize=new Size(540,524);
        FormBorderStyle=FormBorderStyle.FixedDialog;
        MaximizeBox=false;StartPosition=FormStartPosition.CenterScreen;
        BackColor=Color.White;
        ForeColor=Color.FromArgb(32,44,64);
        Place(new Label{Font=new Font("Segoe UI",17,FontStyle.Bold)},"Xiaomi PC Manager на русском",24,18,495,42);
        Place(new Label(),"Для 5.8.1.140 и 5.8.1.130  •  Бесплатно  •  "+(Offline?"Без интернета":"Загрузка 29 МБ"),26,64,495,25);
        Place(new Label(),"Настройка отдельной копии и её ярлыка на рабочем столе.\nЯзык Windows и оригинальная установка сохранятся.",26,94,490,50);
        Place(camera,"Скрыть предупреждение о недоступной камере",26,149,490,27);
        Place(new Label{ForeColor=Color.DimGray,Font=new Font("Segoe UI",9)},"Этот пункт меняет DLL копии и нарушает её цифровую подпись.\nОн не исправляет неисправности камеры.",27,178,490,42);
        startup.ThreeState=true; startup.CheckState=CheckState.Indeterminate;
        Place(startup,"Запускать эту копию при входе в Windows",26,221,490,25);
        Place(new Label{Font=new Font("Segoe UI",9)},"Квадрат — оставить как есть. Галочка — при входе завершить штатный автозапуск менеджера и его буфера обмена и открыть RU.",26,250,486,58);
        Place(install,"Установить или обновить запуск",26,319,488,43);
        install.FlatStyle=FlatStyle.Flat;install.BackColor=Color.FromArgb(25,91,192);install.ForeColor=Color.White;
        Place(new Label(),"Вернуться к оригиналу",26,380,480,24);
        copies.DropDownStyle=ComboBoxStyle.DropDownList;
        Place(copies,"",26,410,340,32);
        Place(undo,"Откатиться",378,408,136,33);
        Place(status,"Перед запуском копии закройте оригинал в трее.",26,455,490,45);
        Place(bar,"",26,500,488,6);bar.Style=ProgressBarStyle.Marquee;bar.Visible=false;
        install.Click+=(s,e)=>Apply(false);undo.Click+=(s,e)=>Apply(true);
        FormClosing+=(s,e)=>{e.Cancel=busy;};
        RefreshCopies();
    }
    [STAThread] static void Main(string[] args){
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new Setup());
    }
}
