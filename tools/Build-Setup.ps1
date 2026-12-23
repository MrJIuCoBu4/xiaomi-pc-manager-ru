param([switch]$Offline)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$stage=Join-Path $env:TEMP ('xm-build-'+[guid]::NewGuid().ToString('N'))
[void](New-Item $stage -ItemType Directory)
foreach($name in 'tools','patches','translations'){[void](New-Item "$stage\$name" -ItemType Directory)}
foreach($name in 'Install-Copy.ps1','Patch.ps1','LICENSE','tools/LanguageHook.cs','tools/Launcher.cs','translations/native.csv','translations/search-140.json'){
 Copy-Item "$root\$name" "$stage\$name"
}
Get-ChildItem "$root\patches" -File|Where-Object Name -ne '5.8.1.130.xpr.zip'|Copy-Item -Destination "$stage\patches"
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip=$stage+'.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($stage,$zip)
$flags=@("/resource:$zip,package.zip")
$name='Xiaomi-RU.exe'
if($Offline){
 $flags+="/resource:$root\patches\5.8.1.130.xpr.zip,5.8.1.130.xpr.zip"
 $name='Xiaomi-RU-Offline.exe'
}
$bin=Join-Path $root 'download\2.1'
[void][IO.Directory]::CreateDirectory($bin)
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /codepage:65001 /reference:System.IO.Compression.FileSystem.dll "/out:$bin\$name" @flags "$PSScriptRoot\Setup.cs"
if($LASTEXITCODE){throw 'Build failed'}
if((Split-Path $stage -Leaf) -match '^xm-build-[0-9a-f]{32}$' -and (Split-Path $stage) -eq $env:TEMP.TrimEnd('\')){
 Remove-Item -LiteralPath $stage -Recurse -Force
 Remove-Item -LiteralPath $zip
}
Get-FileHash "$bin\$name"
