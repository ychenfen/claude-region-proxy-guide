# Writes only an ignored, private request; does not change firewall or proxy settings.
[CmdletBinding()]
param([string]$ConfigRoot=(Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'))
$ErrorActionPreference='Stop'
$request=Join-Path $PSScriptRoot 'install-request.local.json'
if(Test-Path -LiteralPath $request){throw 'Private request already exists; review it instead of overwriting it.'}
if(-not(Test-Path -LiteralPath (Join-Path $ConfigRoot 'clash-verge.yaml'))){throw 'Confirm the actual active Clash data directory.'}
$receipt=[ordered]@{
 StateRoot=(Join-Path $env:ProgramData ('BwhChainGuard-20261026-'+(Get-Date -Format 'HHmmss')))
 ConfigRoot=(Resolve-Path -LiteralPath $ConfigRoot).Path
 UserSID=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
 PreparedUtc=[DateTime]::UtcNow.ToString('o')
}
$receipt|ConvertTo-Json|Set-Content -LiteralPath $request -Encoding UTF8
Write-Host 'Prepared install-request.local.json locally. Keep it private; no network settings changed.'
