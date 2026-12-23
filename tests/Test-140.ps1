param([Parameter(Mandatory=$true)][string]$Source)
$ErrorActionPreference='Stop'
$fixture=Join-Path $env:TEMP ('xiaomi140-'+[guid]::NewGuid().ToString('N'))
$repo=Split-Path $PSScriptRoot
$extra=Get-Content "$repo/patches/140.json" -Raw|ConvertFrom-Json
$baseCatalog=Get-Content "$repo/patches/catalog.json" -Raw|ConvertFrom-Json
$targets=@($baseCatalog.files|Where-Object component -eq 'ui')+$extra.files+$extra.guards
foreach($entry in $targets){
 if($entry.original -eq 'ABSENT'){continue}
 $to=Join-Path $fixture $entry.path
 [void][IO.Directory]::CreateDirectory((Split-Path $to))
 Copy-Item -LiteralPath (Join-Path $Source $entry.path) -Destination $to
}
. "$repo/Patch.ps1" -TargetPath $fixture -CameraFix -NoOSD
if($script:Catalog.appVersion -ne '5.8.1.140'){throw 'Wrong version'}
try{
 if((Install-Patch) -ne 13){throw 'Unexpected patch count'}
 if((Install-Patch) -ne 0){throw 'Repeat failed'}
 foreach($entry in $script:Catalog.files){
  if($entry.component -eq 'osd'){continue}
  if((Get-PathHash (Join-Path $fixture $entry.path)) -ne $entry.patched){throw $entry.path}
 }
 if((Restore-Patch) -ne 13){throw 'Restore failed'}
 foreach($entry in $targets){
  if($entry.original -and (Get-PathHash (Join-Path $fixture $entry.path)) -ne $entry.original){throw $entry.path}
 }
 'PASS 140 install, repeat, hashes, restore'
}finally{
 foreach($zip in $script:Archives.Values){$zip.Dispose()}
 if((Split-Path $fixture -Leaf) -match '^xiaomi140-[0-9a-f]{32}$' -and (Split-Path $fixture) -eq $env:TEMP.TrimEnd('\')){Remove-Item -LiteralPath $fixture -Recurse -Force}
}
