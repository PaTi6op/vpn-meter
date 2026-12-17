param([switch]$SelfTest)
$ErrorActionPreference = 'Stop'
if (!$PortableRoot) { Set-Location -LiteralPath $PSScriptRoot }
Add-Type -AssemblyName PresentationFramework
$xml = if ($PortableRoot) { [xml]$EmbeddedWindow } else { [xml](Get-Content -Raw -Encoding UTF8 .\window.xaml) }
$view = [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($xml))
$ui = @{}
foreach ($element in $xml.SelectNodes('//*[@Name]')) {
    $ui[$element.Name] = $view.FindName($element.Name)
}
$results = Join-Path (Get-Location).Path 'results'
$null = New-Item -ItemType Directory -Force $results
$job = $null
$total = 0
$boxes = @()
$ui.Warning.Text = 'Оставь AmneziaVPN открытой и не трогай её окно во время теста. Другими приложениями можно пользоваться. Между локациями трафик может идти напрямую.'
$ui.Status.Text = 'Выбери локации для проверки'
$ui.Detail.Text = 'Перед замером открой главный экран AmneziaVPN. Отключи её соединение и раздельное туннелирование.'

function Update-Choice {
    $n = @($script:boxes | Where-Object IsChecked).Count
    $ui.CountLabel.Text = "Выбрано $n из $($script:boxes.Count)"
    $ui.Run.IsEnabled = !$script:job -and $n -gt 0
    if (!$script:job) {
        $limit = if ($n -lt 4) { "$($n * 256) МБ" } else { "$([math]::Ceiling($n * 256 / 100) / 10) ГБ" }
        $ui.Run.Content = if ($n) { "Начать · до $limit" } else { "Начать замер" }
    }
}
function Read-Catalog {
    $saved = @($script:boxes | Where-Object IsChecked | ForEach-Object Content)
    $ui.Places.Children.Clear()
    $script:boxes = @()
    $ui.Search.Clear()
    if (Test-Path "$results\locations.csv") {
        $script:boxes = @(foreach ($item in (Import-Csv "$results\locations.csv")) {
            $box = [Windows.Controls.CheckBox]::new()
            $box.Content = $item.Location
            $box.IsChecked = $item.Location -in $saved
            $box.Add_Click({ Update-Choice })
            $null = $ui.Places.Children.Add($box)
            $box
        })
    }
    $ui.Intro.Visibility = if ($script:boxes.Count) { 'Collapsed' } else { 'Visible' }
    $ui.SelectAll.IsEnabled = $ui.Clear.IsEnabled = $ui.Search.IsEnabled = $script:boxes.Count -gt 0
    if (!$script:boxes.Count) {
        $ui.Status.Text = 'Загрузи локации из своей AmneziaVPN'
        $ui.Detail.Text = 'Поддерживается интерфейс AmneziaVPN на русском или английском языке.'
    }
    Update-Choice
}
function Show-Scores($lines) {
    $rows = @(foreach ($line in $lines) {
        if ($line -match '^\d\d:\d\d:\d\d (.+?) — (?:4 МБ|адаптивно)\. Скачивание: ([0-9.]+) Мбит/с(.*)$') {
            [pscustomobject]@{Name=$Matches[1]; Speed=[double]$Matches[2]; Value="$($Matches[2]) Мбит/с"; Info=$Matches[3].Trim(' ','·')}
        } elseif ($line -match '^\d\d:\d\d:\d\d (.+?) — ошибка пробы\. (.*)') {
            $place = $Matches[1]
            $reason = $Matches[2]
            $label = if ($reason -match '^(curl 28,|Тайм-аут)') { 'Тайм-аут' } else { 'Ошибка' }
            [pscustomobject]@{Name=$place; Speed=-1; Value=$label; Info=$reason}
        }
    })
    $ui.Scores.Children.Clear()
    $rank = 0
    foreach ($row in ($rows | Sort-Object Speed -Descending)) {
        $rank++
        $panel = [Windows.Controls.DockPanel]::new()
        $panel.Margin = '0,8,4,8'
        $value = [Windows.Controls.TextBlock]::new()
        $value.Text = $row.Value
        $value.FontWeight = 'SemiBold'
        $value.Foreground = if ($row.Speed -lt 0) { '#F6C785' } else { '#60E7BE' }
        [Windows.Controls.DockPanel]::SetDock($value, 'Right')
        $null = $panel.Children.Add($value)
        $name = [Windows.Controls.TextBlock]::new()
        $name.Text = if ($row.Speed -lt 0) { "—   $($row.Name)" } else { "$rank.   $($row.Name)" }
        if ($row.Info) { $name.Text += "`n$($row.Info)" }
        $name.TextWrapping = 'Wrap'
        $null = $panel.Children.Add($name)
        $null = $ui.Scores.Children.Add($panel)
    }
    if (!$rank) {
        $hint = [Windows.Controls.TextBlock]::new()
        $hint.Text = 'Здесь появятся результаты по мере проверки.'
        $hint.TextWrapping = 'Wrap'
        $hint.Foreground = '#AABAD3'
        $null = $ui.Scores.Children.Add($hint)
    }
    if ($script:total) {
        $ui.TitleLabel.Text = "Рейтинг скорости   ·   $rank / $script:total"
        $ui.Progress.Value = $rank
    }
}
function Start-Worker([bool]$refresh) {
    if ($script:job) { return }
    $id = [guid]::NewGuid().ToString()
    $script:folder = Join-Path $results $id
    $null = New-Item -ItemType Directory $script:folder
    $arguments = "-NoProfile -File .\worker.ps1 -Id $id"
    $program = 'powershell.exe'
    if ($PortableRoot) {
        $program = $PortableExe
        $arguments = "--worker $id"
    }
    if ($refresh) {
        $arguments += ' -Refresh'
    } else {
        $queue = @($script:boxes | Where-Object IsChecked | ForEach-Object Content)
        if (!$queue.Count) { return }
        $queue | Set-Content "$script:folder\queue.txt" -Encoding UTF8
        $script:total = $queue.Count
        $ui.Progress.Maximum = $script:total
        $ui.Method.Text = 'Адаптивно  ·  до 10 с  ·  4 потока  ·  Cloudflare'
        Show-Scores @()
    }
    $script:refreshing = $refresh
    $script:lastCount = 0
    $script:job = Start-Process -FilePath $program -WindowStyle Hidden -WorkingDirectory (Get-Location).Path -ArgumentList $arguments -PassThru
    $ui.Run.IsEnabled = $false
    $ui.Picker.IsEnabled = $false
    $ui.Stop.IsEnabled = !$refresh
    $ui.Status.Text = if ($refresh) { 'Собираю список из Amnezia…' } else { 'Проверяю исходное подключение…' }
    $ui.Detail.Text = 'Управление в фоне. Не закрывай и не перемещай AmneziaVPN.'
    $timer.Start()
}
function Read-Progress {
    $done = $script:job.HasExited
    $path = "$script:folder\events.txt"
    if (Test-Path $path) {
        $lines = @(Get-Content -Encoding UTF8 $path -ErrorAction SilentlyContinue)
        if ($lines.Count -and $lines.Count -ne $script:lastCount) {
            $script:lastCount = $lines.Count
            Show-Scores $lines
            $ui.Status.Text = $lines[-1] -replace '^\d+:\d+:\d+ ',''
            $errors = @($lines | Where-Object { $_ -match 'Остановка\.|Проверь Amnezia вручную' })
            $ui.Detail.Text = if ($errors.Count) { $errors -join ' ' } else { 'Журнал сохраняется в папке результатов.' }
            if ($ui.Status.Text -match 'Верни исходное|Исходный маршрут') { $ui.Stop.IsEnabled = $false }
        }
    }
    if (!$done) { return }
    $timer.Stop()
    $exitCode = $script:job.ExitCode
    $script:job.Dispose()
    $script:job = $null
    $ui.Picker.IsEnabled = $true
    $ui.Stop.IsEnabled = $false
    if ($exitCode -ne 0) {
        $ui.Status.Text = 'Не удалось завершить проверку'
        $ui.Detail.Text = if (Test-Path "$script:folder\error.txt") {
            Get-Content "$script:folder\error.txt" -Raw -Encoding UTF8
        } else { 'Проверь состояние обоих VPN и журнал в папке результатов.' }
    } elseif ($script:refreshing) {
        Read-Catalog
        $ui.Status.Text = 'Список обновлён. Проверь, что открыт главный экран AmneziaVPN.'
        $ui.Detail.Text = 'Выбери локации. Перед стартом отключи соединение AmneziaVPN и раздельное туннелирование.'
    }
    Update-Choice
}
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [timespan]::FromMilliseconds(400)
$timer.Add_Tick({ Read-Progress })
$ui.Search.Add_TextChanged({
    $term = $ui.Search.Text.Trim()
    foreach ($box in $script:boxes) {
        $box.Visibility = if ($box.Content.IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -ge 0) { 'Visible' } else { 'Collapsed' }
    }
    $ui.SelectAll.Content = if ($term) { 'Все найденные' } else { 'Выбрать все' }
})
$ui.SelectAll.Add_Click({
    foreach ($box in $script:boxes) { if ($box.Visibility -eq 'Visible') { $box.IsChecked = $true } }
    Update-Choice
})
$ui.Clear.Add_Click({
    foreach ($box in $script:boxes) { $box.IsChecked = $false }
    Update-Choice
})
$ui.History.Add_Click({ Start-Process explorer.exe -ArgumentList ('"' + $results + '"') })
$ui.Refresh.Add_Click({ Start-Worker $true })
$ui.Run.Add_Click({ Start-Worker $false })
$ui.Stop.Add_Click({
    $null = New-Item -ItemType File -Path "$script:folder\stop" -Force
    $ui.Stop.IsEnabled = $false
    $ui.Status.Text = 'Останавливаю после текущей операции…'
})
$view.Add_Closing({
    if ($script:job) {
        $_.Cancel = $true
        $ui.Detail.Text = 'Дождись завершения и возврата соединения перед закрытием.'
    }
})
Read-Catalog
$previous = Get-ChildItem $results -File -Recurse | Where-Object {
    $_.Name -match '^(events|pilot-\d+-\d+)\.txt$' -and
    (Select-String -LiteralPath $_.FullName -Pattern ' — (4 МБ\.|адаптивно\.|ошибка пробы\.)' -Quiet -Encoding UTF8)
} | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($previous) {
    $ui.TitleLabel.Text = 'Последняя серия  ·  ' + $previous.LastWriteTime.ToString('dd.MM  HH:mm')
    $history = Get-Content -Encoding UTF8 -LiteralPath $previous.FullName
    if ($history -match 'Проба 4 МБ| — 4 МБ\.') { $ui.Method.Text = 'Прошлая серия  ·  4 МБ  ·  4 потока  ·  Cloudflare' }
    Show-Scores $history
} else { Show-Scores @() }
if ($SelfTest) {
    function Test-Click($button) {
        $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    }
    if (!$boxes.Count) {
        if ($ui.Run.IsEnabled -or !$ui.Refresh.IsEnabled -or $ui.Intro.Visibility -ne 'Visible') { throw 'Первый запуск' }
        'OK: first launch'
        return
    }
    Test-Click $ui.SelectAll
    if (@($boxes | Where-Object IsChecked).Count -ne $boxes.Count) { throw 'Выбор всех' }
    Test-Click $ui.Clear
    if ($ui.Run.IsEnabled) { throw 'Сброс' }
    $ui.Search.Text = $boxes[0].Content
    Test-Click $ui.SelectAll
    if (!$boxes[0].IsChecked -or !$ui.Run.IsEnabled) { throw 'Поиск' }
    Show-Scores @('10:00:00 A — ошибка пробы. curl 28, HTTP 000', '10:00:01 B — 4 МБ. Скачивание: 12.1 Мбит/с', '10:00:02 C — 4 МБ. Скачивание: 100.0 Мбит/с')
    if ($ui.Scores.Children[0].Children[1].Text -ne '1.   C' -or
        $ui.Scores.Children[2].Children[0].Text -ne 'Тайм-аут' -or
        $ui.Scores.Children[2].Children[1].Text -ne "—   A`ncurl 28, HTTP 000") { throw 'Рейтинг' }
    Show-Scores @('10:00:01 D — адаптивно. Скачивание: 300.2 Мбит/с · 6.48 с · 185.1 МБ · предел объёма потока')
    if ($ui.Scores.Children[0].Children[1].Text -notlike '*185.1 МБ*') { throw 'Адаптивный результат' }
    "OK: $($boxes.Count) locations, filter, selection, ranking"
    return
}
$null = $view.ShowDialog()
