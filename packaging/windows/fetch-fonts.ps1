# Fetches MiSans, the Windows app's typeface, from Xiaomi's site (hyperos.mi.com/font) into
# windows/src/GluSpot.App/Assets/Fonts. Its license lets the app carry it (credited in 我的) but not hand the font
# file on by itself, so it stays out of git. Without it the app falls back to the system's fonts.
$ErrorActionPreference = 'Stop'
$target = Join-Path $PSScriptRoot '..\..\windows\src\GluSpot.App\Assets\Fonts\MiSansVF.ttf'
if (Test-Path $target) { Write-Host "已有 $target"; return }
$work = Join-Path ([IO.Path]::GetTempPath()) ('misans-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null
try {
    $zip = Join-Path $work 'MiSans.zip'
    Invoke-WebRequest 'https://hyperos.mi.com/font-download/MiSans.zip' -OutFile $zip -UseBasicParsing
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $entry = $archive.Entries | Where-Object { $_.FullName -like '*MiSansVF.ttf' -and $_.FullName -notlike '__MACOSX*' } | Select-Object -First 1
        if (-not $entry) { throw 'MiSans.zip 里没有 MiSansVF.ttf' }
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
    } finally { $archive.Dispose() }
    Write-Host "已取得 $target"
} finally { Remove-Item -Recurse -Force $work }
