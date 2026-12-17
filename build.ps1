$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$ps = Join-Path $env:WINDIR 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation\v4.0_3.0.0.0__31bf3856ad364e35\System.Management.Automation.dll'
$assets = 'app.ps1','window.xaml','worker.ps1','locations.ps1','pilot.ps1','measure.ps1','measure.test.ps1'
$resources = foreach ($asset in $assets) { "/resource:$asset,$asset" }
$null = New-Item -ItemType Directory -Force dist
& $compiler /nologo /codepage:65001 /target:winexe /platform:x64 /optimize+ /out:dist\VPNMeter.exe "/reference:$ps" /reference:System.Windows.Forms.dll @resources Launcher.cs Adaptive.cs WindowOrder.cs
if ($LASTEXITCODE) { throw 'Ошибка сборки VPNMeter.exe' }
$check = Start-Process .\dist\VPNMeter.exe -ArgumentList '--self-test' -Wait -PassThru
if ($check.ExitCode) { throw 'Проверка окна в EXE не прошла.' }
Get-FileHash .\dist\VPNMeter.exe
