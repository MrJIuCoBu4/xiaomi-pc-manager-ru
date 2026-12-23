[CmdletBinding()]
param([string]$TargetPath=(Join-Path $env:ProgramFiles 'MI\XiaomiPCManager\5.8.1.140'))
$ErrorActionPreference='Stop'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if(([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
 throw 'Run the launcher as a regular user.'
}
$dir=(Resolve-Path -LiteralPath $TargetPath).ProviderPath
$exe=Join-Path $dir 'XiaomiPcManager.exe'
if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'XiaomiPcManager.exe not found'}
if(Get-Process XiaomiPcManager -ErrorAction SilentlyContinue){throw 'Exit Xiaomi PC Manager through the tray first.'}
$cache=Join-Path $env:LOCALAPPDATA 'XiaomiPCManager-RU\Launcher'
[void][IO.Directory]::CreateDirectory($cache)
$src=Join-Path $PSScriptRoot 'tools\LanguageHook.cs'
$key=(Get-FileHash -LiteralPath $src).Hash
$dll=Join-Path $cache ("Language-$key.dll")
$compiler=Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if(!(Test-Path -LiteralPath $dll)){
 & $compiler /nologo /target:library "/out:$dll" $src
 if($LASTEXITCODE){throw 'Could not compile the language hook'}
}
$info=[Diagnostics.ProcessStartInfo]::new()
$info.FileName=$exe
$info.WorkingDirectory=$dir
$info.UseShellExecute=$false
$info.EnvironmentVariables['DOTNET_STARTUP_HOOKS']=$dll
[void][Diagnostics.Process]::Start($info)
