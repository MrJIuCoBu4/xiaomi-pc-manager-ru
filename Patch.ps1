[CmdletBinding()]
param(
 [ValidateSet('Status','Install','Restore','Recover')][string]$Action='Status',
 [string]$TargetPath=(Join-Path $env:ProgramFiles 'MI\XiaomiPCManager\5.8.1.130'),
 [switch]$CameraFix,[switch]$NoOSD,[switch]$RestartOSD
)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$script:Package=Join-Path $PSScriptRoot 'patches'
$script:Root=[IO.Path]::GetFullPath($TargetPath).TrimEnd('\')
$script:Catalog=Get-Content -LiteralPath (Join-Path $script:Package 'catalog.json') -Raw|ConvertFrom-Json
if($script:Catalog.schema -notin @(1,2)){throw 'Unsupported patch catalog schema'}
$script:Archives=@{}

function Get-BytesHash([byte[]]$Bytes){
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','')}finally{$sha.Dispose()}
}
function Get-PathHash([string]$Path){if([IO.Directory]::Exists($Path)){throw 'Expected a file, found directory'};if(-not [IO.File]::Exists($Path)){return 'ABSENT'};return Get-BytesHash ([IO.File]::ReadAllBytes($Path))}
function Read-PathBytes([string]$Path){if((Get-PathHash $Path) -eq 'ABSENT'){return ,[byte[]]@()};return ,[IO.File]::ReadAllBytes($Path)}
function Get-SafePath([string]$Base,[string]$Name){
 if([IO.Path]::IsPathRooted($Name) -or $Name.Contains(':') -or ($Name -split '[/\\]') -contains '..'){throw 'Unsafe relative path'}
 $baseFull=[IO.Path]::GetFullPath($Base).TrimEnd('\');$path=[IO.Path]::GetFullPath((Join-Path $baseFull $Name))
 if(-not $path.StartsWith($baseFull+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Path escapes target'}
 $cursor=$path
 while($cursor -and $cursor.Length -ge $baseFull.Length){
  if(Test-Path -LiteralPath $cursor){if(((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "Reparse path rejected: $cursor"}}
  $cursor=[IO.Path]::GetDirectoryName($cursor)
 }
 return $path
}
function Get-StatePath([string]$Name){return Get-SafePath $script:Root ('.xiaomi-pc-manager-ru/'+$Name)}
function Write-AtomicBytes([string]$Path,[byte[]]$Bytes){
 $dir=[IO.Path]::GetDirectoryName($Path);[IO.Directory]::CreateDirectory($dir)|Out-Null
 $temp=Join-Path $dir ('.ru-'+[guid]::NewGuid().ToString('N')+'.tmp')
 try{
  $stream=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  try{$stream.Write($Bytes,0,$Bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
  if([IO.File]::Exists($Path)){[IO.File]::Replace($temp,$Path,[System.Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$Path)}
 }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function Write-Json([string]$Path,$Value){Write-AtomicBytes $Path ([Text.UTF8Encoding]::new($false).GetBytes(($Value|ConvertTo-Json -Depth 20)))}
function Write-FileState([string]$Path,[string]$Hash,[byte[]]$Bytes){
 if($Hash -eq 'ABSENT'){if($Bytes.Length -ne 0){throw 'Invalid absent file state'};[IO.File]::Delete($Path)}else{if((Get-BytesHash $Bytes) -ne $Hash){throw 'File state checksum mismatch'};Write-AtomicBytes $Path $Bytes}
}
function Convert-State($Value){
 $files=@{}
 if($Value){if($Value.schema -notin @(1,2)){throw 'Unknown state schema'};if($Value.files -is [Collections.IDictionary]){foreach($key in $Value.files.Keys){$files[$key]=$Value.files[$key]}}else{foreach($p in $Value.files.PSObject.Properties){$files[$p.Name]=$p.Value}}}
 return @{schema=2;files=$files}
}
function Read-State{
 $path=Get-StatePath 'state.json'
 if(Test-Path -LiteralPath $path){return Convert-State (Get-Content -LiteralPath $path -Raw|ConvertFrom-Json)}
 return Convert-State $null
}
function Get-BackupPath([string]$Hash){if($Hash -notmatch '^[A-F0-9]{64}$'){throw 'Invalid backup hash'};return Get-StatePath ('backups/'+$Hash+'.bin')}
function Read-Backup([string]$Hash){
 if($Hash -eq 'ABSENT'){return ,[byte[]]@()}
 $bytes=[IO.File]::ReadAllBytes((Get-BackupPath $Hash));if((Get-BytesHash $bytes) -ne $Hash){throw 'Backup checksum mismatch'};return ,$bytes
}
function Save-Backup([string]$Hash,[byte[]]$Bytes){
 if($Hash -eq 'ABSENT'){if($Bytes.Length -ne 0){throw 'Invalid absent backup'};return}
 $path=Get-BackupPath $Hash
 if(Test-Path -LiteralPath $path){$null=Read-Backup $Hash}else{if((Get-BytesHash $Bytes) -ne $Hash){throw 'Invalid backup source'};Write-AtomicBytes $path $Bytes}
}
function Apply-Delta([byte[]]$Source,[byte[]]$Delta,[long]$Size){
 if($Size -lt 0 -or $Size -gt 128MB -or $Delta.Length -lt 7 -or [Text.Encoding]::ASCII.GetString($Delta,0,6) -ne "XPRD1`0"){throw 'Invalid delta'}
 $inputStream=[IO.MemoryStream]::new($Delta,$false);$reader=[IO.BinaryReader]::new($inputStream);$output=[IO.MemoryStream]::new();$inputStream.Position=6
 try{
  while($inputStream.Position -lt $inputStream.Length){
   $op=$reader.ReadByte()
   if($op -eq 69){if($inputStream.Position -ne $inputStream.Length -or $output.Length -ne $Size){throw 'Invalid delta ending'};return ,$output.ToArray()}
   if($op -eq 67){
    $offset=$reader.ReadUInt64();$length=$reader.ReadUInt64()
    if($offset -gt $Source.LongLength -or $length -gt ($Source.LongLength-$offset) -or $length -gt ($Size-$output.Length)){throw 'Delta copy bounds exceeded'}
    $output.Write($Source,[int]$offset,[int]$length)
   }elseif($op -eq 65){
    $length=$reader.ReadUInt64()
    if($length -gt ($inputStream.Length-$inputStream.Position) -or $length -gt ($Size-$output.Length)){throw 'Delta insert bounds exceeded'}
    $data=$reader.ReadBytes([int]$length);$output.Write($data,0,$data.Length)
   }else{throw 'Unknown delta opcode'}
  }
  throw 'Missing delta ending'
 }finally{$reader.Dispose();$inputStream.Dispose();$output.Dispose()}
}
function Read-Delta($Variant){
 $name=$Variant.archive;if(-not $name){$name=$script:Catalog.archive}
 $expected=$null
 if($name -eq $script:Catalog.archive){$expected=$script:Catalog.archiveSHA256}else{$property=$script:Catalog.supplementalArchives.PSObject.Properties[$name];if($property){$expected=$property.Value}}
 if(-not $expected){throw 'Undeclared patch archive'}
 if(-not $script:Archives.ContainsKey($name)){
  $path=Get-SafePath $script:Package $name
  if((Get-PathHash $path) -ne $expected){throw "Patch archive checksum mismatch: $name"}
  $zip=[IO.Compression.ZipFile]::OpenRead($path);$seen=@{}
  foreach($entry in $zip.Entries){if($seen.ContainsKey($entry.FullName)){$zip.Dispose();throw 'Duplicate ZIP entry'};$seen[$entry.FullName]=$true}
  $script:Archives[$name]=$zip
 }
 $entry=$script:Archives[$name].GetEntry($Variant.entry)
 if(-not $entry -or $entry.Length -gt 128MB){throw 'Missing or oversized delta entry'}
 $stream=$entry.Open();$memory=[IO.MemoryStream]::new()
 try{$stream.CopyTo($memory);$bytes=$memory.ToArray()}finally{$stream.Dispose();$memory.Dispose()}
 if((Get-BytesHash $bytes) -ne $Variant.sha256){throw 'Delta checksum mismatch'}
 return ,$bytes
}
function Update-PriStrings([byte[]]$Source){
 # Two final data sections: original mixed strings, then the 1.9 UTF-8 translations.
 $dict=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
 foreach($row in (Import-Csv -LiteralPath (Join-Path $script:Package '../translations/native.csv') -Encoding UTF8)){
  if($row.Status -eq 'Translated'){$dict[$row.Chinese.Trim()]=$row.Russian}
 }
 $dict['小米电脑管家']='XiaomiPcManager'
 $dict['投屏']='Трансляция'
 $dict['融合设备中心']='Центр устройств'
 $dict['找不到设备？']='Не нашли устройство?'
 $dict['附近暂无可用设备']='Рядом нет доступных устройств'
 $dict['若发现不到设备，请确认电视与本机在同一 Wi-Fi']='ТВ и ПК должны быть в одной сети Wi-Fi'
 $count=[BitConverter]::ToUInt16($Source,24)
 $toc=32+32*($count-2)
 $pos=32+32*$count+[BitConverter]::ToInt32($Source,$toc+24)
 $out=[IO.MemoryStream]::new()
 $out.Write($Source,0,$pos)
 foreach($index in 0,1){
  $entry=$toc+32*$index
  $old=32+32*$count+[BitConverter]::ToInt32($Source,$entry+24)
  if([Text.Encoding]::ASCII.GetString($Source,$old,14) -ne '[mrm_dataitem]'){throw 'Unexpected PRI section'}
  $small=[BitConverter]::ToUInt16($Source,$old+36)
  $large=[BitConverter]::ToUInt16($Source,$old+38)
  $header=44+4*$small+8*$large
  $sec=[IO.MemoryStream]::new()
  $sec.Write($Source,$old,$header)
  for($i=0;$i -lt $small+$large;$i++){
   $n=44+4*$i
   if($i -lt $small){
    $offset=[BitConverter]::ToUInt16($Source,$old+$n)
    $size=[BitConverter]::ToUInt16($Source,$old+$n+2)
   }else{
    $n+=4*($i-$small)
    $offset=[BitConverter]::ToInt32($Source,$old+$n)
    $size=[BitConverter]::ToInt32($Source,$old+$n+4)
   }
   $start=$old+$header+$offset
   $raw=[byte[]]::new($size)
   [Array]::Copy($Source,$start,$raw,0,$size)
   $enc=[Text.Encoding]::UTF8
   if(!$index -and $size%2 -eq 0 -and $size -ge 2 -and !$raw[-2]){$enc=[Text.Encoding]::Unicode}
   $key=$enc.GetString($raw).TrimEnd([char]0).Trim()
   if(!$index -and $dict.ContainsKey($key)){$raw=$enc.GetBytes($dict[$key]+[char]0)}
   if($index -and $key -eq 'Xiaomi PC Manager'){$raw=$enc.GetBytes('XiaomiPcManager'+[char]0)}
   $rel=$sec.Position-$header
   if($i -lt $small){
    [BitConverter]::GetBytes([uint16]$rel).CopyTo($sec.GetBuffer(),$n)
    [BitConverter]::GetBytes([uint16]$raw.Length).CopyTo($sec.GetBuffer(),$n+2)
   }else{
    [BitConverter]::GetBytes([int]$rel).CopyTo($sec.GetBuffer(),$n)
    [BitConverter]::GetBytes([int]$raw.Length).CopyTo($sec.GetBuffer(),$n+4)
   }
   $sec.Write($raw,0,$raw.Length)
   while($sec.Position%4){$sec.WriteByte(0)}
  }
  [BitConverter]::GetBytes([int]($sec.Length-$header)).CopyTo($sec.GetBuffer(),40)
  while($sec.Position%8){$sec.WriteByte(0)}
  $len=[int]$sec.Length+8
  [BitConverter]::GetBytes($len).CopyTo($sec.GetBuffer(),24)
  $sec.Write($Source,($old+[BitConverter]::ToInt32($Source,$old+24)-8),4)
  $sec.Write([BitConverter]::GetBytes($len),0,4)
  [BitConverter]::GetBytes([int]($out.Position-32-32*$count)).CopyTo($out.GetBuffer(),$entry+24)
  [BitConverter]::GetBytes($len).CopyTo($out.GetBuffer(),$entry+28)
  $sec.WriteTo($out)
  $sec.Dispose()
 }
 $out.Write($Source,($Source.Length-16),16)
 $total=[BitConverter]::GetBytes([int]$out.Length)
 $total.CopyTo($out.GetBuffer(),12)
 $total.CopyTo($out.GetBuffer(),[int]$out.Length-12)
 return ,$out.ToArray()
}
function Convert-140Resource([byte[]]$Source,[string]$Name){
 if($Name -eq 'PcControlCenter.dll'){
  $copy=$Source.Clone()
  if([BitConverter]::ToInt32($copy,0x2E373) -ne 64 -or $copy[0x2E597] -ne 0x2A){throw 'Camera branch mismatch'}
  $copy[0x2E373]=216
  $copy[0x2E374]=1
  return ,$copy
 }
 $utf=[Text.UTF8Encoding]::new($false,$true)
 $s=$utf.GetString($Source)
 if($Name.EndsWith('.html')){
  $s=$s.Replace('lang="zh-CN"','lang="ru"').Replace('<title>AI搜索</title>','<title>Поиск с ИИ</title>').Replace('<title>小米电脑管家</title>','<title>Xiaomi PC Manager</title>')
 }else{
  $labels=Get-Content -LiteralPath (Join-Path $script:Package '../translations/search-140.json') -Encoding UTF8 -Raw|ConvertFrom-Json
  foreach($pair in ($labels.PSObject.Properties | Sort-Object { $_.Name.Length } -Descending)){
   if($Name.EndsWith('.xml')){
    $s=$s.Replace('text="'+$pair.Name+'"','text="'+$pair.Value+'"')
   }else{
    foreach($q in @('"',"'","``")){
     $s=$s.Replace($q+$pair.Name+$q,$q+$pair.Value+$q)
    }
   }
  }
  # Keep the action identifier used by the native file monitor.
  $s=$s.Replace('.Del="Удалить"','.Del="删除"')
 }
 return ,$utf.GetBytes($s)
}
$script:Catalog.release='2.0'
$overlay=Get-Content -LiteralPath (Join-Path $script:Package '140.json') -Raw|ConvertFrom-Json
$camera140=$overlay.files | Where-Object component -eq 'camera'
$currentHash=Get-PathHash (Get-SafePath $script:Root $camera140.path)
if($currentHash -in @($camera140.original,$camera140.patched)){
 $script:Catalog.appVersion='5.8.1.140'
 $script:Catalog.guards=$overlay.guards
 $script:Catalog.files=@($script:Catalog.files | Where-Object component -ne 'camera') + $overlay.files
 foreach($item in $script:Catalog.files){
  $sum=$overlay.pri.PSObject.Properties[$item.path]
  if($sum){
   $item | Add-Member -NotePropertyName basePri -NotePropertyValue $item.patched
   $item.patched=$sum.Value
  }
 }
}
function Assert-Version{
 $camera=$script:Catalog.files|Where-Object component -eq 'camera'
 $hash=Get-PathHash (Get-SafePath $script:Root $camera.path)
 if($hash -ne $camera.original -and $hash -ne $camera.patched){throw 'Unknown Xiaomi version/camera DLL. No files replaced.'}
 foreach($guard in $script:Catalog.guards){if((Get-PathHash (Get-SafePath $script:Root $guard.path)) -ne $guard.sha256){throw "Unknown component version: $($guard.path). No files replaced."}}
}
function Invoke-Commit($Plans,$OldState,$NewState){
 foreach($plan in $Plans){Save-Backup $plan.before $plan.BeforeBytes}
 $journal=@{schema=2;plans=@($Plans|ForEach-Object {@{path=$_.path;before=$_.before;after=$_.after}});old=$OldState;new=$NewState}
 Write-Json (Get-StatePath 'pending.json') $journal
 $written=[Collections.Generic.List[object]]::new()
 try{
  foreach($plan in $Plans){
   $path=Get-SafePath $script:Root $plan.path
   if((Get-PathHash $path) -ne $plan.before){throw 'File changed after preflight'}
   $written.Add($plan)
   Write-FileState $path $plan.after $plan.AfterBytes
   if((Get-PathHash $path) -ne $plan.after){throw 'Post-write checksum mismatch'}
  }
  Write-Json (Get-StatePath 'state.json') $NewState
  [IO.File]::Delete((Get-StatePath 'pending.json'))
 }catch{
  $reason=$_.Exception.Message;$failures=[Collections.Generic.List[string]]::new()
  for($i=$written.Count-1;$i -ge 0;$i--){
   $plan=$written[$i]
   try{
    $path=Get-SafePath $script:Root $plan.path;$current=Get-PathHash $path
    if($current -ne $plan.before -and $current -ne $plan.after){throw 'Concurrent modification detected'}
    if($current -ne $plan.before){Write-FileState $path $plan.before (Read-Backup $plan.before)}
   }catch{$failures.Add($plan.path)}
  }
  if($failures.Count){throw ('Rollback incomplete. Keep backups and run Recover: '+($failures -join ', '))}
  Write-Json (Get-StatePath 'state.json') $OldState;[IO.File]::Delete((Get-StatePath 'pending.json'))
  throw "Operation failed; previous state restored: $reason"
 }
}
function Install-Patch{
 Assert-Version
 $old=Read-State;$new=Convert-State ($old|ConvertTo-Json -Depth 20|ConvertFrom-Json);$plans=[Collections.Generic.List[object]]::new()
 foreach($file in $script:Catalog.files){
  if(($file.component -eq 'camera' -and -not $CameraFix) -or ($file.component -eq 'osd' -and $NoOSD)){continue}
  $path=Get-SafePath $script:Root $file.path;$hash=Get-PathHash $path;$before=Read-PathBytes $path
  if($hash -eq $file.patched){continue}
  if($old.files.ContainsKey($file.path) -and $old.files[$file.path].after -ne $hash){throw 'Tracked file changed externally'}
  if($file.basePri -and $hash -eq $file.basePri){$after=$before}
  elseif($file.transform -eq 'ru140'){
   if($hash -ne $file.original){throw "Unknown file/version: $($file.path)"}
   $after=Convert-140Resource $before $file.path
  }else{
   $variant=$file.variants|Where-Object source -eq $hash|Select-Object -First 1
   if(-not $variant){throw "Unknown file/version: $($file.path)"}
   $after=Apply-Delta $before (Read-Delta $variant) $file.size
  }
  if($file.basePri){
   if((Get-BytesHash $after) -ne $file.basePri){throw "Base PRI checksum mismatch"}
   $after=Update-PriStrings $after
  }
  if((Get-BytesHash $after) -ne $file.patched){throw 'Patched checksum mismatch'}
  $plans.Add(@{path=$file.path;before=$hash;after=$file.patched;BeforeBytes=$before;AfterBytes=$after})
  if(-not $new.files.ContainsKey($file.path)){$new.files[$file.path]=@{original=$hash;after=$file.patched}}else{$new.files[$file.path].after=$file.patched}
 }
 if($plans.Count){Invoke-Commit $plans $old $new}
 return $plans.Count
}
function Restore-Patch{
 Assert-Version
 $old=Read-State;$plans=[Collections.Generic.List[object]]::new()
 foreach($name in $old.files.Keys){
  $record=$old.files[$name];$path=Get-SafePath $script:Root $name;$hash=Get-PathHash $path;$before=Read-PathBytes $path;$after=Read-Backup $record.original
  if($hash -eq $record.original){continue}
  if($hash -ne $record.after){throw "File changed since installation: $name. Restore blocked."}
  $plans.Add(@{path=$name;before=$hash;after=$record.original;BeforeBytes=$before;AfterBytes=$after})
 }
 if($plans.Count){Invoke-Commit $plans $old (Convert-State $null)}elseif($old.files.Count){Write-Json (Get-StatePath 'state.json') (Convert-State $null)}
 return $plans.Count
}
function Recover-Patch{
 $path=Get-StatePath 'pending.json';if(-not (Test-Path -LiteralPath $path)){return 0}
 $journal=Get-Content -LiteralPath $path -Raw|ConvertFrom-Json;if($journal.schema -notin @(1,2)){throw 'Unknown recovery journal'}
 foreach($plan in $journal.plans){$hash=Get-PathHash (Get-SafePath $script:Root $plan.path);if($hash -ne $plan.before -and $hash -ne $plan.after){throw 'Recovery blocked: unknown file'};$null=Read-Backup $plan.before}
 foreach($plan in @($journal.plans)){$target=Get-SafePath $script:Root $plan.path;if((Get-PathHash $target) -ne $plan.before){Write-FileState $target $plan.before (Read-Backup $plan.before)}}
 Write-Json (Get-StatePath 'state.json') (Convert-State $journal.old);[IO.File]::Delete($path);return @($journal.plans).Count
}
function Show-Status{
 $counts=@{};$state=Read-State
 foreach($file in $script:Catalog.files){
  $path=Get-SafePath $script:Root $file.path;$hash=Get-PathHash $path
  $status='UNKNOWN'
  if($hash -eq $file.patched){$status='PATCHED'}elseif($hash -eq $file.original){$status='ORIGINAL'}elseif($file.basePri -eq $hash){$status='KNOWN_PREVIOUS'}elseif(@($file.variants|Where-Object source -eq $hash).Count){$status='KNOWN_PREVIOUS'}
  if(-not $counts.ContainsKey($status)){$counts[$status]=0};$counts[$status]++
  if($status -eq 'UNKNOWN'){Write-Host "UNKNOWN: $($file.path)"}
 }
 Write-Host "Xiaomi PC Manager $($script:Catalog.appVersion) / RU $($script:Catalog.release)"
 foreach($key in $counts.Keys){Write-Host "${key}: $($counts[$key])"}
 Write-Host "Tracked backups: $($state.files.Count). Pending recovery: $(Test-Path -LiteralPath (Get-StatePath 'pending.json'))"
}
function Invoke-Patch{
 $lock=$null;$restart=$false
 try{
  if(-not (Test-Path -LiteralPath $script:Root -PathType Container)){throw 'Application directory not found'}
  if($Action -eq 'Status'){Show-Status;return}
  $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
  if(-not ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Open PowerShell as administrator.'}
  $stateDir=Get-SafePath $script:Root '.xiaomi-pc-manager-ru';[IO.Directory]::CreateDirectory($stateDir)|Out-Null
  $lock=[IO.File]::Open((Get-StatePath 'transaction.lock'),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  if($Action -ne 'Recover' -and (Test-Path -LiteralPath (Get-StatePath 'pending.json'))){throw 'Interrupted operation found. Run -Action Recover first.'}
  if(Get-Process -Name XiaomiPcManager -ErrorAction SilentlyContinue){throw 'Exit Xiaomi PC Manager through its tray menu first.'}
  if(Get-Process -Name PcClipboard -ErrorAction SilentlyContinue){throw 'Exit PcClipboard through its tray menu (Exit / Chinese: tui chu) first. Closing its window may only hide it.'}
  $osd=@(Get-Process -Name OSDUtility -ErrorAction SilentlyContinue)
  if($osd.Count -and -not ($Action -eq 'Install' -and $NoOSD)){
   foreach($p in $osd){if($p.Path -ne (Join-Path $script:Root 'OSDUtility.exe')){throw 'OSD process path is unexpected'}}
   if(-not $RestartOSD){throw 'OSD is running. Use -RestartOSD to restart only this helper.'}
   $restart=$true;$osd|Stop-Process -ErrorAction Stop;foreach($p in $osd){$p.WaitForExit(5000)|Out-Null}
  }
  if($Action -eq 'Install'){$count=Install-Patch}elseif($Action -eq 'Restore'){$count=Restore-Patch}else{$count=Recover-Patch}
  Write-Host "${Action}_OK: $count file(s). Start Xiaomi PC Manager normally."
 }finally{
  foreach($zip in $script:Archives.Values){$zip.Dispose()};$script:Archives=@{}
  if($lock){$lock.Dispose();[IO.File]::Delete((Get-StatePath 'transaction.lock'))}
  if($restart){Start-Process -FilePath (Join-Path $script:Root 'OSDUtility.exe') -WorkingDirectory $script:Root -WindowStyle Hidden|Out-Null}
 }
}
if($MyInvocation.InvocationName -ne '.'){
 try{Invoke-Patch}catch{Write-Host ('FAILED: '+$_.Exception.Message) -ForegroundColor Red;exit 1}
}

