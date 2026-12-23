[CmdletBinding()]
param([ValidateSet("Keep","On","Off")][string]$Startup="Keep",[int]$Choice,[switch]$CameraFix,[string]$Source,[switch]$TestCopy,[switch]$Rollback)
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$ErrorActionPreference='Stop'
$id=[Security.Principal.WindowsIdentity]::GetCurrent()
if(([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
 throw 'Запустите Install-RU.cmd без повышения прав.'
}
$shell=New-Object -ComObject WScript.Shell
$loginLink=Join-Path ([Environment]::GetFolderPath('Startup')) 'Xiaomi PC Manager RU.lnk'
$panel=Join-Path ([Environment]::GetFolderPath('Programs')) 'Xiaomi Control Center RU.lnk'
$taskName='Xiaomi PC Manager RU '+[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
function Get-LoginTask {
 $t=Get-ScheduledTask -TaskPath '\' -ErrorAction Stop|Where-Object TaskName -eq $taskName
 if($t -and (@($t.Actions).Count -ne 1 -or $t.Actions.Arguments -ne '--login' -or $t.Actions.Execute -notlike "$env:LOCALAPPDATA\XiaomiPCManager-RU\5.8.1.*-2.0-RU*\LauncherRU.exe" -or $t.Principal.RunLevel -ne 'Limited')){throw 'Unexpected task owner or action'}
 return $t
}
function Disable-RuLogin($launcher){
 $t=Get-LoginTask
 if($t -and $t.Actions.Execute -eq $launcher){
  Unregister-ScheduledTask -TaskPath '\' -TaskName $taskName -Confirm:$false
 }
}
function Enable-RuLogin($launcher){
 $me=[Security.Principal.WindowsIdentity]::GetCurrent().Name
 $existing=Get-LoginTask
 $act=New-ScheduledTaskAction -Execute $launcher -Argument '--login' -WorkingDirectory (Split-Path $launcher)
 $trigger=New-ScheduledTaskTrigger -AtLogOn -User $me
 $principal=New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited
 $settings=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
 Register-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $act -Trigger $trigger -Principal $principal -Settings $settings -Force:([bool]$existing) -ErrorAction Stop|Out-Null
}
function Get-Owner($file){
 if(Test-Path -LiteralPath $file){return $shell.CreateShortcut($file).TargetPath}
 return ''
}
function Set-RuLink($file,$target,$arg){
 $ln=$shell.CreateShortcut($file)
 $ln.TargetPath=$target
 $ln.Arguments=$arg
 $ln.WorkingDirectory=(Split-Path $target)
 $ln.IconLocation="$(Split-Path $target)\App\XiaomiPcManager.exe,0"
 $ln.WindowStyle=1
 if($arg -eq '--center'){$ln.Hotkey='CTRL+ALT+M'}
 $ln.Save()
}
if($Rollback){
 $root=Join-Path $env:LOCALAPPDATA 'XiaomiPCManager-RU'
 $desktop=[Environment]::GetFolderPath('DesktopDirectory')
 $choices=@()
 foreach($version in '5.8.1.140','5.8.1.130'){
  foreach($mode in 'RU','RU-Camera'){
   $dir=Join-Path $root "$version-2.0-$mode"
   if(!(Test-Path -LiteralPath "$dir\install-ru-2.txt" -PathType Leaf)){continue}
   $choices+=@{dir=$dir;link=(Join-Path $desktop "Xiaomi PC Manager ($mode $version).lnk")}
   Write-Host "$($choices.Count). $dir"
  }
 }
 $legacy=Join-Path $env:LOCALAPPDATA 'XiaomiLanguage581140\RU'
 if(Test-Path -LiteralPath "$legacy\install-ru-2.txt" -PathType Leaf){
  $choices+=@{dir=$legacy;link=(Join-Path $desktop 'Xiaomi PC Manager (RU).lnk')}
  Write-Host "$($choices.Count). $legacy"
 }
 if(!$choices.Count){Write-Host 'Нет копий, созданных этим установщиком.';return}
 $pick=if($Choice){[string]$Choice}else{Read-Host 'Номер копии для отката (Enter — отмена)'}
 if(!$pick){return}
 if($pick -notmatch '^[1-5]$' -or [int]$pick -gt $choices.Count){throw 'Неверный номер'}
 $selected=$choices[([int]$pick-1)]
 $dir=$selected.dir
 $link=$selected.link
 foreach($path in (Split-Path $dir),$dir){
  if((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link'}
 }
 if(Get-Process | Where-Object {$_.Path -and $_.Path.StartsWith($dir+'\',[StringComparison]::OrdinalIgnoreCase)}){
  throw 'Закройте менеджер и буфер обмена в трее. Если они остаются в памяти, перезагрузите ПК и повторите откат.'
 }
 $saveLink=$false
 if(Test-Path -LiteralPath $link -PathType Leaf){
  $target=(New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath
  if($dir -eq $legacy){$saveLink=$target -eq (Join-Path (Split-Path $dir) 'LaunchRU.cmd')}
  else{$saveLink=$target -in "$dir\LauncherRU.exe", "$dir\Start-RU.cmd","$dir\App\XiaomiPcManager.exe"}
 }
 $archive=$dir+'.backup-'+(Get-Date -Format 'yyyyMMdd-HHmmss')
 if(Test-Path -LiteralPath $archive){throw 'Backup exists'}
 Rename-Item -LiteralPath $dir -NewName (Split-Path $archive -Leaf) -ErrorAction Stop
 try{Disable-RuLogin "$dir\LauncherRU.exe"}catch{Rename-Item -LiteralPath $archive -NewName (Split-Path $dir -Leaf);throw}
 foreach($extra in $loginLink,$panel){
  if((Get-Owner $extra) -eq "$dir\LauncherRU.exe"){Move-Item -LiteralPath $extra -Destination $archive}
 }
 if($saveLink){Move-Item -LiteralPath $link -Destination $archive}
 Write-Host "Резервная копия — $archive"
 Write-Host 'Запустите исходную программу её обычным ярлыком. Ярлык в архиве указывает на прежний путь.'
 return
}
if(!$Source){
 foreach($ver in '5.8.1.140','5.8.1.130'){
  $candidate=Join-Path $env:ProgramFiles "MI\XiaomiPCManager\$ver"
  if(Test-Path -LiteralPath "$candidate\XiaomiPcManager.exe"){$Source=$candidate;break}
 }
}
if(!$Source){throw 'Не найден Xiaomi PC Manager 5.8.1.140 или 5.8.1.130.'}
$Source=(Resolve-Path -LiteralPath $Source).ProviderPath
$version=(Get-Item -LiteralPath "$Source\XiaomiPcManager.exe").VersionInfo.FileVersion
if($version -notin '5.8.1.140','5.8.1.130'){throw "Неизвестная версия $version"}
$mode=if($CameraFix){'RU-Camera'}else{'RU'}
$folder=Join-Path $env:LOCALAPPDATA "XiaomiPCManager-RU\$version-2.0-$mode"
if($TestCopy){$folder=Join-Path $env:TEMP ('xm-test-'+[guid]::NewGuid().ToString('N'))}
$dest=Join-Path $folder 'App'
$wantCamera=[bool]$CameraFix
. "$PSScriptRoot\Patch.ps1" -TargetPath $Source -CameraFix:$wantCamera
Assert-Version
if($script:Catalog.appVersion -ne $version){throw 'Несовместимый набор файлов.'}
if(!$wantCamera -and (Get-PathHash "$Source\PcControlCenter.dll") -eq ($script:Catalog.files|Where-Object component -eq 'camera').patched){throw 'Исходная DLL уже изменена. Выберите чистую установку.'}
$reuse=Test-Path -LiteralPath $folder
if($folder.StartsWith($Source+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid source'}
if($reuse){
 if(!(Test-Path "$folder\install-ru-2.txt") -or (Get-Content "$folder\install-ru-2.txt" -First 1) -ne $version){throw 'Unknown installation'}
 foreach($path in $folder,$dest){
  if((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link'}
 }
 foreach($file in $script:Catalog.files){
  if($file.component -eq 'osd'){continue}
  $expected=if($file.component -eq 'camera' -and !$wantCamera){$file.original}else{$file.patched}
  if((Get-PathHash (Get-SafePath $dest $file.path)) -ne $expected){throw "Повреждена копия. Выполните откат и повторите установку. $($file.path)"}
 }
 if((Get-PathHash "$dest\XiaomiPcManager.exe") -ne (Get-PathHash "$Source\XiaomiPcManager.exe")){throw 'EXE mismatch'}
}else{
Write-Host "Копирование $version в $folder"
[void](New-Item -Path $folder -ItemType Directory)
Set-Content -LiteralPath "$folder\install-ru-2.txt" -Value $version -Encoding ascii
& robocopy.exe $Source $dest /E /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XD .xiaomi-pc-manager-ru
if($LASTEXITCODE -ge 8){throw 'Ошибка копирования'}
$script:Root=$dest
try{
 $changed=Install-Patch
 Write-Host "Изменено файлов — $changed"
}finally{foreach($archive in $script:Archives.Values){$archive.Dispose()}}
}
$csc=Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if($version -eq '5.8.1.140' -and !$reuse){
 & $csc /nologo /target:library "/out:$folder\Language.dll" "$PSScriptRoot\tools\LanguageHook.cs"
 if($LASTEXITCODE){throw 'Не удалось собрать языковой модуль'}
}
$exe="$folder\LauncherRU.exe"
& $csc /nologo /target:winexe /codepage:65001 /reference:System.Management.dll "/out:$exe" "$PSScriptRoot\tools\Launcher.cs"
if($LASTEXITCODE){throw 'Не удалось собрать модуль запуска'}
Set-Content "$folder\original-path.txt" $Source -Encoding UTF8
if($TestCopy){Write-Host $folder;return}
$desktop=[Environment]::GetFolderPath('DesktopDirectory')
$link=Join-Path $desktop "Xiaomi PC Manager ($mode $version).lnk"
if((Get-Owner $link) -notin '',$exe,"$folder\Start-RU.cmd","$dest\XiaomiPcManager.exe"){throw "Ярлык занят — $link"}
foreach($extra in $loginLink,$panel){
 $owner=Get-Owner $extra
 if($owner -and $owner -notlike "$env:LOCALAPPDATA\XiaomiPCManager-RU\5.8.1.*-2.0-RU*\LauncherRU.exe"){throw "Ярлык занят — $extra"}
}
Set-RuLink $link $exe ''
Set-RuLink $panel $exe '--center'
if($Startup -eq 'On'){
 Enable-RuLogin $exe
 if(Get-Owner $loginLink){Remove-Item -LiteralPath $loginLink}
}
if($Startup -eq 'Off'){Disable-RuLogin $exe}
if($Startup -eq 'Off' -and (Get-Owner $loginLink) -eq $exe){Remove-Item -LiteralPath $loginLink}
Write-Host "Ярлык готов — $link"
Write-Host 'Центр управления — Ctrl+Alt+M. Откройте ярлык для переключения.'
