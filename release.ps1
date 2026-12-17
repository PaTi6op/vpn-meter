$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
function Invoke-ReleaseGit {
    $output = & git @args
    if ($LASTEXITCODE) { throw "Git failed: $args" }
    $output
}

$root = Invoke-ReleaseGit rev-parse --show-toplevel
if ((Get-Item -LiteralPath $root).FullName -ne $PSScriptRoot) { throw 'Run from a standalone Git checkout.' }
if (Invoke-ReleaseGit status --porcelain) { throw 'Commit or set aside local changes before packaging.' }
$commit = Invoke-ReleaseGit rev-parse HEAD
$version = (Get-Content -Raw package.json | ConvertFrom-Json).version
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid release version.' }
$tag = "v$version"
if ((Invoke-ReleaseGit tag --list $tag) -and (Invoke-ReleaseGit rev-list -1 $tag) -ne $commit) {
    throw "Existing tag $tag points to a different commit."
}
$out = Join-Path $PSScriptRoot "dist\$tag-$($commit.Substring(0,12))"
if (Test-Path -LiteralPath $out) { $out += '-' + [guid]::NewGuid().ToString('N').Substring(0,8) }
$null = New-Item -ItemType Directory -Force dist
$null = New-Item -ItemType Directory $out
$src = Join-Path $out 'source'
$sourceZip = Join-Path $out "VPNMeter-$version-source.zip"
$files = @('Adaptive.cs','Launcher.cs','WindowOrder.cs','app.ps1','build.ps1','locations.ps1',
    'measure.ps1','measure.test.ps1','meter.mjs','meter.test.mjs','package.json','pilot.ps1',
    'window.xaml','worker.ps1','VPN Meter.cmd','.gitignore','release.ps1','CHANGELOG.md',
    'README.md','README.en.md','LICENSE')
if (Compare-Object $files (Invoke-ReleaseGit ls-tree -r --name-only $commit) -CaseSensitive) {
    throw 'Review tracked files against the release list.'
}
Invoke-ReleaseGit archive --format=zip "--output=$sourceZip" $commit
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory($sourceZip, $src)
& powershell.exe -NoProfile -File "$src\build.ps1"
if ($LASTEXITCODE) { throw 'Build or self-test failed.' }
$exe = "$src\dist\VPNMeter.exe"
if ([Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString() -ne "$version.0") {
    throw 'Assembly version mismatch.'
}
$zip = Join-Path $out "VPNMeter-$version-win-x64.zip"
Compress-Archive -LiteralPath $exe,"$src\LICENSE","$src\README.md","$src\README.en.md","$src\CHANGELOG.md" -DestinationPath $zip
$hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
"$hash  $(Split-Path $zip -Leaf)" | Set-Content -Encoding Ascii "$zip.sha256"
[ordered]@{
    version = $version
    commit = $commit
    archive = Split-Path $zip -Leaf
    sha256 = $hash
    executableSha256 = (Get-FileHash $exe).Hash
    sourceSha256 = (Get-FileHash $sourceZip).Hash
} | ConvertTo-Json | Set-Content -Encoding Ascii "$out\build.json"
Get-Content "$out\build.json"
