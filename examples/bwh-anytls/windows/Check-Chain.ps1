# Read-only diagnostics; does not write config, change networking, or print credentials.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$FrontIPv4,
 [Parameter(Mandatory=$true)][string]$ExpectedExitIPv4,
 [string]$ExitName='US_EXIT',
 [string]$CorePath='C:\Program Files\Clash Verge\verge-mihomo.exe',
 [string]$ConfigRoot=(Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev')
)
$ErrorActionPreference='Stop'
foreach($address in @($FrontIPv4,$ExpectedExitIPv4)){
 $parsed=[Net.IPAddress]::Parse($address)
 if($parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork){throw 'IPv4 literals are required.'}
}
$config=& (Join-Path $PSScriptRoot 'Api.ps1') -ConfigRoot $ConfigRoot
$proxies=& (Join-Path $PSScriptRoot 'Api.ps1') -Endpoint '/proxies' -ConfigRoot $ConfigRoot
$group=$proxies.proxies.GLOBAL
if($config.mode -ne 'global' -or -not $config.tun.enable -or -not $config.tun.'strict-route'){throw 'Global / TUN / strict-route mismatch.'}
if($group.now -ne $ExitName -or @($group.all).Count -ne 1){throw 'GLOBAL is not the expected single exit.'}
$owner=(Get-NetTCPConnection -LocalPort 7897 -State Listen|Select-Object -First 1).OwningProcess
if(-not $owner -or (Get-Process -Id $owner).Path -ne $CorePath){throw 'Unexpected core executable.'}
if(-not(Get-NetTCPConnection -OwningProcess $owner -RemoteAddress $FrontIPv4 -RemotePort 443 -State Established -ErrorAction SilentlyContinue)){throw 'No active expected VPS TCP 443 connection.'}
$body=(& curl.exe -q --silent --show-error --fail --connect-timeout 5 --max-time 15 --proxy 'http://127.0.0.1:7897' --noproxy '__never_match__.invalid' 'https://claude.ai/cdn-cgi/trace') -join "`n"
if($LASTEXITCODE -ne 0){throw 'Anonymous proxy probe failed.'}
$ip=[regex]::Match($body,'(?m)^ip=([^\r\n]+)').Groups[1].Value
$country=[regex]::Match($body,'(?m)^loc=([^\r\n]+)').Groups[1].Value
if($ip -ne $ExpectedExitIPv4 -or $country -ne 'US'){throw 'Expected fixed US exit did not match.'}
Write-Host 'PASS: runtime GLOBAL, TUN, core-to-VPS TCP and anonymous fixed-US-exit probe.'
Write-Host 'This does not verify account status, source regeneration, browser leaks, or firewall policy.'
