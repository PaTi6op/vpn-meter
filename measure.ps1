if (!$PortableRoot) { Add-Type -Path "$PSScriptRoot\Adaptive.cs" }

function Get-RouteMode($Route, [int[]]$Physical) {
    if (!$Route -or !$Route.InterfaceIndex) { throw 'Нет маршрута IPv4 до Cloudflare.' }
    if ($Route.InterfaceIndex -in $Physical) { return 'Direct' }
    return 'Wait'
}
