[CmdletBinding()]
param(
    [ValidateSet('Install','Ensure','Restore','RecoverTun')][string]$Action='Install',
    [Parameter(Mandatory=$true)][string]$StateRoot,
    [string]$ConfigRoot,
    [string]$UserSID
)
$ErrorActionPreference='Stop'
# Public template: edit only a PRIVATE copy after reviewing the README.
$allowNetworkChanges=$false
if(-not $allowNetworkChanges){throw 'Public template is disabled. Adapt a private copy before changing networking.'}
$prefix='BwhChainGuard-20261026'
$tun='FixedEgressTun'
$core='C:\Program Files\Clash Verge\verge-mihomo.exe'
$front='192.0.2.20'
$expected='203.0.113.10'
if($front -eq '192.0.2.20' -or $expected -eq '203.0.113.10'){throw 'Replace documentation endpoint addresses in the private copy first.'}
$winps=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$curl=Join-Path $env:WINDIR 'System32\curl.exe'
$utf8=[Text.UTF8Encoding]::new($true)
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$principal=[Security.Principal.WindowsPrincipal]::new($identity)
if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Normal Windows administrator/UAC authorization is required.'}
if($StateRoot -notmatch '^C:\\ProgramData\\BwhChainGuard-20261026-[0-9]{6}$'){throw 'Unexpected protected state directory.'}

function Save-Json($Value,[string]$Name){
    $path=Join-Path $StateRoot $Name
    [IO.File]::WriteAllText(($path+'.tmp'),($Value|ConvertTo-Json -Depth 12),$utf8)
    Move-Item -LiteralPath ($path+'.tmp') -Destination $path -Force
}
function Read-Json([string]$Name){Get-Content -LiteralPath (Join-Path $StateRoot $Name) -Raw -Encoding UTF8|ConvertFrom-Json}
function Set-Phase([string]$Phase,[string]$Detail=''){
    Save-Json ([ordered]@{Phase=$Phase;Detail=$Detail;Utc=[DateTime]::UtcNow.ToString('o');StateRoot=$StateRoot}) 'status.json'
}
function Api([string]$Endpoint='/configs',[string]$Method='GET',$Value=$null){
    $body=if($null -ne $Value){$Value|ConvertTo-Json -Depth 8 -Compress}else{''}
    & (Join-Path $StateRoot 'Api.ps1') -Endpoint $Endpoint -Method $Method -Body $body -ConfigRoot $script:ConfigRoot
}
function Set-Tun([bool]$Enabled){Api '/configs' 'PATCH' @{tun=@{enable=$Enabled}}|Out-Null}
function Probe([ValidateSet('proxy','tun','physical','ipv6')][string]$Kind){
    $arguments=@('-q','--silent','--show-error','--fail','--connect-timeout','3','--max-time','7')
    if($Kind -eq 'proxy'){
        $arguments+=@('--proxy','http://127.0.0.1:7897','--noproxy','__never_match__.invalid','https://claude.ai/cdn-cgi/trace')
    } elseif($Kind -eq 'ipv6'){
        $arguments+=@('-6','--noproxy','*','--resolve','one.one.one.one:443:[2606:4700:4700::1111]','https://one.one.one.one/cdn-cgi/trace')
    } else {
        $arguments+=@('-4','--noproxy','*','--resolve','one.one.one.one:443:1.1.1.1','https://one.one.one.one/cdn-cgi/trace')
        if($Kind -eq 'physical'){$arguments+=@('--interface',$script:state.PhysicalIPv4)}
    }
    $previousPreference=$ErrorActionPreference
    $ErrorActionPreference='Continue'
    try{$body=(& $curl @arguments 2>$null) -join "`n";$exitCode=$LASTEXITCODE}finally{$ErrorActionPreference=$previousPreference}
    $ip='';$country=''
    if($exitCode -eq 0){
        $ip=[regex]::Match($body,'(?m)^ip=([^\r\n]+)').Groups[1].Value
        $country=[regex]::Match($body,'(?m)^loc=([^\r\n]+)').Groups[1].Value
    }
    [pscustomobject]@{Kind=$Kind;ExitCode=$exitCode;IP=$ip;Country=$country;Utc=[DateTime]::UtcNow.ToString('o')}
}
function Assert-Positive($Result){if($Result.ExitCode -ne 0 -or $Result.IP -ne $expected -or $Result.Country -ne 'US'){throw ('Fixed exit verification failed: '+$Result.Kind)}}
function Wait-PositiveTun {
    $attempts=@()
    for($attempt=0;$attempt -lt 8;$attempt++){
        $probe=Probe 'tun'
        $attempts+=@($probe)
        if($probe.ExitCode -eq 0 -and $probe.IP -eq $expected -and $probe.Country -eq 'US'){
            Save-Json $attempts 'tun-restoration-attempts.json'
            return $probe
        }
        Start-Sleep -Seconds 2
    }
    Save-Json $attempts 'tun-restoration-attempts.json'
    throw 'TUN did not restore the fixed exit after bounded retries.'
}
function Assert-LiveChain {
    $configuration=Api
    $proxies=Api '/proxies'
    $global=$proxies.proxies.GLOBAL
    if($configuration.mode -ne 'global' -or -not $configuration.tun.enable -or -not $configuration.tun.'strict-route'){throw 'Global mode, TUN and strict-route must already be enabled.'}
    if($global.now -ne 'US_EXIT' -or @($global.all).Count -ne 1){throw 'The fixed GLOBAL exit changed.'}
    $owner=(Get-NetTCPConnection -LocalPort 7897 -State Listen|Select-Object -First 1).OwningProcess
    if(-not $owner -or (Get-Process -Id $owner).Path -ne $core){throw 'Unexpected primary proxy executable.'}
    if(-not(Get-NetTCPConnection -OwningProcess $owner -RemoteAddress $front -RemotePort 443 -State Established -ErrorAction SilentlyContinue)){throw 'No active BWH front connection.'}
}
function Register-GuardTask([string]$Suffix,[string]$Mode,$Trigger=$null){
    $arguments='-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+(Join-Path $StateRoot 'Manage-BwhGuard.ps1')+'" -Action '+$Mode+' -StateRoot "'+$StateRoot+'"'
    $parameters=@{
        TaskName=($prefix+'-'+$Suffix)
        Action=(New-ScheduledTaskAction -Execute $winps -Argument $arguments)
        Principal=(New-ScheduledTaskPrincipal -UserId SYSTEM -LogonType ServiceAccount -RunLevel Highest)
        Settings=(New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew)
        Force=$true
    }
    if($null -ne $Trigger){$parameters.Trigger=$Trigger}
    Register-ScheduledTask @parameters|Out-Null
}
function Disable-GuardTask([string]$Suffix){
    if(Get-ScheduledTask -TaskName ($prefix+'-'+$Suffix) -ErrorAction SilentlyContinue){Disable-ScheduledTask -TaskName ($prefix+'-'+$Suffix)|Out-Null}
}
function Get-InterfaceMap {
    $map=@{}
    foreach($filter in @(Get-NetFirewallInterfaceFilter -PolicyStore ActiveStore)){$map[[string]$filter.InstanceID]=@($filter.InterfaceAlias|ForEach-Object {[string]$_})}
    return $map
}
function Restrict-ExistingAllows {
    $rules=@(Get-NetFirewallRule -PolicyStore ActiveStore -Direction Outbound -Enabled True -Action Allow|Where-Object Group -ne $prefix)
    if(@($rules|Where-Object {[string]$_.PolicyStoreSourceType -ne 'Local'}).Count){throw 'Non-local/managed outbound allow rules require separate handling.'}
    $changes=@()
    $interfaceMap=Get-InterfaceMap
    foreach($rule in $rules){
        if(-not $interfaceMap.ContainsKey([string]$rule.InstanceID)){throw 'A firewall interface filter could not be matched to its rule.'}
        $interfaces=@($interfaceMap[[string]$rule.InstanceID])
        if($interfaces.Count -eq 1 -and $interfaces[0] -eq $tun){continue}
        $changes+=[pscustomobject]@{Name=$rule.Name;DisplayName=$rule.DisplayName;InterfaceAlias=$interfaces}
    }
    foreach($change in $changes){if($change.Name -notin @($script:state.Rules.Name)){$script:state.Rules=@($script:state.Rules)+@($change)}}
    Save-Json $script:state 'state.json'
    if($changes.Count){Set-NetFirewallRule -PolicyStore PersistentStore -Name @($changes.Name) -InterfaceAlias $tun|Out-Null}
}
function Assert-Policy {
    $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore)
    if(@($profiles|Where-Object {[string]$_.Enabled -ne 'True' -or [string]$_.DefaultOutboundAction -ne 'Block' -or @($_.DisabledInterfaceAliases|Where-Object {$_}).Count -gt 0}).Count){throw 'An effective firewall profile is not fully enabled with outbound Block.'}
    $unexpected=@()
    $interfaceMap=Get-InterfaceMap
    foreach($rule in @(Get-NetFirewallRule -PolicyStore ActiveStore -Direction Outbound -Enabled True -Action Allow|Where-Object Group -ne $prefix)){
        if(-not $interfaceMap.ContainsKey([string]$rule.InstanceID)){throw 'An effective firewall rule has no matching interface filter.'}
        $interfaces=@($interfaceMap[[string]$rule.InstanceID])
        if($interfaces.Count -ne 1 -or [string]$interfaces[0] -ne $tun){$unexpected+=$rule.Name}
    }
    if($unexpected.Count){throw ('Unrestricted outbound allow rules remain: '+$unexpected.Count)}
    $relay=Get-NetFirewallRule -PolicyStore ActiveStore -Name ($prefix+'-BWH')
    $address=$relay|Get-NetFirewallAddressFilter
    $ports=$relay|Get-NetFirewallPortFilter
    $application=$relay|Get-NetFirewallApplicationFilter
    if([string]$relay.Enabled -ne 'True' -or @($address.RemoteAddress).Count -ne 1 -or [string]$address.RemoteAddress -ne $front -or [string]$ports.RemotePort -ne '443' -or $application.Program -ne $core){throw 'The precise BWH exception changed.'}
}
function Restore-Policy {
    Disable-GuardTask 'Startup'
    Disable-GuardTask 'AutoRestore'
    Disable-GuardTask 'TunRescue'
    $errors=@();$conflicts=@()
    $interfaceMap=Get-InterfaceMap
    $restoreRules=@()
    foreach($ruleState in @($script:state.Rules)){
        try{
            if(-not $interfaceMap.ContainsKey([string]$ruleState.Name)){$conflicts+=$ruleState.Name;continue}
            $interfaces=@($interfaceMap[[string]$ruleState.Name])
            if($interfaces.Count -eq 1 -and [string]$interfaces[0] -eq $tun){
                $restoreRules+=@($ruleState)
            } elseif(($interfaces -join '|') -ne (@($ruleState.InterfaceAlias) -join '|')){$conflicts+=$ruleState.Name}
        }catch{$errors+=$ruleState.Name}
    }
    foreach($ruleGroup in @($restoreRules|Group-Object {$_.InterfaceAlias -join '|'})){
        try{Set-NetFirewallRule -PolicyStore PersistentStore -Name @($ruleGroup.Group.Name) -InterfaceAlias @($ruleGroup.Group[0].InterfaceAlias)|Out-Null}catch{$errors+=@($ruleGroup.Group.Name)}
    }
    Get-NetFirewallRule -PolicyStore PersistentStore -Group $prefix -ErrorAction SilentlyContinue|Disable-NetFirewallRule|Out-Null
    foreach($profile in @($script:state.Profiles)){
        try{Set-NetFirewallProfile -PolicyStore PersistentStore -Name $profile.Name -Enabled $profile.Enabled -DefaultOutboundAction $profile.DefaultOutboundAction -LogBlocked $profile.LogBlocked -LogMaxSizeKilobytes $profile.LogMaxSizeKilobytes|Out-Null}catch{$errors+=('Profile:'+ $profile.Name)}
    }
    Save-Json ([ordered]@{Utc=[DateTime]::UtcNow.ToString('o');Errors=$errors;ConcurrentConflicts=$conflicts}) 'restore-result.json'
    if($errors.Count){Set-Phase 'restore-error' ($errors -join ',');throw 'Some firewall properties could not be restored.'}
    Set-Phase 'restored' ('Restored only this guard changes; concurrent conflicts: '+$conflicts.Count)
    try{Set-Tun $true}catch{}
}

trap {
    $failure=$_.Exception.Message+' (line '+$_.InvocationInfo.ScriptLineNumber+')'
    if(Test-Path -LiteralPath $StateRoot){try{Set-Phase 'install-error' $failure}catch{}}
    exit 1
}

if($Action -ne 'Install'){
    $script:state=Read-Json 'state.json'
    $script:ConfigRoot=$script:state.ConfigRoot
    if($Action -eq 'Restore'){Restore-Policy;exit 0}
    if($Action -eq 'RecoverTun'){Set-Tun $true;Save-Json @{RecoveredUtc=[DateTime]::UtcNow.ToString('o')} 'tun-rescue.json';exit 0}
    if($Action -eq 'Ensure'){
        if((Read-Json 'status.json').Phase -ne 'protected-and-tested'){exit 0}
        try{
            Restrict-ExistingAllows
            Get-NetFirewallRule -PolicyStore PersistentStore -Group $prefix|Enable-NetFirewallRule|Out-Null
            Set-NetFirewallProfile -PolicyStore PersistentStore -Profile Domain,Private,Public -Enabled True -DefaultOutboundAction Block
            Assert-Policy
            Save-Json @{VerifiedUtc=[DateTime]::UtcNow.ToString('o');PolicyVerified=$true} 'startup-result.json'
        }catch{Save-Json @{Utc=[DateTime]::UtcNow.ToString('o');Error=$_.Exception.Message} 'startup-error.json';exit 1}
        exit 0
    }
}

if(Test-Path -LiteralPath $StateRoot){throw 'A new state directory is required; refusing to overwrite an existing backup.'}
if(-not(Test-Path -LiteralPath (Join-Path $ConfigRoot 'clash-verge.yaml'))){throw 'Current Clash configuration was not found.'}
if(-not $UserSID){throw 'Interactive user SID is required.'}
if(Get-Process -Name 'ToDesk*','AnyDesk*','RustDesk*','Sunlogin*','TeamViewer*' -ErrorAction SilentlyContinue){throw 'Remote-control software is active; local confirmation is required before a network interruption.'}
$physical=Get-NetIPAddress -AddressFamily IPv4|Where-Object {$_.InterfaceAlias -ne $tun -and $_.InterfaceAlias -notlike '*Loopback*' -and $_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'}|Where-Object {(Get-NetAdapter -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue).Status -eq 'Up'}|Select-Object -First 1
if(-not $physical){throw 'No active physical IPv4 adapter.'}
$nonLocal=@(Get-NetFirewallRule -PolicyStore ActiveStore -Direction Outbound -Enabled True -Action Allow|Where-Object {[string]$_.PolicyStoreSourceType -ne 'Local'})
if($nonLocal.Count){throw 'Managed firewall allow rules detected; no policy changes made.'}
if(@(Get-NetFirewallProfile -PolicyStore ActiveStore|Where-Object {@($_.DisabledInterfaceAliases|Where-Object {$_}).Count -gt 0}).Count){throw 'A network interface is exempt from Windows Firewall; no policy changes made.'}

New-Item -ItemType Directory -Path $StateRoot|Out-Null
$acl=[Security.AccessControl.DirectorySecurity]::new()
$acl.SetAccessRuleProtection($true,$false)
foreach($sid in @('S-1-5-18','S-1-5-32-544')){$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow'))}
$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($UserSID),'ReadAndExecute','ContainerInherit,ObjectInherit','None','Allow'))
$acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
Set-Acl -LiteralPath $StateRoot -AclObject $acl
Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $StateRoot 'Manage-BwhGuard.ps1')
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Api.ps1') -Destination (Join-Path $StateRoot 'Api.ps1')
Set-Phase 'backing-up'
& netsh.exe advfirewall export (Join-Path $StateRoot 'firewall-before.wfw')|Out-Null
if($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath (Join-Path $StateRoot 'firewall-before.wfw')).Length -lt 1000){throw 'Full firewall backup failed.'}
Get-NetFirewallRule -PolicyStore PersistentStore|Export-Clixml -LiteralPath (Join-Path $StateRoot 'firewall-rules-before.xml')
Get-NetRoute|Export-Clixml -LiteralPath (Join-Path $StateRoot 'routes-before.xml')
$profiles=@(Get-NetFirewallProfile -PolicyStore PersistentStore|ForEach-Object {[pscustomobject]@{Name=[string]$_.Name;Enabled=[string]$_.Enabled;DefaultOutboundAction=[string]$_.DefaultOutboundAction;LogBlocked=[string]$_.LogBlocked;LogMaxSizeKilobytes=$_.LogMaxSizeKilobytes}})
$lan=@(Get-NetRoute -InterfaceIndex $physical.InterfaceIndex -AddressFamily IPv4|Where-Object {$_.NextHop -eq '0.0.0.0' -and $_.DestinationPrefix -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -and $_.DestinationPrefix -notmatch '/32$'}|Select-Object -ExpandProperty DestinationPrefix -Unique)
$script:state=[pscustomobject]@{InstalledUtc=[DateTime]::UtcNow.ToString('o');ConfigRoot=$ConfigRoot;UserSID=$UserSID;PhysicalIPv4=$physical.IPAddress;PhysicalInterface=$physical.InterfaceAlias;LAN=$lan;Profiles=$profiles;Rules=@();Front=$front;FrontPort=443;ExpectedExit=$expected;Tun=$tun}
$script:ConfigRoot=$ConfigRoot
Save-Json $script:state 'state.json'
Assert-LiveChain
$baseline=Probe 'proxy';Assert-Positive $baseline;Save-Json $baseline 'baseline.json'

Register-GuardTask 'Restore' 'Restore'
$scheduler=New-Object -ComObject 'Schedule.Service'
$scheduler.Connect()
$restoreTask=$scheduler.GetFolder('\').GetTask($prefix+'-Restore')
$restoreTask.SetSecurityDescriptor(('D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;'+$UserSID+')'),0)
Start-ScheduledTask -TaskName ($prefix+'-Restore')
$deadline=(Get-Date).AddSeconds(30)
do{Start-Sleep -Milliseconds 500;$restoreInfo=Get-ScheduledTask -TaskName ($prefix+'-Restore')}while($restoreInfo.State -eq 'Running' -and (Get-Date) -lt $deadline)
if(-not(Test-Path -LiteralPath (Join-Path $StateRoot 'restore-result.json')) -or (Get-ScheduledTaskInfo -TaskName ($prefix+'-Restore')).LastTaskResult -ne 0){throw 'Independent scheduled restore did not pass its initial execution.'}
Register-GuardTask 'AutoRestore' 'Restore' (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(8))
Register-GuardTask 'TunRescue' 'RecoverTun' (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(4))
$result=[ordered]@{StartedUtc=[DateTime]::UtcNow.ToString('o');Baseline=$baseline;Passed=$false;TunRestored=$false}
try{
    Set-Phase 'applying'
    Get-NetFirewallRule -PolicyStore PersistentStore -Group $prefix -ErrorAction SilentlyContinue|Remove-NetFirewallRule|Out-Null
    $common=@{PolicyStore='PersistentStore';Group=$prefix;Enabled='True';Profile='Any';Direction='Outbound';Action='Allow'}
    New-NetFirewallRule @common -Name ($prefix+'-BWH') -DisplayName 'BWH Chain Guard - Mihomo to BWH TCP 443 only' -Program $core -Protocol TCP -RemoteAddress $front -RemotePort 443|Out-Null
    New-NetFirewallRule @common -Name ($prefix+'-TUN') -DisplayName 'BWH Chain Guard - applications through fixed TUN' -InterfaceAlias $tun|Out-Null
    $svchost=Join-Path $env:WINDIR 'System32\svchost.exe'
    New-NetFirewallRule @common -Name ($prefix+'-DHCP4') -DisplayName 'BWH Chain Guard - local DHCPv4 only' -Program $svchost -Service Dhcp -Protocol UDP -LocalPort 68 -RemotePort 67 -RemoteAddress LocalSubnet,255.255.255.255|Out-Null
    New-NetFirewallRule @common -Name ($prefix+'-DHCP6') -DisplayName 'BWH Chain Guard - local DHCPv6 only' -Program $svchost -Service Dhcp -Protocol UDP -LocalPort 546 -RemotePort 547 -RemoteAddress 'fe80::/10','ff02::1:2'|Out-Null
    New-NetFirewallRule @common -Name ($prefix+'-NDP') -DisplayName 'BWH Chain Guard - IPv6 local neighbor discovery only' -Protocol ICMPv6 -IcmpType 133,135,136 -RemoteAddress 'fe80::/10','ff02::/16'|Out-Null
    if($lan.Count){
        foreach($protocol in @('TCP','UDP')){New-NetFirewallRule @common -Name ($prefix+'-LAN-'+$protocol) -DisplayName ('BWH Chain Guard - connected LAN '+$protocol+' excluding DNS') -Protocol $protocol -RemoteAddress $lan -RemotePort '1-52','54-852','854-65535'|Out-Null}
        New-NetFirewallRule @common -Name ($prefix+'-LAN-ICMP4') -DisplayName 'BWH Chain Guard - connected LAN ping only' -Protocol ICMPv4 -RemoteAddress $lan|Out-Null
    }
    Restrict-ExistingAllows
    Set-NetFirewallProfile -PolicyStore PersistentStore -Profile Domain,Private,Public -Enabled True -DefaultOutboundAction Block -LogBlocked True -LogMaxSizeKilobytes 16384
    Assert-Policy
    $result.ProtectedProxy=Probe 'proxy';Assert-Positive $result.ProtectedProxy
    $result.ProtectedTun=Probe 'tun';Assert-Positive $result.ProtectedTun
    $result.PhysicalBypass=Probe 'physical'
    if($result.PhysicalBypass.ExitCode -eq 0){throw 'A physical-interface bypass succeeded.'}
    $dns=@(Resolve-DnsName -Name o-o.myaddr.l.google.com -Type TXT -DnsOnly -QuickTimeout -ErrorAction Stop|Where-Object Type -eq TXT|ForEach-Object {$_.Strings})
    $result.DnsResponses=$dns
    Set-Phase 'testing-tun-off' 'Independent recovery is armed; this test restores TUN in finally.'
    try{
        Set-Tun $false
        if((Api).tun.enable){throw 'Could not disable TUN for the negative control.'}
        $result.TunOffIPv4=Probe 'tun'
        $result.TunOffIPv6=Probe 'ipv6'
        $result.TunOffExplicitProxy=Probe 'proxy'
        if($result.TunOffIPv4.ExitCode -eq 0 -or $result.TunOffIPv6.ExitCode -eq 0){throw 'A public direct connection succeeded while TUN was off.'}
        Assert-Positive $result.TunOffExplicitProxy
    }finally{
        Set-Tun $true
        $result.TunRestored=[bool](Api).tun.enable
    }
    if(-not $result.TunRestored){throw 'TUN restoration did not verify.'}
    $result.After=Wait-PositiveTun;Assert-Positive $result.After
    Assert-LiveChain
    Assert-Policy
    Register-GuardTask 'Startup' 'Ensure' (New-ScheduledTaskTrigger -AtStartup)
    $result.RestrictedExistingAllowRules=@($script:state.Rules).Count
    $result.Passed=$true
    $result.EndedUtc=[DateTime]::UtcNow.ToString('o')
    Save-Json $result 'test-result.json'
    Set-Phase 'protected-and-tested' 'Persistent outbound Block; exact BWH exception; TUN-off IPv4/IPv6 controls failed; fixed proxy and restored TUN passed.'
    Disable-GuardTask 'AutoRestore'
    Disable-GuardTask 'TunRescue'
}catch{
    $failure=$_.Exception.Message+' (line '+$_.InvocationInfo.ScriptLineNumber+')'
    $result.Error=$failure
    $result.EndedUtc=[DateTime]::UtcNow.ToString('o')
    Save-Json $result 'test-result.json'
    try{Set-Tun $true;Restore-Policy;Set-Phase 'failed-and-restored' $failure}catch{Set-Phase 'failed-restore-needs-attention' ($failure+'; '+$_.Exception.Message)}
    exit 1
}
