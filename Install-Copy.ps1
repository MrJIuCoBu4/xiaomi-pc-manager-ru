[CmdletBinding()]
param([int]$Choice,[switch]$CameraFix,[string]$Source,[switch]$TestCopy,[switch]$Rollback)
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$ErrorActionPreference='Stop'
$id=[Security.Principal.WindowsIdentity]::GetCurrent()
if(([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
 throw 'Запустите Install-RU.cmd без повышения прав.'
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
  else{$saveLink=$target -in "$dir\Start-RU.cmd","$dir\App\XiaomiPcManager.exe"}
 }
 $archive=$dir+'.backup-'+(Get-Date -Format 'yyyyMMdd-HHmmss')
 if(Test-Path -LiteralPath $archive){throw 'Backup exists'}
 Rename-Item -LiteralPath $dir -NewName (Split-Path $archive -Leaf) -ErrorAction Stop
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
if(Test-Path -LiteralPath $folder){throw "Копия уже существует. Закройте её и переименуйте папку для повторной установки — $folder"}
if($folder.StartsWith($Source+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid source'}
$wantCamera=[bool]$CameraFix
. "$PSScriptRoot\Patch.ps1" -TargetPath $Source -CameraFix:$wantCamera
Assert-Version
if($script:Catalog.appVersion -ne $version){throw 'Несовместимый набор файлов.'}
if(!$wantCamera -and (Get-PathHash "$Source\PcControlCenter.dll") -eq ($script:Catalog.files|Where-Object component -eq 'camera').patched){throw 'Исходная DLL уже изменена. Выберите чистую установку.'}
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
$exe=Join-Path $dest 'XiaomiPcManager.exe'
if($version -eq '5.8.1.140'){
 $csc=Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
 & $csc /nologo /target:library "/out:$folder\Language.dll" "$PSScriptRoot\tools\LanguageHook.cs"
 if($LASTEXITCODE){throw 'Не удалось собрать языковой модуль'}
 $batch=@(
 '@echo off'
 'setlocal'
 'set "DOTNET_STARTUP_HOOKS=%~dp0Language.dll"'
 'cd /d "%~dp0App" || exit /b 1'
 'start "" "XiaomiPcManager.exe"'
 )
 $exe=Join-Path $folder 'Start-RU.cmd'
 Set-Content -LiteralPath $exe -Value $batch -Encoding Ascii
}
if($TestCopy){Write-Host $folder;return}
$desktop=[Environment]::GetFolderPath('DesktopDirectory')
$link=Join-Path $desktop "Xiaomi PC Manager ($mode $version).lnk"
if(Test-Path -LiteralPath $link){throw "Ярлык уже существует — $link. Запустите $exe"}
$shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($link)
$shortcut.TargetPath=$exe
$shortcut.WorkingDirectory=$dest
$shortcut.IconLocation="$dest\XiaomiPcManager.exe,0"
if($exe.EndsWith('.cmd')){$shortcut.WindowStyle=7}
$shortcut.Save()
Write-Host $link
Write-Host "Закройте исходную программу в трее и запустите новый ярлык."
