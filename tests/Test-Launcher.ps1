# Exercise rollback against isolated user folders, never the real desktop.
$ErrorActionPreference='Stop'
$fixture=Join-Path $env:TEMP ('xm-links-'+[guid]::NewGuid().ToString('N'))
$oldLocal=$env:LOCALAPPDATA
try{
 $env:LOCALAPPDATA=$fixture
 $install=Join-Path $fixture 'XiaomiPCManager-RU\5.8.1.140-2.0-RU'
 [void][IO.Directory]::CreateDirectory($install)
 $scriptText=Get-Content "$PSScriptRoot\..\Install-Copy.ps1" -Encoding UTF8 -Raw
 $scriptText=$scriptText.Replace("Xiaomi PC Manager RU "+[char]39+"+[Security.Principal.WindowsIdentity]", "Xiaomi RU Test "+[guid]::NewGuid().ToString("N")+[char]39+"+[Security.Principal.WindowsIdentity]")
 foreach($key in 'Startup','Programs','DesktopDirectory'){
  $scriptText=$scriptText.Replace("[Environment]::GetFolderPath('$key')",'$env:LOCALAPPDATA')
 }
 if($scriptText.Contains('GetFolderPath')){throw 'Folder isolation failed'}
 Set-Content "$fixture\test.ps1" $scriptText -Encoding UTF8
 Set-Content "$install\install-ru-2.txt" '5.8.1.140'
 $w=New-Object -ComObject WScript.Shell
 foreach($name in 'Xiaomi PC Manager RU','Xiaomi Control Center RU','Xiaomi PC Manager (RU 5.8.1.140)'){
  $link=$w.CreateShortcut("$fixture\$name.lnk")
  $link.TargetPath="$install\LauncherRU.exe"
  $link.Save()
 }
 & "$fixture\test.ps1" -Rollback -Choice 1
 if((Test-Path $install) -or @(Get-ChildItem $fixture -Filter '*.lnk').Count -or @(Get-ChildItem "$fixture\XiaomiPCManager-RU" -Filter '*.lnk' -Recurse).Count -ne 3){throw 'Rollback failed'}
 'PASS: all three shortcuts archived'
}finally{
 $env:LOCALAPPDATA=$oldLocal
 if((Split-Path $fixture) -eq $env:TEMP.TrimEnd('\') -and (Split-Path $fixture -Leaf) -match '^xm-links-[a-f0-9]{32}$'){Remove-Item -LiteralPath $fixture -Recurse -Force}
}
