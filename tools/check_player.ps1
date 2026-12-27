# Check only the Base runtime. Never inspect or mount a player's materials.
function Test-BasePlayer([string]$Player, [string]$Work, [switch]$Installed) {
    $app = Join-Path $Player 'app'
    $engine = Join-Path $app '.runtime\win-base\godot.exe'
    $check = Join-Path $Work ([IO.Path]::GetRandomFileName())
    [IO.Directory]::CreateDirectory($check) | Out-Null
    $log = Join-Path $check 'startup.log'
    $report = Join-Path $check 'result.json'
    $roaming = $env:APPDATA
    $local = $env:LOCALAPPDATA
    try {
        $env:APPDATA = $check
        $env:LOCALAPPDATA = $check
        # The live player is locked until the installed checks pass.
        if (!$Installed) {
            $launcher = Start-Process -FilePath "$Player\Play.exe" -WorkingDirectory $app -ArgumentList '-Check' -PassThru
            if (!$launcher.WaitForExit(30000) -or $launcher.ExitCode -ne 0) { throw 'Base launcher check failed.' }
        }
        $arguments = '--headless --audio-driver Dummy --path . --log-file "{0}" --script res://tools/check_starter.gd -- "{1}"' -f $log,$report
        $instance = Start-Process -FilePath $engine -WorkingDirectory $app -ArgumentList $arguments -PassThru
        if (!$instance.WaitForExit(120000)) {
            $instance.Kill()
            $instance.WaitForExit()
            throw 'Timed out checking Base.'
        }
        if ($instance.ExitCode -ne 0 -or ![IO.File]::Exists($report) -or ![IO.File]::Exists($log) -or
            ([IO.File]::ReadAllText($report) | ConvertFrom-Json).starter -ne $true -or
            [IO.File]::ReadAllText($log) -match '(?m)^(SCRIPT )?ERROR:') {
            throw 'Base failed its startup, interface or image checks.'
        }
    } finally {
        $env:APPDATA = $roaming
        $env:LOCALAPPDATA = $local
    }
}
