$ErrorActionPreference='Stop'
$allowNetworkChanges=$false
if(-not $allowNetworkChanges){throw 'Enable this recovery launcher only in the PRIVATE adapted copy.'}
$prefix='BwhChainGuard-20261026'
$receipt=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'install-request.local.json') -Raw -Encoding UTF8|ConvertFrom-Json
$requestedAt=(Get-Date).AddSeconds(-2)
Start-ScheduledTask -TaskName ($prefix+'-Restore')
$deadline=(Get-Date).AddSeconds(60)
$finished=$false
do{
    Start-Sleep -Milliseconds 500
    $task=Get-ScheduledTask -TaskName ($prefix+'-Restore')
    $info=Get-ScheduledTaskInfo -TaskName ($prefix+'-Restore')
    $status=Get-Content -LiteralPath (Join-Path $receipt.StateRoot 'status.json') -Raw -Encoding UTF8|ConvertFrom-Json
    $finished=($task.State -ne 'Running' -and $info.LastRunTime -ge $requestedAt -and $info.LastTaskResult -eq 0 -and $status.Phase -eq 'restored')
}while(-not $finished -and (Get-Date) -lt $deadline)
if(-not $finished){throw 'Firewall restore did not finish. Check the protected state directory.'}
try{& (Join-Path $PSScriptRoot 'Api.ps1') -Endpoint '/configs' -Method PATCH -Body '{"tun":{"enable":false}}' -ConfigRoot $receipt.ConfigRoot|Out-Null}catch{Write-Host 'Clash is unavailable; firewall recovery still completed.'}
$internet='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Set-ItemProperty -LiteralPath $internet -Name ProxyEnable -Value 0
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class BwhGuardInternetRefresh {
 [DllImport("wininet.dll",SetLastError=true)] public static extern bool InternetSetOption(IntPtr h,int option,IntPtr buffer,int length);
}
'@
[void][BwhGuardInternetRefresh]::InternetSetOption([IntPtr]::Zero,39,[IntPtr]::Zero,0)
[void][BwhGuardInternetRefresh]::InternetSetOption([IntPtr]::Zero,37,[IntPtr]::Zero,0)
Write-Host 'Firewall protection has been removed. TUN and the Windows user proxy are off for this session.' -ForegroundColor Yellow
Read-Host 'Press Enter to close'
