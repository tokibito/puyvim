# Tests install.ps1 with a made-up release on disk. Needs neither the network nor a build.
# For Windows PowerShell 5.1; also runs in PowerShell 7 on Linux
$ErrorActionPreference = 'Stop'
$windows = $env:OS -eq 'Windows_NT'
$shell = (Get-Process -Id $PID).Path
$script = Join-Path (Split-Path $PSScriptRoot) 'install.ps1'
$work = Join-Path ([System.IO.Path]::GetTempPath()) "puyvim-test-$([Guid]::NewGuid())"
$env:PUYVIM_RELEASES_URL = "$work/releases"
$env:PUYVIM_INSTALL_DIR = Join-Path $work "it's my folder"
$env:PUYVIM_VERSION = ''
$env:PUYVIM_SILENT = ''
$env:PUYVIM_ARCH = 'x64'
$program = Join-Path $env:PUYVIM_INSTALL_DIR 'puyvim.exe'
$launcher = Join-Path $env:PUYVIM_INSTALL_DIR 'pim.cmd'

function Check([bool] $Condition, [string] $What) {
    if (-not $Condition) { throw "FAILED: $What`n$script:log" }
}

function New-Release([string] $Folder, [string] $Version) {
    $out = "$work/releases/$Folder"
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    $sums = ''
    foreach ($arch in 'x64', 'arm64') {
        $name = "puyvim-windows-$arch"
        New-Item -ItemType Directory -Force -Path "$work/$name" | Out-Null
        [System.IO.File]::WriteAllText("$work/$name/puyvim.exe", "$arch $Version")
        Compress-Archive -Force -Path "$work/$name" -DestinationPath "$out/$name.zip"
        $hash = (Get-FileHash -Algorithm SHA256 "$out/$name.zip").Hash.ToLowerInvariant()
        $sums += "$hash  $name.zip`n"
    }
    [System.IO.File]::WriteAllText("$out/SHA256SUMS", $sums)
}

# As users run it, with the policy that Windows has by default. True if it succeeds
function Install {
    $policy = if ($windows) { @('-ExecutionPolicy', 'Restricted') } else { @() }
    $command = "[System.IO.File]::ReadAllText('$script') | Invoke-Expression"
    # Windows PowerShell 5.1 makes an error of each line on the redirected standard error
    $ErrorActionPreference = 'Continue'
    $script:log = & $shell -NoProfile @policy -Command $command 2>&1 | Out-String -Width 1000
    return $LASTEXITCODE -eq 0
}

function Test-Content([string] $Path, [string] $Expected) {
    return [System.IO.File]::ReadAllText($Path) -eq $Expected
}

try {
    New-Release 'latest/download' '2.0.0'
    New-Release 'download/v1.0.0' '1.0.0'

    $env:PUYVIM_VERSION = '1.0.0'
    Check (Install) 'install a version'
    Check (Test-Content $program 'x64 1.0.0') 'the version asked for is there'
    Check ([System.IO.File]::ReadAllText($launcher).Contains('puyvim.exe')) 'pim is there'
    Check ($log.Contains('is not in PATH')) 'say that the folder is not in PATH'
    $env:PUYVIM_VERSION = ''
    $path = $env:PATH
    $env:PATH += [System.IO.Path]::PathSeparator + $env:PUYVIM_INSTALL_DIR
    if ($windows) {
        # As a running program does
        $busy = [System.IO.File]::Open($program, 'Open', 'Read', 'Read, Delete')
    }
    Check (Install) 'update to the latest'
    if ($windows) { $busy.Dispose() }
    Check (Test-Content $program 'x64 2.0.0') 'the latest version is there'
    Check (-not $log.Contains('PATH') -and -not $log.Contains('another')) 'say nothing of PATH and pim when they are right'
    $env:PUYVIM_SILENT = '1'
    Check (Install) 'install silently'
    Check (-not $log.Trim()) 'print nothing when silent'
    $env:PUYVIM_SILENT = ''
    $env:PATH = $path

    $env:PUYVIM_ARCH = 'arm64'
    Check (Install) 'install for arm64'
    Check (Test-Content $program 'arm64 2.0.0') 'the program for arm64 is there'
    $env:PUYVIM_ARCH = 'mips'
    Check (-not (Install)) 'refuse another processor'
    $env:PUYVIM_ARCH = 'arm64'

    [System.IO.File]::WriteAllText($launcher, 'other')
    Check (Install) 'install beside another pim'
    Check (Test-Content $launcher 'other') 'leave another pim alone'
    Check ($log.Contains('another one')) 'say that there is another pim'

    New-Release 'latest/download' '3.0.0'
    $stream = [System.IO.File]::Open("$work/releases/latest/download/puyvim-windows-arm64.zip", 'Append')
    $stream.WriteByte(0)
    $stream.Dispose()
    Check (-not (Install)) 'refuse a wrong hash'
    Check ($log.Contains('nothing was installed')) 'say that the hash is wrong'
    $env:PUYVIM_VERSION = '9.9.9'
    Check (-not (Install)) 'refuse a version that does not exist'
    Check (Test-Content $program 'arm64 2.0.0') 'keep the old version after a failure'
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'install.ps1: all passed'
# Not the exit code of the last try, which had to fail
exit 0
