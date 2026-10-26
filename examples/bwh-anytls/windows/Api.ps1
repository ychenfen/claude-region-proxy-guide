param([string]$Endpoint='/configs',[string]$Method='GET',[string]$Body='', [string]$ConfigRoot='')
$ErrorActionPreference='Stop'
$root=if($ConfigRoot){$ConfigRoot}else{Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'}
$raw=Get-Content -LiteralPath (Join-Path $root 'config.yaml') -Raw
$secret=[regex]::Match($raw,'(?m)^secret:\s*(.*?)\s*$').Groups[1].Value.Trim().Trim('"').Trim("'")
$client=[System.IO.Pipes.NamedPipeClientStream]::new('.','verge-mihomo',[System.IO.Pipes.PipeDirection]::InOut)
$client.Connect(4000)
try {
 $bytes=[Text.Encoding]::UTF8.GetBytes($Body)
 $request="$Method $Endpoint HTTP/1.1`r`nHost: localhost`r`nAuthorization: Bearer $secret`r`nConnection: close`r`nContent-Type: application/json`r`nContent-Length: $($bytes.Length)`r`n`r`n"
 $head=[Text.Encoding]::UTF8.GetBytes($request)
 $client.Write($head,0,$head.Length)
 if($bytes.Length){$client.Write($bytes,0,$bytes.Length)}
 $client.Flush()
 $memory=[IO.MemoryStream]::new();$client.CopyTo($memory);$responseBytes=$memory.ToArray()
 $ascii=[Text.Encoding]::ASCII.GetString($responseBytes);$headerEnd=$ascii.IndexOf("`r`n`r`n")
 $headers=$ascii.Substring(0,$headerEnd)
 if($headers -notmatch '^HTTP/1\.[01] 2\d\d'){throw ($headers -split "`r`n")[0]}
 $offset=$headerEnd+4
 if($headers -match '(?i)transfer-encoding:\s*chunked') {
   $decoded=[IO.MemoryStream]::new()
   while($offset -lt $responseBytes.Length){$end=$ascii.IndexOf("`r`n",$offset);$size=[Convert]::ToInt32(($ascii.Substring($offset,$end-$offset) -split ';')[0],16);if($size -eq 0){break};$offset=$end+2;$decoded.Write($responseBytes,$offset,$size);$offset+=$size+2}
   $payload=[Text.Encoding]::UTF8.GetString($decoded.ToArray())
 } else {$payload=[Text.Encoding]::UTF8.GetString($responseBytes,$offset,$responseBytes.Length-$offset)}
 if($payload.Trim()){ $payload | ConvertFrom-Json } else { [pscustomobject]@{Success=$true} }
} finally {$client.Dispose()}
