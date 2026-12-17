$ErrorActionPreference = 'Stop'
if (!$PortableRoot) { . "$PSScriptRoot\measure.ps1" }

function Assert-Rejected([scriptblock]$Operation) {
    try { & $Operation } catch { return }
    throw 'Некорректный результат принят.'
}
$physical = @(4,12)
$directRoute = [pscustomobject]@{InterfaceIndex=12; InterfaceAlias='Wi-Fi'}
$virtualRoute = [pscustomobject]@{InterfaceIndex=20; InterfaceAlias='Other VPN'}
if ((Get-RouteMode $directRoute $physical) -ne 'Direct') { throw 'Прямой маршрут' }
if ((Get-RouteMode $virtualRoute $physical) -ne 'Wait') { throw 'Второй VPN' }
Assert-Rejected { Get-RouteMode $null $physical }

[Adaptive]::ValidateHeader("HTTP/1.1 200 OK`r`nContent-Length: 64000000`r`n`r`n")
Assert-Rejected { [Adaptive]::ValidateHeader("HTTP/1.1 302 Found`r`nContent-Length: 64000000`r`n`r`n") }
Assert-Rejected { [Adaptive]::ValidateHeader("HTTP/1.1 200 OK`r`nContent-Length: 42`r`n`r`n") }
[Adaptive]::ValidateHeader("HTTP/1.1 200 OK`r`ncontent-length:64000000`r`n`r`n")
foreach ($case in @(
    @("429 Slow down", "", "HTTP 429"),
    @("200 OK", "", "Content-Length"),
    @("200 OK", "Content-Length: 64000000`r`nContent-Length: 1", "Content-Length"),
    @("200 OK", "Transfer-Encoding: chunked", "Transfer-Encoding"),
    @("200 OK", "Content-Encoding: gzip", "Content-Encoding")
)) {
    try { [Adaptive]::ValidateHeader("HTTP/1.1 $($case[0])`r`n$($case[1])`r`n`r`n") }
    catch {
        if (!$_.Exception.GetBaseException().Message.Contains($case[2])) { throw }
        continue
    }
    throw "Ответ принят ошибочно: $case"
}
$rate = [RateWindow]::new()
if ($rate.Sample(1, 200000) -or $rate.Sample(1.5, 400000)) { throw 'Прогрев' }
foreach ($i in 1..4) {
    $stable = $rate.Sample(1.5 + 0.5*$i, 400000 + 1000000*$i)
    if ($stable -ne ($i -eq 4)) { throw 'Окно стабильности' }
}
if ($rate.Finish(3.5,4400000) -ne 16) { throw 'Учет прогрева' }
$rate = [RateWindow]::new()
foreach ($i in 0..8) {
    if ($rate.Sample(1.5 + 0.5*$i, $i * $i * 1000000)) { throw 'Разгон принят за стабильную скорость' }
}
if ($rate.Finish(6.5,75000000) -ne 120) { throw 'Расчёт на пределе времени' }
$rate = [RateWindow]::new()
foreach ($i in 0..6) {
    if ($rate.Sample(1.5 + 0.5*$i, 123)) { throw 'Нулевая скорость' }
}
Assert-Rejected { $rate.Finish(5,123) }
'OK: routes, HTTP, warm-up, plateau, ramp, timeout, stall'
