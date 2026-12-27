# Bootstrap a private CPython installation. No system Python, pip or PATH changes.
param([switch]$PrepareOnly)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'The starter requires Windows x64.'
}
$spec = (Get-Content -Raw -Encoding UTF8 -LiteralPath "$PSScriptRoot\runtime.json" | ConvertFrom-Json).python
$runtime = Join-Path $root '.runtime'
if ([IO.File]::Exists("$runtime\base.json") -or [IO.Directory]::Exists("$runtime\win-base") -or
    [IO.File]::Exists("$root\..\Play.exe")) {
    if ($PrepareOnly) {
        $check = Start-Process -FilePath "$root\..\Play.exe" -ArgumentList '-Check' -Wait -PassThru
        exit $check.ExitCode
    }
    Start-Process -FilePath "$root\..\Play.exe"
    exit 0
}
[IO.Directory]::CreateDirectory($runtime) | Out-Null
$lock = [IO.File]::Open("$runtime\setup.lock", 'OpenOrCreate', 'ReadWrite', 'None')
try {
    if ([IO.File]::Exists("$runtime\update.pending")) {
        throw 'An update was interrupted. Run Update.cmd from a separate player ZIP and select this folder to restore it.'
    }
    $dest = Join-Path $runtime ('python-' + $spec.sha256.Substring(0, 12))
    $python = Join-Path $dest 'tools\python.exe'
    if (-not [IO.File]::Exists($python)) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $archive = Join-Path $runtime ([IO.Path]::GetFileName($spec.url))
        if (-not [IO.File]::Exists($archive) -or (Get-FileHash -LiteralPath $archive).Hash -ne $spec.sha256) {
            Write-Host 'Downloading private Python from NuGet...'
            $client = New-Object Net.WebClient
            try {
                $client.DownloadFile($spec.url, "$archive.part")
            } finally {
                $client.Dispose()
            }
            if ((Get-FileHash -LiteralPath "$archive.part").Hash -ne $spec.sha256) {
                throw 'Python download checksum mismatch. The package was not opened.'
            }
            if ([IO.File]::Exists($archive)) {
                [IO.File]::Replace("$archive.part", $archive, "$archive.previous")
            } else {
                [IO.File]::Move("$archive.part", $archive)
            }
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $stage = Join-Path $runtime ([IO.Path]::GetRandomFileName())
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, $stage)
        if ((Get-FileHash -LiteralPath "$stage\tools\python.exe").Hash -ne $spec.exe) {
            throw 'Incomplete Python installation.'
        }
        [IO.Directory]::Move($stage, $dest)
    }
    if ((Get-FileHash -LiteralPath $python).Hash -ne $spec.exe) {
        throw 'The private interpreter has changed. Rename .runtime and restart Play.cmd.'
    }
    $steam = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue
    if ($steam) { $env:DAIKOUKAI2_STEAM_ROOT = $steam }
    $options = @()
    if ($PrepareOnly) { $options += '--prepare-only' }
    & $python -I -B -X utf8 -u "$PSScriptRoot\starter.py" @options
    $result = $LASTEXITCODE
} finally {
    $lock.Dispose()
}
exit $result
