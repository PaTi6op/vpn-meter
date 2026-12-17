param([Parameter(Mandatory)][guid]$Id, [switch]$Refresh)
$ErrorActionPreference = 'Stop'
if (!$PortableRoot) { Set-Location -LiteralPath $PSScriptRoot }
$folder = Join-Path (Get-Location).Path "results\$Id"
$mutex = [Threading.Mutex]::new($false, 'Local\VpnMeterAmnezia')
$locked = $false
$minimized = $false
function Set-Behind {
    if (![WindowOrder]::Behind($client[0].MainWindowHandle, $client[0].Id)) {
        throw 'Не удалось оставить AmneziaVPN в фоне. Оставь её окно открытым и не трогай его во время проверки.'
    }
}
function Open-Picker {
    $script:opened = $false
    $buttons = @(Get-VisibleButtons)
    if ($buttons.Current.Name -contains 'Подключиться' -or $buttons.Current.Name -contains 'Connect') {
        # Only the location and protocol follow the split tunneling button.
        $split = @($buttons | Where-Object { $_.Current.Name -in 'Раздельное туннелирование выключено','Split tunneling disabled' })
        if ($split.Count -ne 1) { throw 'Для обновления открой список стран или выключи раздельное туннелирование.' }
        $lower = @($buttons | Where-Object {
            $_.Current.Name -and $_.Current.BoundingRectangle.Top -gt $split[0].Current.BoundingRectangle.Bottom
        } | Sort-Object { $_.Current.BoundingRectangle.Top })
        if ($lower.Count -ne 2 -or $lower[1].Current.Name -notmatch '^(VLESS|XRay|AmneziaWG|AWG|WireGuard|OpenVPN)( [0-9.]+)?$') {
            throw 'Открой список стран вручную и нажми «Обновить».'
        }
        Invoke-ItemButton $lower[0]
        $script:opened = $true
    }
    $all = @(Get-VisibleButtons | Where-Object { $_.Current.Name -match '^(Все|All)\s*·\s*\d+$' })
    if ($all.Count -ne 1) { throw 'Открой список «Все» или «All» в AmneziaVPN и повтори обновление.' }
    Invoke-ItemButton $all[0]
}
function Get-VisibleButtons {
    $clientWindow.FindAll([System.Windows.Automation.TreeScope]::Descendants,
        [System.Windows.Automation.Condition]::TrueCondition) | Where-Object {
        !$_.Current.IsOffscreen -and $_.Current.IsEnabled -and
        $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button
    }
}
function Invoke-ItemButton($button) {
    Invoke-Background $button
    Start-Sleep -Milliseconds 750
}
function Invoke-Background($element) {
    $info = $element.Current
    $rect = $info.BoundingRectangle
    $x = [int]($rect.Left + $rect.Width / 2)
    $y = [int]($rect.Top + $rect.Height / 2)
    if ($info.ProcessId -ne $client[0].Id -or $info.IsOffscreen -or !$info.IsEnabled -or
        $rect.IsEmpty -or !$clientWindow.Current.BoundingRectangle.Contains($x,$y) -or
        ![WindowOrder]::Press($client[0].MainWindowHandle,$client[0].Id,$x,$y)) {
        throw 'Не удалось нажать элемент AmneziaVPN в фоне. Оставь её окно открытым и не меняй его положение.'
    }
}
function Set-BackgroundSearch($element, $text) {
    $value = $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
    if ($value.Current.Value) {
        $clear = @(Get-VisibleButtons | Where-Object { $_.Current.Name -in 'Очистить','Clear' })
        if ($clear.Count -ne 1) { throw 'Не найдена кнопка очистки поиска.' }
        Invoke-Background $clear[0]
        Start-Sleep -Milliseconds 120
    }
    if ($text) {
        if ($value.Current.Value) { throw 'Поиск изменился.' }
        Invoke-Background $element
        if (![WindowOrder]::TypeText($client[0].MainWindowHandle,$client[0].Id,$text)) {
            throw 'Не удалось ввести запрос в фоне.'
        }
    }
    for ($i=0; $i -lt 12 -and $value.Current.Value -cne $text; $i++) { Start-Sleep -Milliseconds 50 }
    if ($value.Current.Value -cne $text) { throw 'Проверь поле поиска AmneziaVPN.' }
}
function Move-BackgroundList($bar, $value, $restore) {
    $r = $clientWindow.Current.BoundingRectangle
    $maxSteps = if ($restore -or $value -eq 0) { 40 } else { 1 }
    for ($i = 0; $i -lt $maxSteps; $i++) {
        $delta = $value - $bar.Current.Value
        if ([math]::Abs($delta) -lt 1) { return }
        $ticks = if ([math]::Abs($delta) -gt 3) { 5 } else { 1 }
        foreach ($j in 1..$ticks) {
            if (![WindowOrder]::Scroll($client[0].MainWindowHandle, $client[0].Id,
                ($r.Left + $r.Width/2), ($r.Top + $r.Height*0.7), (-[math]::Sign($delta)))) {
                throw 'Не удалось прокрутить список в фоне.'
            }
            Start-Sleep -Milliseconds 25
        }
        Start-Sleep -Milliseconds 270
        if ($maxSteps -eq 1 -and $bar.Current.Value -lt $value - 2) {
            $maxSteps = 3
        }
        if (!$restore -and $value -gt 0 -and $bar.Current.Value -ge $value - 2) { return }
    }
}
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw 'Другая проверка уже запущена.' }
    Add-Type -AssemblyName UIAutomationClient
    $client = @(Get-Process AmneziaVPN -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 })
    if ($client.Count -ne 1) { throw 'Открой главное окно AmneziaVPN и повтори попытку.' }
    $clientWindow = [System.Windows.Automation.AutomationElement]::FromHandle($client[0].MainWindowHandle)
    if (!$PortableRoot) { Add-Type -Path "$PSScriptRoot\WindowOrder.cs" }
    $minimized = [WindowOrder]::IsIconic($client[0].MainWindowHandle)
    Set-Behind
    if ($minimized) { Start-Sleep -Milliseconds 900 }
    if ($Refresh) {
        $reader = if ($PortableRoot) { $EmbeddedLocations } else { '.\locations.ps1' }
        try {
            Open-Picker
            $list = @(& $reader -All)
        } finally {
            if ($opened) {
                $back = @(Get-VisibleButtons | Where-Object { $_.Current.Name -in 'Назад','Back' })
                if ($back.Count -eq 1) { Invoke-ItemButton $back[0] }
            }
        }
        if (!$list.Count) { throw 'Пустой каталог.' }
        $list | Export-Csv -Encoding UTF8 -NoTypeInformation -LiteralPath "$folder\locations.csv"
        Copy-Item -LiteralPath "$folder\locations.csv" -Destination 'results\locations.csv'
    } else {
        $queue = @(Get-Content -LiteralPath "$folder\queue.txt" -Encoding UTF8)
        if (!$queue.Count) { throw 'Пустой список.' }
        $runner = if ($PortableRoot) { $EmbeddedPilot } else { '.\pilot.ps1' }
        & $runner -Run -Locations $queue -Session $folder
    }
} catch {
    $_.Exception.Message | Set-Content -LiteralPath "$folder\error.txt" -Encoding UTF8
    exit 1
} finally {
    if ($minimized) {
        try { [WindowOrder]::Minimize($client[0].MainWindowHandle, $client[0].Id) }
        catch { Write-Warning 'Не удалось снова свернуть AmneziaVPN.' }
    }
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
