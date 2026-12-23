# Recompute only translated UI outputs for a known, clean 5.8.1.140 installation.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$Source,
 [switch]$Write
)
$ErrorActionPreference='Stop'
$rootDir=Split-Path $PSScriptRoot
$inputDir=(Resolve-Path -LiteralPath $Source).ProviderPath
. "$rootDir\Patch.ps1" -TargetPath $inputDir
if($script:Catalog.appVersion -ne '5.8.1.140'){throw 'Expected 5.8.1.140'}
Assert-Version
$manifest=Join-Path $script:Package '140.json'
$next=Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
$updates=0
try{
 foreach($entry in $script:Catalog.files){
  if(!$entry.basePri -and $entry.transform -ne 'ru140'){continue}
  $filePath=Get-SafePath $script:Root $entry.path
  if((Get-PathHash $filePath) -ne $entry.original){throw "Original file required: $($entry.path)"}
  if($entry.component -ne 'ui'){continue}
  $bytes=Read-PathBytes $filePath
  if($entry.basePri){
   $from=$entry.variants | Where-Object source -eq $entry.original | Select-Object -First 1
   $baseBytes=Apply-Delta $bytes (Read-Delta $from) $entry.size
   if((Get-BytesHash $baseBytes) -ne $entry.basePri){throw 'Unexpected base PRI'}
   $result=Update-PriStrings $baseBytes
  }else{
   $result=Convert-140Resource $bytes $entry.path
  }
  $newHash=Get-BytesHash $result
  if($newHash -eq $entry.patched){continue}
  Write-Host "$($entry.path)  $newHash"
  if($entry.basePri){
   $next.pri.PSObject.Properties[$entry.path].Value=$newHash
  }else{
   $record=$next.files | Where-Object path -eq $entry.path
   $record.patched=$newHash
  }
  $updates++
 }
 if($updates -and $Write){Write-Json $manifest $next}
 Write-Host "Changed outputs: $updates"
}finally{foreach($z in $script:Archives.Values){$z.Dispose()}}
