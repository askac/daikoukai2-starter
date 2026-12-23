# Use the player's verified private Python and the same lock as Play.cmd.
param(
    [string]$Target,
    [int]$WaitFor,
    [string]$Version,
    [string]$Digest
)
$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$result = 1
try {
    if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
        throw 'The starter requires Windows x64.'
    }
    $options = @()
    if ($WaitFor) {
        if ($Target -or $WaitFor -lt 1 -or $Version -notmatch '^\d+\.\d+\.\d+$' -or $Digest -notmatch '^[a-f0-9]{64}$') {
            throw 'Invalid update request.'
        }
        $Target = $source
        $options = @('--version', $Version, '--digest', $Digest, '--pid', $WaitFor)
        $game = Get-Process -Id $WaitFor -ErrorAction SilentlyContinue
        if ($game -and -not $game.WaitForExit(120000)) {
            throw 'The game is still running. Close it and try again.'
        }
    } elseif ($Version -or $Digest) {
        throw 'Use the in-game updater to install a download.'
    } elseif (-not $Target) {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Select the OLD Starter folder containing Play.cmd. Close the game first.'
        $dialog.ShowNewFolderButton = $false
        try {
            if ($dialog.ShowDialog() -ne 'OK') { exit 0 }
            $Target = $dialog.SelectedPath
        } finally {
            $dialog.Dispose()
        }
    }
    $Target = (Get-Item -LiteralPath $Target).FullName
    $runtime = Join-Path $Target 'app\.runtime'
    if (-not [IO.File]::Exists("$runtime\setup.lock")) {
        throw 'Select a previously started Windows player folder. For a new installation use Play.cmd.'
    }
    $lock = [IO.File]::Open("$runtime\setup.lock", 'Open', 'ReadWrite', 'None')
    try {
        foreach ($process in Get-Process -Name godot -ErrorAction SilentlyContinue) {
            if ($process.Path -and $process.Path.StartsWith("$runtime\", [StringComparison]::OrdinalIgnoreCase)) {
                throw 'Close all games using this folder before updating.'
            }
        }
        $spec = (Get-Content -Raw -Encoding UTF8 -LiteralPath "$PSScriptRoot\runtime.json" | ConvertFrom-Json).python
        $python = Join-Path $runtime ('python-' + $spec.sha256.Substring(0, 12) + '\tools\python.exe')
        if (-not [IO.File]::Exists($python) -or (Get-FileHash -LiteralPath $python).Hash -ne $spec.exe) {
            throw 'The private interpreter is unavailable or changed. Prepare the new folder with Play.cmd.'
        }
        & $python -I -B -X utf8 -u "$PSScriptRoot\update.py" --target $Target @options
        $result = $LASTEXITCODE
    } finally {
        $lock.Dispose()
    }
} catch {
    Write-Host "Update failed. $_"
}
if ($WaitFor -and -not [Console]::IsInputRedirected) {
    if ($result -eq 0) {
        Start-Sleep -Seconds 5
    } else {
        Read-Host 'Press Enter to close this window'
    }
}
exit $result
