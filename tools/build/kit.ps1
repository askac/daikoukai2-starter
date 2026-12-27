# Runs only on an explicit import, diagnostic or cleanup request.
param([Parameter(Mandatory)][ValidateSet('Check','Recheck','Local','Download','Recycle')][string]$Action)
$ErrorActionPreference = 'Stop'
$runtime = Split-Path -Parent $PSScriptRoot
$app = Split-Path -Parent $runtime
$player = Split-Path -Parent $app
$stage = $null
$lock = $null
$exitCode = 1

function Assert-LocalFolder([string]$path) {
    $attributes = [IO.File]::GetAttributes($path)
    if (-not ($attributes -band [IO.FileAttributes]::Directory) -or
        ($attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Expected an ordinary local folder: $path"
    }
}

function Test-Contents([string]$path, [string]$digest) {
    $inputFile = [IO.File]::OpenRead($path)
    try {
        $actual = [BitConverter]::ToString($sha.ComputeHash($inputFile)).Replace('-', '')
        return $actual -eq $digest
    } finally {
        $inputFile.Dispose()
    }
}

function Test-KitTree([string]$path, [string]$relative) {
    Assert-LocalFolder $path
    foreach ($file in [IO.Directory]::EnumerateFileSystemEntries($path)) {
        $name = $relative + '/' + [IO.Path]::GetFileName($file)
        $attr = [IO.File]::GetAttributes($file)
        if ($attr -band [IO.FileAttributes]::ReparsePoint) { throw "Linked tool entry: $name" }
        if ($attr -band [IO.FileAttributes]::Directory) {
            if (!$directories.Contains($name)) { throw "Unexpected tool folder: $name" }
            Test-KitTree $file $name
        } elseif (!$expected.ContainsKey($name)) {
            throw "Unexpected tool file: $name"
        } elseif (Test-Contents $file $expected[$name]) {
            $expected.Remove($name)
        }
    }
}

function Test-Kit([string]$path) {
    $expected = @{}
    $directories = [Collections.Generic.HashSet[string]]::new()
    foreach ($entry in $manifest.files.PSObject.Properties) {
        if (!$entry.Name.StartsWith($homeName + '/')) { continue }
        $expected[$entry.Name] = $entry.Value
        $parent = $entry.Name
        while ($parent.Contains('/')) {
            $parent = $parent.Substring(0, $parent.LastIndexOf('/'))
            if (!$directories.Add($parent)) { break }
        }
    }
    if (!$expected.ContainsKey("$homeName/tools/python.exe")) { throw 'Incomplete tool manifest.' }
    Test-KitTree $path $homeName
    return $expected.Count -eq 0
}

function Get-KitArchive([string]$method) {
    $local = Join-Path $player $kit.asset
    if ($method -eq 'Local') { return $local }
    if ($method -ne 'Download') { throw 'Import tools are missing. Choose import to install them.' }
    $archive = Join-Path $stage 'tools.zip'
    $url = "https://github.com/askac/daikoukai2-starter/releases/download/$tag/$($kit.asset)"
    Add-Type -AssemblyName System.Net.Http
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $client = [Net.Http.HttpClient]::new()
    try {
        $client.Timeout = [TimeSpan]::FromMinutes(10)
        $client.MaxResponseContentBufferSize = $kit.bytes
        $bytes = $client.GetByteArrayAsync($url).GetAwaiter().GetResult()
        if ($bytes.Length -ne $kit.bytes) { throw 'Incomplete tool download.' }
        [IO.File]::WriteAllBytes($archive, $bytes)
    } finally {
        $client.Dispose()
    }
    return $archive
}

$sha = [Security.Cryptography.SHA256]::Create()
try {
    foreach ($path in @($app, $runtime, $PSScriptRoot)) { Assert-LocalFolder $path }
    # Play.exe pins the kit inventory, helper, engine and runtime spec.
    $check = Start-Process -FilePath "$player\Play.exe" -ArgumentList '-Check' -Wait -PassThru
    if ($check.ExitCode -ne 0) { throw 'Player check failed. Check the ZIP, folder access and any running update.' }
    $lock = [IO.File]::Open("$runtime\setup.lock", 'Open', 'ReadWrite', 'None')
    if ([IO.File]::Exists("$runtime\update.pending")) { throw 'Restore the interrupted update first.' }
    $manifest = [IO.File]::ReadAllText("$runtime\base.json") | ConvertFrom-Json
    $spec = [IO.File]::ReadAllText("$app\tools\runtime.json") | ConvertFrom-Json
    $kit = $manifest.kit
    $homeName = $kit.folder
    if ($homeName -cnotmatch '^import-[0-9a-f]{16}$' -or
        $kit.asset -cnotmatch '^Daikoukai2-Starter-(v\d+\.\d+\.\d+)-windows-x64-tools\.zip$') {
        throw 'Invalid tool manifest.'
    }
    $tag = $Matches[1]
    $dest = Join-Path $runtime $homeName
    $options = @('--base', '--prepare-only')
    $location = $dest
    $present = [IO.Directory]::Exists($dest)
    $complete = $present -and (Test-Kit $dest)
    if ($complete) {
        if ($Action -ne 'Recheck') { $options = @('--base', '--ensure-only') }
        if ($Action -eq 'Recycle') {
            Add-Type -AssemblyName Microsoft.VisualBasic
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($dest, 'OnlyErrorDialogs', 'SendToRecycleBin', 'ThrowException')
            if ([IO.Directory]::Exists($dest)) { throw 'Import tools are still present.' }
            exit 0
        }
    } else {
        if ($Action -notin 'Local','Download') {
            # Only an absent or incomplete managed kit can request installation.
            if ($Action -eq 'Check') { $exitCode = 2 }
            throw 'Import tools are missing or incomplete.'
        }
        $stagingPath = Join-Path $runtime ('kit-' + [IO.Path]::GetRandomFileName())
        if (Test-Path -LiteralPath $stagingPath) { throw 'Tool staging directory already exists.' }
        $stage = [IO.Directory]::CreateDirectory($stagingPath).FullName
        $archive = Get-KitArchive $Action
        if ((Get-Item -LiteralPath $archive).Length -ne $kit.bytes -or !(Test-Contents $archive $kit.sha256)) {
            throw 'Tool ZIP checksum mismatch. The archive was not opened.'
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, $stage)
        $location = Join-Path $stage $homeName
        if (!(Test-Kit $location)) { throw 'Incomplete tool archive.' }
        $options += @('--kit-stage', $stage)
    }
    $python = Join-Path $location 'tools\python.exe'
    if (!(Test-Contents $python $spec.python.exe)) { throw 'Changed private interpreter.' }
    $env:DAIKOUKAI2_BASE_APP = $app
    & $python -I -B -X utf8 -u "$location\tools\starter.py" @options
    if ($LASTEXITCODE -ne 0) { throw 'The importer or player compatibility check failed.' }
    if (![IO.File]::Exists("$dest\tools\python.exe") -or ![IO.File]::Exists("$runtime\import.json")) {
        throw 'The verified tools were not installed.'
    }
    $exitCode = 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
} finally {
    $sha.Dispose()
    if ($stage -and [IO.Directory]::Exists($stage)) { [IO.Directory]::Delete($stage, $true) }
    if ($lock) { $lock.Dispose() }
}
exit $exitCode
