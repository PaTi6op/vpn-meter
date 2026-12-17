param([switch]$Run, [switch]$CheckSelection, [string[]]$Locations, [string]$Session)
$ErrorActionPreference = 'Stop'
if (!$PortableRoot) {
    Set-Location -LiteralPath $PSScriptRoot
    . "$PSScriptRoot\measure.ps1"
}
Add-Type -AssemblyName UIAutomationClient
$clients = @(Get-Process AmneziaVPN -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 })
if ($clients.Count -ne 1) { throw 'Открой одно окно AmneziaVPN.' }
$handle = $clients[0].MainWindowHandle
$window = [System.Windows.Automation.AutomationElement]::FromHandle($handle)
$catalog = @(Import-Csv -LiteralPath 'results/locations.csv' | ForEach-Object Location)
$ready = 'Подключиться'
$online = 'Подключено'
$back = 'Назад'
$disabled = 'Раздельное туннелирование выключено'

function Get-Controls {
    $window.FindAll([System.Windows.Automation.TreeScope]::Descendants,
        [System.Windows.Automation.Condition]::TrueCondition) | Where-Object {
        !$_.Current.IsOffscreen -and $_.Current.IsEnabled
    }
}
function Find-Control($label, $type = 'Button') {
    $matchesFound = @(Get-Controls | Where-Object {
        $_.Current.Name -ceq $label -and $_.Current.ControlType.ProgrammaticName -eq "ControlType.$type"
    })
    if ($matchesFound.Count -eq 1) { return $matchesFound[0] }
}
function Invoke-Control($label, $type = 'Button') {
    $control = Find-Control $label $type
    if (!$control) { throw "Не найден элемент $label" }
    if ($Session) { Invoke-Background $control }
    else { $control.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }
    Start-Sleep -Milliseconds 650
}
function Wait-Control($label, $seconds = 25) {
    $limit = [datetime]::UtcNow.AddSeconds($seconds)
    do {
        if (Find-Control $label) { return }
        Start-Sleep -Milliseconds 350
    } while ([datetime]::UtcNow -lt $limit)
    throw "Не дождалась состояния «$label». Проверь окно Amnezia."
}
function Set-LocationChoice($from, $to) {
    Wait-Control $ready 5
    Invoke-Control $from
    try {
        Wait-Control $back 4
        $all = @(Get-Controls | Where-Object { $_.Current.Name -match '^(Все|All)\s*·\s*\d+$' })
        $row = Find-Control $to ListItem
        if (!$row -or $all.Count -ne 1 -or
            $row.Current.BoundingRectangle.Top -lt $all[0].Current.BoundingRectangle.Bottom -or
            $row.Current.BoundingRectangle.Bottom -gt $window.Current.BoundingRectangle.Bottom) {
            if ($all.Count -ne 1) { throw 'Не найдена вкладка «Все».' }
            Invoke-Control $all[0].Current.Name
            $field = @(Get-Controls | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' })
            if ($field.Count -ne 1) { throw 'Не найден поиск.' }
            $search = $field[0].GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
            if ($search.Current.Value) { throw 'Очисти поиск Amnezia.' }
            $query = $to -replace '\s*\[.*$',''
            if ($Session) { Set-BackgroundSearch $field[0] $query }
            else { $search.SetValue($query) }
            $limit = [datetime]::UtcNow.AddSeconds(4)
            do {
                Start-Sleep -Milliseconds 200
                if (Find-Control $to ListItem) { break }
            } while ([datetime]::UtcNow -lt $limit)
        }
        Invoke-Control $to ListItem
        Wait-Control $to
        Wait-Control $ready 5
    } finally {
        if (Find-Control $back) { Invoke-Control $back }
    }
}
function Get-Choice {
    $choices = @(Get-Controls | Where-Object {
        $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button' -and $_.Current.Name -cin $catalog
    })
    if ($choices.Count -ne 1) { throw 'Не определена локация. Обнови список и открой главный экран Amnezia.' }
    return $choices[0].Current.Name
}
function Restore-Amnezia {
    if (Find-Control $online) { Invoke-Control $online }
    Wait-Control $ready 18
    $selected = Get-Choice
    if ($selected -cne $original) { Set-LocationChoice $selected $original }
    Wait-Control $original 5
    Wait-Control $ready 5
}
function Get-PathInfo {
    Find-NetRoute -RemoteIPAddress $target | Where-Object IPAddress
}
function Get-ActiveIndexes {
    (Get-NetIPInterface -AddressFamily IPv4 -ConnectionState Connected).InterfaceIndex
}
function Test-Ready {
    if (!(Find-Control $ready) -or !(Find-Control $original) -or !(Find-Control $protocol) -or
        !(Find-Control $disabled)) {
        throw 'Открой главную страницу отключённой Amnezia с выключенным раздельным туннелированием.'
    }
}
if (Find-Control 'Connect') {
    $ready = 'Connect'
    $online = 'Connected'
    $back = 'Back'
    $disabled = 'Split tunneling disabled'
}
if (!(Find-Control $ready)) { throw 'Открой главный экран отключённой AmneziaVPN (RU или EN).' }
$protocols = @(Get-Controls | Where-Object {
    $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and
    $_.Current.Name -match '^(VLESS|XRay|AmneziaWG|AWG|WireGuard|OpenVPN)( [0-9.]+)?$'
})
if ($protocols.Count -ne 1) { throw 'Не удалось определить протокол на главном экране AmneziaVPN.' }
$protocol = $protocols[0].Current.Name
$original = Get-Choice
if (!$Locations) { $Locations = @($original) }
foreach ($name in $Locations) {
    if ($name -cnotin $catalog) { throw "Нет в каталоге: $name" }
}
Test-Ready
$target = ([Net.Dns]::GetHostAddresses('speed.cloudflare.com') |
    Where-Object AddressFamily -eq InterNetwork | Select-Object -First 1).IPAddressToString
if (!$target) { throw 'Не найден IPv4 для speed.cloudflare.com.' }
$initialRoute = Get-PathInfo
$physical = @((Get-NetAdapter -Physical).ifIndex)
if (!$physical.Count) { throw 'Не удалось определить физический адаптер.' }
$mode = Get-RouteMode $initialRoute $physical
$initialAdapter = $initialRoute.InterfaceAlias
if ($CheckSelection) {
    try {
        foreach ($name in $Locations) {
            $current = Get-Choice
            if ($name -cne $current) { Set-LocationChoice $current $name }
            "Выбрано: $(Get-Choice)"
        }
    }
    finally { Restore-Amnezia }
    Test-Ready
    "Возврат на $original подтверждён"
    return
}
if (!$Run) { 'Исходное состояние подтверждено'; return }

$null = New-Item -ItemType Directory -Force results
$log = Join-Path (Get-Location).Path ('results\pilot-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
if ($Session) { $log = Join-Path $Session 'events.txt' }
function Test-Stop { return ($Session -and (Test-Path -LiteralPath (Join-Path $Session 'stop'))) }
function Write-Step($message) {
    $line = "$(Get-Date -Format HH:mm:ss) $message"
    if (!$PortableRoot) { Write-Host $line }
    Add-Content -LiteralPath $log -Value $line -Encoding utf8
}
function Measure-Location($name) {
    Test-Selection $name
    $before = @(Get-ActiveIndexes)
    Write-Step "Подключаю $name"
    if (Test-Stop) { throw 'Остановлено пользователем.' }
    Invoke-Control $ready
    Wait-Control $online 40
    Start-Sleep -Seconds 2
    $deadline = [datetime]::UtcNow.AddSeconds(8)
    do {
        $route = Get-PathInfo
        if ($route -and $before -notcontains $route.InterfaceIndex -and $route.InterfaceIndex -notin $physical) { break }
        if ([datetime]::UtcNow -gt $deadline) { throw 'Тестовый маршрут не перешёл на новый интерфейс.' }
        Start-Sleep -Milliseconds 400
    } while ($true)
    if (Test-Stop) { throw 'Остановлено пользователем.' }
    Write-Step "$name · адаптивный замер через $($route.InterfaceAlias)"
    $failure = $null
    try { $speed = [Adaptive]::Measure($target, $route.IPAddress, "$Session\stop") }
    catch { $failure = $_.Exception.GetBaseException().Message }
    if (Test-Stop) { throw 'Остановлено пользователем.' }
    $after = Get-PathInfo
    if ($after.InterfaceIndex -ne $route.InterfaceIndex -or $after.IPAddress -ne $route.IPAddress -or
        !(Find-Control $online)) { throw 'Маршрут или состояние VPN изменились.' }
    if ($failure) { Write-Step "$name — ошибка пробы. $failure" }
    else { Write-Step "$name — адаптивно. Скачивание: $speed" }
    Invoke-Control $online
    Wait-Control $ready
    Start-Sleep -Seconds 2
}
function Test-Selection($name) {
    if (!(Find-Control $ready) -or !(Find-Control $name) -or !(Find-Control $protocol) -or !(Find-Control $disabled) -or
        (Get-PathInfo).InterfaceIndex -ne $direct) { throw 'Локация, протокол или исходный маршрут изменились.' }
}

if ($mode -eq 'Wait') {
    Write-Step "Отключи другой VPN ($initialAdapter). Жду прямой маршрут до 3 минут."
} else { Write-Step 'Проверяю прямое подключение…' }
$limit = [datetime]::UtcNow.AddMinutes(3)
$restored = $false
try {
    do {
        Start-Sleep -Seconds 1
        if (Test-Stop) { throw 'Остановлено пользователем.' }
        $route = Get-PathInfo
        if ([datetime]::UtcNow -gt $limit) { throw 'Время ожидания истекло.' }
    } while (!$route -or $route.InterfaceIndex -notin $physical)
    $direct = $route.InterfaceIndex
    Start-Sleep -Seconds 2
    Test-Ready
    $started = $true
    foreach ($name in $Locations) {
        if (Test-Stop) { throw 'Остановлено пользователем.' }
        $current = Get-Choice
        if ($current -cne $name) {
            Write-Step "Выбираю $name"
            Set-LocationChoice $current $name
        }
        Measure-Location $name
    }
} catch {
    Write-Step "Остановка. $($_.Exception.Message)"
} finally {
    try {
        if ($started) { Restore-Amnezia }
        Test-Ready
        $restored = $true
        Write-Step "Amnezia отключена, выбрана $original."
    } catch { Write-Step "Проверь Amnezia вручную. $($_.Exception.Message)" }
    if (!$restored) { Write-Step 'Проверь Amnezia вручную перед возвратом к исходному подключению.' }
}
if ($mode -eq 'Direct') {
    if ((Get-PathInfo).InterfaceIndex -ne $initialRoute.InterfaceIndex) {
        Write-Step 'Исходный маршрут не подтверждён. Проверь подключение.'
    } elseif ($restored) { Write-Step 'Проверка завершена. Исходный маршрут подтверждён.' }
    return
}
if ((Get-PathInfo).InterfaceAlias -ne $initialAdapter) {
    Write-Step "Верни исходное подключение ($initialAdapter)."
    try { [Console]::Beep(850, 400) } catch {}
}
$limit = [datetime]::UtcNow.AddMinutes(3)
while ([datetime]::UtcNow -lt $limit) {
    if ((Get-PathInfo).InterfaceAlias -eq $initialAdapter) {
        Write-Step 'Исходный маршрут подтверждён.'
        return
    }
    Start-Sleep -Seconds 2
}
Write-Step 'Исходный маршрут не подтверждён. Проверь подключение.'
