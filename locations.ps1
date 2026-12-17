param([switch]$All)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
$client = @(Get-Process -Name AmneziaVPN -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowHandle -ne 0 })
if ($client.Count -ne 1) { throw 'Открой одно окно AmneziaVPN.' }

$window = [System.Windows.Automation.AutomationElement]::FromHandle($client[0].MainWindowHandle)

function Read-Page {
    $items = $window.FindAll([System.Windows.Automation.TreeScope]::Descendants,
        [System.Windows.Automation.Condition]::TrueCondition)
    $visible = @($items | Where-Object { -not $_.Current.IsOffscreen })
    $header = $visible | Where-Object {
        $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and
        $_.Current.Name -match '^(Все|All)\s*·\s*\d+$'
    } | Select-Object -First 1
    if (-not $header) { throw 'Открой список локаций в AmneziaVPN (RU или EN).' }

    $fields = @($visible | Where-Object { $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Edit })
    if ($fields.Count -ne 1) { throw 'Не удалось определить поле поиска.' }
    $field = $fields[0].GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
    $rows = foreach ($item in $visible) {
        $info = $item.Current
        if ($info.ControlType -ne [System.Windows.Automation.ControlType]::ListItem -or
            -not $info.Name -or $info.BoundingRectangle.IsEmpty) { continue }
        # Qt can report rows hidden behind the fixed toolbar as onscreen.
        $mid = $info.BoundingRectangle.Top + $info.BoundingRectangle.Height / 2
        if ($mid -lt $header.Current.BoundingRectangle.Bottom -or
            $mid -ge $window.Current.BoundingRectangle.Bottom) { continue }
        [pscustomobject]@{
            Top = $info.BoundingRectangle.Top
            Location = $info.Name
            Enabled = $info.IsEnabled
            SupportsInvoke = $item.GetSupportedPatterns() -contains [System.Windows.Automation.InvokePattern]::Pattern
        }
    }

    [pscustomobject]@{
        Rows = @($rows | Sort-Object Top | Select-Object Location, Enabled, SupportsInvoke)
        Total = [int]($header.Current.Name -replace '\D','')
        English = $header.Current.Name -like 'All*'
        Field = $field
        Edit = $fields[0]
        Query = $field.Current.Value
        Bars = @($visible | Where-Object {
            $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::ScrollBar
        } | ForEach-Object {
            $_.GetCurrentPattern([System.Windows.Automation.RangeValuePattern]::Pattern)
        } | Where-Object { $_.Current.Maximum -gt $_.Current.Minimum })
    }
}

$initial = Read-Page
if (-not $All) {
    "Все · $($initial.Total)"
    if (-not $initial.Rows.Count) { throw 'Раскрой регион, чтобы увидеть локации.' }
    $initial.Rows
    return
}
if ($initial.Query -ne '') { throw 'Сначала очисти поиск. Текст сохранён.' }
if ($initial.Total -lt 1 -or $initial.Bars.Count -gt 1) { throw 'Проверь список локаций.' }

$found = [ordered]@{}
function Add-Page($page, $expected) {
    if ($page.Total -ne $initial.Total -or $page.Query -cne $expected) {
        throw 'Список или поиск изменился во время обхода.'
    }
    foreach ($row in $page.Rows) { $found[$row.Location] = $row }
}
$background = [bool](Get-Command Move-BackgroundList -CommandType Function -ErrorAction SilentlyContinue)
function Move-List($bar, $value, $restore = $false) {
    if ($background) {
        Move-BackgroundList $bar $value $restore
        return
    }
    $bar.SetValue($value)
    Start-Sleep -Milliseconds 230
}

$bar = $initial.Bars | Select-Object -First 1
if ($bar) { $start = $bar.Current.Value }
$query = ''
try {
    Add-Page $initial ''
    if ($bar) {
        $min = $bar.Current.Minimum
        $span = $bar.Current.Maximum - $min
        for ($i = 0; $i -le 20 -and $found.Count -lt $initial.Total; $i++) {
            Move-List $bar ($min + $span * $i / 20)
            Add-Page (Read-Page) ''
        }
    }
    # Search temporarily expands collapsed sections.
    $letters = if ($initial.English) { 'aeiourstnlcdmhgbfywkpvxjzq' } else { 'иаянеотсклрбвгдзмпуфхцчшэюйёжыщъь' }
    foreach ($letter in $letters.ToCharArray()) {
        if ($found.Count -ge $initial.Total) { break }
        $page = Read-Page
        Add-Page $page $query
        $query = [string]$letter
        if ($background) {
            Set-BackgroundSearch $page.Edit $query
        } else { $page.Field.SetValue($query) }
        Start-Sleep -Milliseconds 320
        $results = Read-Page
        Add-Page $results $query
        if ($results.Bars.Count -eq 1) {
            $scroll = $results.Bars[0]
            for ($step = 1; $step -le 12 -and $found.Count -lt $initial.Total; $step++) {
                Move-List $scroll ($scroll.Current.Maximum * $step / 12)
                Add-Page (Read-Page) $query
            }
        }
    }
} finally {
    $last = Read-Page
    if ($last.Query -ceq $query) {
        if ($query) {
            if ($background) {
                Set-BackgroundSearch $last.Edit ''
            } else { $last.Field.SetValue('') }
            Start-Sleep -Milliseconds 350
            $last = Read-Page
        }
        if ($last.Query -ne '') { throw 'Не удалось очистить временный поиск.' }
        if ($bar -and $last.Bars.Count -eq 1) {
            Move-List $last.Bars[0] $start $true
            if ([Math]::Abs($last.Bars[0].Current.Value - $start) -gt 1) {
                Write-Warning 'Не удалось точно восстановить прокрутку.'
            }
        }
    } else { throw 'Поиск изменён вручную. Текст оставлен без изменений.' }
}
if ($found.Count -ne $initial.Total) {
    throw "Собрано $($found.Count) из $($initial.Total). Выбери «Все» и раскрой разделы."
}
$found.Values | Sort-Object Location
