param(
    # Inno Setup 7's ISCC.exe; by default the toolchain 6.52 was built with, under build\installer-toolchain.
    [string]$CompilerPath,
    # The wizard's prepared artwork (packaging\windows\prepare-installer-assets.py --brand-only output).
    [string]$AssetsDirectory,
    # Where the installer, the portable zip and their .sha256 go.
    [string]$OutputDirectory,
    # A suffix for the file names, such as the commit (GluSpot-6.53-Setup-x64-<suffix>.exe).
    [string]$Suffix = '',
    # Use an existing publish folder instead of publishing again.
    [string]$PayloadDirectory
)
$ErrorActionPreference = 'Stop'
$windows = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$root = (Resolve-Path (Join-Path $windows '..')).Path
if (-not $CompilerPath) { $CompilerPath = Join-Path $root 'build\installer-toolchain\compiler\ISCC.exe' }
if (-not $AssetsDirectory) { $AssetsDirectory = Join-Path $root 'build\installer-player-background' }
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $root 'release' }

# The version is the app's own (Directory.Build.props): 6.53.0 shows as 6.53; the file version decides upgrades.
$props = [xml](Get-Content -LiteralPath (Join-Path $windows 'Directory.Build.props') -Raw -Encoding UTF8)
$version = ([string]$props.Project.PropertyGroup.Version).Trim()
$fileVersion = ([string]$props.Project.PropertyGroup.FileVersion).Trim()
if ($version -notmatch '^(\d+)\.(\d+)\.\d+$') { throw "Unexpected version '$version'." }
$shortVersion = "$($Matches[1]).$($Matches[2])"
if ($fileVersion -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Unexpected file version '$fileVersion'." }

if (-not (Test-Path -LiteralPath $CompilerPath)) { throw "Inno Setup 7 not found at $CompilerPath; pass -CompilerPath." }
$compilerVersion = (& $CompilerPath '--version' 2>&1 | Out-String).Trim()
if ($compilerVersion -notmatch '^7\.') { throw "The wizard needs Inno Setup 7 (found '$compilerVersion')." }
if (-not (Test-Path -LiteralPath (Join-Path $AssetsDirectory 'COMPACT.json'))) { throw "Installer artwork missing in $AssetsDirectory." }

if (-not $PayloadDirectory) {
    $PayloadDirectory = Join-Path $root "build\GluSpot-$shortVersion-payload"
    if (Test-Path -LiteralPath $PayloadDirectory) { Remove-Item -LiteralPath $PayloadDirectory -Recurse -Force }
    & dotnet publish (Join-Path $windows 'src\GluSpot.App\GluSpot.App.csproj') -c Release -r win-x64 -p:Platform=x64 -o $PayloadDirectory
    if ($LASTEXITCODE -ne 0) { throw 'dotnet publish failed.' }
}
$PayloadDirectory = (Resolve-Path -LiteralPath $PayloadDirectory).Path
foreach ($item in @('GluSpot.exe', 'GluSpot.dll', 'GluSpot.pri', 'Microsoft.WindowsAppRuntime.dll', 'Microsoft.ui.xaml.dll', 'native\GluSpotAirPlay.exe')) {
    if (-not (Test-Path -LiteralPath (Join-Path $PayloadDirectory $item))) { throw "Incomplete payload: $item" }
}
$stamped = (Get-Item -LiteralPath (Join-Path $PayloadDirectory 'GluSpot.exe')).VersionInfo.FileVersion
if ($stamped -ne $fileVersion) { throw "GluSpot.exe carries file version $stamped, expected $fileVersion." }

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$name = "GluSpot-$shortVersion"
$tail = if ($Suffix) { "-$Suffix" } else { '' }
Write-Output "GluSpot $shortVersion ($fileVersion) payload: $PayloadDirectory"
Write-Output "Inno Setup $compilerVersion`: $CompilerPath"
& $CompilerPath "/DAppVersion=$shortVersion" "/DAppFileVersion=$fileVersion" "/DPayloadDir=$PayloadDirectory" `
    "/DArtifactDir=$OutputDirectory" "/DInstallerAssets=$AssetsDirectory" "/DInstallerSuffix=$tail" `
    (Join-Path $PSScriptRoot 'gluspot-setup.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup compilation failed ($LASTEXITCODE)." }
# Inno names it GluSpot-6.53<suffix>-Setup-x64.exe; the release names put the commit last, as the other platforms do.
$setup = Join-Path $OutputDirectory "$name-Setup-x64$tail.exe"
if ($tail) { Move-Item -Force -LiteralPath (Join-Path $OutputDirectory "$name$tail-Setup-x64.exe") -Destination $setup }

# The same folder as a portable zip: it runs from wherever it is unpacked.
$zip = Join-Path $OutputDirectory "$name-windows-x64$tail.zip"
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
Compress-Archive -Path (Join-Path $PayloadDirectory '*') -DestinationPath $zip -CompressionLevel Optimal

foreach ($file in @($setup, $zip)) {
    $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$file.sha256", "$hash  $(Split-Path $file -Leaf)`n")
    Write-Output ("{0}  {1:N1} MB  {2}" -f (Split-Path $file -Leaf), ((Get-Item -LiteralPath $file).Length / 1MB), $hash)
}
