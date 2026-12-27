# Apply a Base ZIP or an extracted Base folder using Windows and the bundled
# engine. Import tools and player data are never part of this transaction.
param(
    [string]$Target,
    [int]$WaitFor,
    [string]$Version,
    [string]$Digest
)
$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. "$PSScriptRoot\check_player.ps1"
$sha = [Security.Cryptography.SHA256]::Create()
$maxUnpacked = 512MB
$versionPattern = '^(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}\z'
$lock = $null
$work = $null
$result = 1

function Get-Checksum([string]$path) {
    $file = [IO.File]::OpenRead($path)
    try {
        return [BitConverter]::ToString($sha.ComputeHash($file)).Replace('-', '').ToLowerInvariant()
    } finally {
        $file.Dispose()
    }
}

function Assert-Plain([string]$path) {
    if (([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Linked update path: $path"
    }
}

# The path list is deliberately narrower than the contents of the installation.
# In particular, the optional import-*/ directories and saves are never managed.
$playerPattern = @'
(?x) \A (?:
    Play\.exe | (?:Play|Update)\.cmd | ai_translation_prompt\.md | START-HERE\.html | update\.json
  | app/ (?:
        project\.godot | LICENSE | third_party/ymfm/LICENSE
      | docs/(?:language-placeholder\.json|scene\.md|translation\.html|showcase/language-settings\.webp)
      | src/(?:ui/)?[a-zA-Z0-9_-]+\.(?:gd|tscn|tres|gdshader)
      | src/ui/(?:ja\.json|extra\.jsonl|brass-frame\.png|harbor-engravings\.png|carrack\.(?:png|ico))
      | art/rooms/[0-9]+/[a-z_]+\.webp
      | tools/ (?:
            (?:resource_codecs/)?[a-zA-Z0-9_]+\.py | resource_codecs/LICENSE | ym2203-render\.exe
          | (?:import_format|runtime)\.json | (?:start|update|check_player)\.ps1 | check_starter\.gd
        )
      | \.godot/global_script_class_cache\.cfg
      | \.runtime/(?:base\.json|win-base/(?:
            godot\.exe | kit\.ps1 | licenses/(?:NOTICE|Godot-COPYRIGHT|Godot-LICENSE)\.txt
        ))
    )
) \z
'@

function Get-PlayerPath([string]$root, [string]$name) {
    if ($name -cnotmatch $playerPattern -or
        $name -match '(?:^|/)(?:con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|/)') {
        throw "Unsupported player file: $name"
    }
    $path = $root
    foreach ($part in $name.Split('/')) {
        $path = [IO.Path]::Combine($path,$part)
        if ([IO.File]::Exists($path) -or [IO.Directory]::Exists($path)) { Assert-Plain $path }
    }
    return $path
}

function Read-Index([string]$root, [switch]$Existing) {
    $index = Get-PlayerPath $root 'update.json'
    if (![IO.File]::Exists($index) -or (Get-Item -LiteralPath $index).Length -gt 2MB) {
        throw "Missing or oversized update manifest: $root"
    }
    $json = [IO.File]::ReadAllText($index)
    $doc = $json | ConvertFrom-Json
    $legacy = $Existing -and $doc.schema -ceq 'starter-update-v1'
    if ((!$legacy -and $doc.schema -cne 'starter-base-v1') -or $doc.version -cnotmatch $versionPattern -or
        $doc.commit -cnotmatch '^[0-9a-f]{40,64}\z' -or $doc.files -isnot [PSCustomObject]) {
        throw 'Incompatible player manifest.'
    }
    $files = @{}
    foreach ($prop in $doc.files.PSObject.Properties) {
        $name = $prop.Name
        $null = Get-PlayerPath $root $name
        if ($files.ContainsKey($name) -or $name -eq 'update.json' -or $prop.Value -cnotmatch '^[a-f0-9]{64}\z') {
            throw "Invalid manifest entry: $name"
        }
        if ($legacy -and $name -match '^Play\.exe$|^app/\.(runtime|godot)/') {
            throw "Unexpected legacy runtime entry: $name"
        }
        if (!$legacy -and $name -match '\.py$|/ym2203-render\.exe$|/start\.ps1$') {
            throw "Importer found in Base: $name"
        }
        $files[$name] = $prop.Value
    }
    if ([regex]::Matches($json,'"\s*:').Count -ne $files.Count + 4) { throw 'Unexpected or duplicate manifest fields.' }
    $required = @('Play.cmd','Update.cmd','app/project.godot','app/tools/update.ps1','app/src/main.tscn',
                  'app/src/steam_import.tscn','app/tools/runtime.json','app/src/ui/ja.json','app/src/ui/extra.jsonl')
    if (!$legacy) {
        $required += @('Play.exe','app/.runtime/base.json','app/.runtime/win-base/godot.exe','app/.runtime/win-base/kit.ps1',
                       'app/.godot/global_script_class_cache.cfg','app/tools/check_player.ps1','app/tools/check_starter.gd',
                       'app/tools/import_format.json','app/src/ui/tool_kit.tscn','app/src/ui/update_panel.gd',
                       'app/src/ui/update_panel.tscn','app/LICENSE','app/.runtime/win-base/licenses/NOTICE.txt',
                       'app/.runtime/win-base/licenses/Godot-COPYRIGHT.txt','app/.runtime/win-base/licenses/Godot-LICENSE.txt')
    }
    foreach ($name in $required) {
        if (!$files.ContainsKey($name)) { throw "Missing required player file: $name" }
    }
    $files['update.json'] = Get-Checksum $index
    return @{Files=$files; Version=$doc.version; Legacy=$legacy}
}

function Test-Inventory([string]$root, $files) {
    $size = 0L
    foreach ($name in $files.Keys) {
        $path = Get-PlayerPath $root $name
        if (![IO.File]::Exists($path)) { throw "Missing player file: $path" }
        $size += [IO.FileInfo]::new($path).Length
        if ($size -gt $maxUnpacked -or (Get-Checksum $path) -cne $files[$name]) {
            throw "Oversized or modified player file: $path"
        }
    }
}

function Test-Version([string]$root, [string]$expected) {
    $project = [IO.File]::ReadAllText((Get-PlayerPath $root 'app/project.godot'))
    $number = [regex]::Matches($project,'(?m)^config/version="([^"]+)"\r?$')
    if ($project -cnotmatch '(?m)^config/name="Daikoukai2 Starter"\r?$' -or
        $number.Count -ne 1 -or $number[0].Groups[1].Value -cne $expected) {
        throw 'The player identity or version does not match the manifest.'
    }
}

function Copy-Inventory([string]$from, [string]$to, $files) {
    foreach ($name in $files.Keys) {
        $item = Get-PlayerPath $to $name
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($item)) | Out-Null
        [IO.File]::Copy((Get-PlayerPath $from $name), $item)
    }
    Test-Inventory $to $files
}

function Expand-Base([string]$path, [string]$stage) {
    Assert-Plain $path
    if ([IO.FileInfo]::new($path).Length -gt 256MB -or (Get-Checksum $path) -cne $Digest) {
        throw 'The downloaded Base ZIP failed verification.'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $prefix = "Daikoukai2-Starter-v$Version/"
    $archive = [IO.Compression.ZipFile]::OpenRead($path)
    $seen = @{}
    $total = 0L
    try {
        foreach ($entry in $archive.Entries) {
            $total += $entry.Length
            if (!$entry.FullName.StartsWith($prefix,[StringComparison]::Ordinal) -or $total -gt $maxUnpacked -or
                (($entry.ExternalAttributes -shr 16) -band 0xf000) -eq 0xa000) {
                throw 'Invalid Base ZIP structure or size.'
            }
            $name = $entry.FullName.Substring($prefix.Length)
            if ($seen.ContainsKey($name)) { throw "Duplicate entry: $name" }
            $seen[$name] = $true
            $dest = Get-PlayerPath $stage $name
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest)
        }
    } finally {
        $archive.Dispose()
    }
    $index = Read-Index $stage
    if ($index.Version -cne $Version -or $index.Files.Count -ne $seen.Count) { throw 'Unexpected Base ZIP contents.' }
    Test-Inventory $stage $index.Files
    return $index
}

# Verify the old and new inventories first. Replacement files, backup and
# recovery marker are all on the target volume.
function Install-Files([string]$stage, $files, $retire) {
    foreach ($name in $retire.Keys) {
        if ($files.ContainsKey($name)) { continue }
        $path = Get-PlayerPath $Target $name
        if ([IO.File]::Exists($path)) {
            if ((Get-Checksum $path) -cne $retire[$name]) { throw "Refusing to retire a modified file: $name" }
            [IO.File]::Move($path, (Join-Path $work ([IO.Path]::GetRandomFileName())))
        }
    }
    foreach ($name in $files.Keys) {
        $dest = Get-PlayerPath $Target $name
        $item = Get-PlayerPath $stage $name
        if ([IO.File]::Exists($dest)) {
            $current = Get-Checksum $dest
            if ($current -ceq $files[$name]) { continue }
            if ($current -cne $retire[$name]) { throw "File changed during update: $name" }
            [IO.File]::Replace($item, $dest, (Join-Path $work ([IO.Path]::GetRandomFileName())))
        } else {
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
            [IO.File]::Move($item, $dest)
        }
    }
    Test-Inventory $Target $files
}

function Restore-Player {
    Assert-Plain $marker
    $state = [IO.File]::ReadAllText($marker) | ConvertFrom-Json
    if ($state.backup -cnotmatch '^\.backup-[0-9]+\.[0-9]+\.[0-9]+-[a-zA-Z0-9_.-]+\z') {
        throw 'Invalid recovery folder.'
    }
    $backup = Join-Path $Target $state.backup
    Assert-Plain $backup
    $old = @{}
    $new = @{}
    foreach ($set in 'old','new') {
        $map = if ($set -eq 'old') { $old } else { $new }
        foreach ($prop in $state.$set.PSObject.Properties) {
            $null = Get-PlayerPath $Target $prop.Name
            if ($prop.Value -cnotmatch '^[a-f0-9]{64}\z') { throw 'Invalid recovery checksum.' }
            $map[$prop.Name] = $prop.Value
        }
        if (!$map.ContainsKey('app/project.godot')) { throw 'Incomplete recovery manifest.' }
    }
    $stage = Join-Path $work 'restore'
    Copy-Inventory $backup $stage $old
    Install-Files $stage $old $new
    [IO.File]::Move($marker, (Join-Path $backup 'restored.json'))
    Write-Host 'The previous player files have been restored.'
}

function Install-Base {
    if ([IO.File]::Exists($marker)) {
        Restore-Player
        return
    }
    $previous = Read-Index $Target -Existing
    $old = $previous.Files
    Test-Inventory $Target $old
    Test-Version $Target $previous.Version
    $stage = Join-Path $work 'incoming'
    if ($WaitFor) {
        $download = Join-Path $runtime "update-$WaitFor.zip"
        $incoming = Expand-Base $download $stage
        [IO.File]::Move($download, (Join-Path $work 'download.zip'))
    } else {
        $incoming = Read-Index $source
        Test-Inventory $source $incoming.Files
        Copy-Inventory $source $stage $incoming.Files
    }
    $new = $incoming.Files
    Test-Version $stage $incoming.Version
    if ([version]$incoming.Version -le [version]$previous.Version) {
        throw "Select a newer player. Installed $($previous.Version), selected $($incoming.Version)."
    }
    foreach ($name in $new.Keys) {
        if ($old.ContainsKey($name)) { continue }
        $path = Get-PlayerPath $Target $name
        if (![IO.File]::Exists($path) -and ![IO.Directory]::Exists($path)) { continue }
        # Early editor-based releases generated this engine-owned file on first use.
        if ($previous.Legacy -and $name -ceq 'app/.godot/global_script_class_cache.cfg' -and [IO.File]::Exists($path)) {
            $old[$name] = Get-Checksum $path
        } else {
            throw "An unmanaged file already exists: $name"
        }
    }
    Write-Host "Checking Base $($previous.Version) -> $($incoming.Version)..."
    Test-BasePlayer $stage $work
    Test-Inventory $stage $new
    $backupName = ".backup-$($previous.Version)-$([IO.Path]::GetRandomFileName())"
    $backup = Join-Path $Target $backupName
    $saved = Join-Path $work 'previous'
    Copy-Inventory $Target $saved $old
    [IO.Directory]::Move($saved, $backup)
    $record = @{backup=$backupName; old=$old; new=$new} | ConvertTo-Json -Compress -Depth 5
    $pending = Join-Path $work 'record.json'
    [IO.File]::WriteAllText($pending,$record)
    if ([IO.File]::ReadAllText($pending) -cne $record) { throw 'Could not save the recovery record.' }
    [IO.File]::Move($pending, $marker)
    try {
        Install-Files $stage $new $old
        Test-BasePlayer $Target $work -Installed
        [IO.File]::Move($marker, (Join-Path $backup 'restore.json'))
    } catch {
        Write-Host "Installation interrupted. $_"
        Restore-Player
        throw
    }
    Write-Host "Installed Base $($incoming.Version). Reopen Play.exe in $Target."
    Write-Host "Backup: $backup"
}

try {
    if (![Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
        throw 'The starter requires Windows x64.'
    }
    if ($WaitFor) {
        if ($Target -or $WaitFor -lt 1 -or $Version -cnotmatch $versionPattern -or $Digest -cnotmatch '^[a-f0-9]{64}\z') {
            throw 'Invalid update request.'
        }
        $Target = $source
        $game = Get-Process -Id $WaitFor -ErrorAction SilentlyContinue
        if ($game -and !$game.WaitForExit(120000)) { throw 'Close the game before updating.' }
    } elseif ($Version -or $Digest) {
        throw 'Use the in-game updater to install a download.'
    } elseif (!$Target) {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Select the previous Starter folder. Close the game first.'
        $dialog.ShowNewFolderButton = $false
        try {
            if ($dialog.ShowDialog() -ne 'OK') { exit 0 }
            $Target = $dialog.SelectedPath
        } finally {
            $dialog.Dispose()
        }
    }
    $Target = (Get-Item -LiteralPath $Target).FullName.TrimEnd('\')
    if (!$WaitFor -and (($Target + '\').StartsWith($source + '\',[StringComparison]::OrdinalIgnoreCase) -or
        ($source + '\').StartsWith($Target + '\',[StringComparison]::OrdinalIgnoreCase))) {
        throw 'Extract the Base ZIP separately and select the older player folder.'
    }
    if ((Test-Path -LiteralPath "$Target\.git") -or (Test-Path -LiteralPath "$Target\app\.git")) {
        throw 'Select an extracted player, not a source checkout.'
    }
    $runtime = Join-Path $Target 'app\.runtime'
    $marker = Join-Path $runtime 'update.pending'
    foreach ($directory in @($Target,"$Target\app",$runtime)) { Assert-Plain $directory }
    if (![IO.File]::Exists("$runtime\setup.lock")) { throw 'Select a previously started player folder.' }
    Assert-Plain "$runtime\setup.lock"
    $lock = [IO.File]::Open("$runtime\setup.lock", 'Open', 'ReadWrite', 'None')
    foreach ($process in Get-Process -Name godot -ErrorAction SilentlyContinue) {
        if ($process.Path -and $process.Path.StartsWith("$runtime\", [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Close all games using this folder before updating.'
        }
    }
    $temp = Join-Path $Target ('.stage-' + [IO.Path]::GetRandomFileName())
    if (Test-Path -LiteralPath $temp) { throw 'The staging directory already exists.' }
    $work = [IO.Directory]::CreateDirectory($temp).FullName
    Install-Base
    $result = 0
} catch {
    Write-Host "Update failed. $_"
} finally {
    $sha.Dispose()
    if ($lock) { $lock.Dispose() }
    if ($work -and [IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work, $true) }
}
if ($WaitFor -and ![Console]::IsInputRedirected) {
    if ($result -eq 0) { Start-Sleep -Seconds 5 }
    else { Read-Host 'Press Enter to close this window' }
}
exit $result
