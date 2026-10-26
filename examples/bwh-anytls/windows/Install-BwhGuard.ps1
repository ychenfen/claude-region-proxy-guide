$ErrorActionPreference='Stop'
$allowNetworkChanges=$false
if(-not $allowNetworkChanges){throw 'Adapt and enable the PRIVATE template before installation.'}
$receipt=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'install-request.local.json') -Raw -Encoding UTF8|ConvertFrom-Json
$mode='Install'
$scriptPath=Join-Path $PSScriptRoot 'Manage-BwhGuard.ps1'
if(Test-Path -LiteralPath $receipt.StateRoot){
    $status=Get-Content -LiteralPath (Join-Path $receipt.StateRoot 'status.json') -Raw -Encoding UTF8|ConvertFrom-Json
    if($status.Phase -eq 'protected-and-tested'){
        $mode='Ensure'
        $scriptPath=Join-Path $receipt.StateRoot 'Manage-BwhGuard.ps1'
    } elseif($status.Phase -in @('restored','failed-and-restored','install-error')){
        $centralNow=[TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTimeOffset]::UtcNow,'Central Standard Time')
        $receipt.StateRoot=Join-Path $env:ProgramData ('BwhChainGuard-20261026-'+$centralNow.ToString('HHmmss'))
        $receipt.PreparedUtc=[DateTime]::UtcNow.ToString('o')
        $receipt|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $PSScriptRoot 'install-request.local.json') -Encoding UTF8
    } else {throw 'A guard operation is in progress or needs attention; refusing a concurrent installation.'}
}
$arguments='-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+$scriptPath+'" -Action '+$mode+' -StateRoot "'+$receipt.StateRoot+'" -ConfigRoot "'+$receipt.ConfigRoot+'" -UserSID "'+$receipt.UserSID+'"'
Start-Process -FilePath (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru|Select-Object Id,ProcessName
