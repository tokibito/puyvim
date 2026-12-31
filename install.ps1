# Installs puyvim, and its short name `pim`, from the releases on GitHub, on Windows (x64 and Arm64):
#
#     irm https://raw.githubusercontent.com/tokibito/puyvim/main/install.ps1 | iex
#
# Environment variables:
#   PUYVIM_VERSION       the version to install, such as `0.1.0`; the latest by default
#   PUYVIM_INSTALL_DIR   where to put the program; `%LOCALAPPDATA%\Programs\puyvim` by default
#   PUYVIM_SILENT        `1` shows only errors
#   PUYVIM_ARCH          `x64` or `arm64`, for tests
#   PUYVIM_RELEASES_URL  where to download from instead of GitHub (a URL or a folder), for tests
#
# Run it again to update. It needs no administrator, changes no settings, and leaves another program named `pim`
# alone. Works in Windows PowerShell 5.1 and PowerShell 7.

# In a block, as `iex` would leave the variables and functions in the user's session
& {
    $ErrorActionPreference = 'Stop'
    # The progress bar makes downloads very slow in Windows PowerShell 5.1
    $ProgressPreference = 'SilentlyContinue'

    function Say([string] $Message) {
        if ($env:PUYVIM_SILENT -ne '1') { Write-Host "puyvim-install: $Message" }
    }

    # Not `exit`, which would close the user's terminal
    function Fail([string] $Message) {
        throw "puyvim-install: error: $Message"
    }

    function Get-File([string] $From, [string] $To) {
        try {
            if ($From -match '^https?://') {
                Invoke-WebRequest -UseBasicParsing -Uri $From -OutFile $To
            } else {
                Copy-Item -LiteralPath $From -Destination $To
            }
        } catch {
            Fail "cannot download ${From}: $($_.Exception.Message)"
        }
    }

    function Get-Sha256([string] $Path) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $stream = [System.IO.File]::OpenRead($Path)
        try {
            return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant()
        } finally {
            $stream.Dispose()
            $sha.Dispose()
        }
    }

    $arch = $env:PUYVIM_ARCH
    if (-not $arch) {
        # An emulated x64 process on Arm sees AMD64 in its environment, but not in the registry
        $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
        $found = (Get-ItemProperty -LiteralPath $key -Name PROCESSOR_ARCHITECTURE).PROCESSOR_ARCHITECTURE
        $arch = switch ($found) { 'ARM64' { 'arm64' } 'AMD64' { 'x64' } default { $found } }
    }
    if ('x64', 'arm64' -notcontains $arch) { Fail "there is no release for '$arch'" }

    # GitHub needs TLS 1.2, which Windows PowerShell 5.1 may not offer by default
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $url = if ($env:PUYVIM_RELEASES_URL) { $env:PUYVIM_RELEASES_URL } else { 'https://github.com/tokibito/puyvim/releases' }
    $url += if ($env:PUYVIM_VERSION) { '/download/v' + ($env:PUYVIM_VERSION -replace '^v', '') } else { '/latest/download' }
    $folder = if ($env:PUYVIM_INSTALL_DIR) { $env:PUYVIM_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'Programs\puyvim' }
    $name = "puyvim-windows-$arch"
    $archive = "$name.zip"

    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "puyvim-install-$([Guid]::NewGuid())"
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        Say "downloading $url/$archive"
        $sums = Join-Path $tmp 'SHA256SUMS'
        $file = Join-Path $tmp $archive
        Get-File "$url/SHA256SUMS" $sums
        Get-File "$url/$archive" $file
        $want = ''
        foreach ($line in [System.IO.File]::ReadAllLines($sums)) {
            $hash, $listed = $line -split '\s+', 2
            if ($listed -eq $archive) { $want = $hash }
        }
        if (-not $want) { Fail "SHA256SUMS of the release does not list $archive" }
        $got = Get-Sha256 $file
        if ($got -ne $want) { Fail "the SHA-256 of $archive is '$got' instead of '$want'; nothing was installed, try again" }
        Expand-Archive -LiteralPath $file -DestinationPath $tmp

        $folder = (New-Item -ItemType Directory -Force -Path $folder).FullName
        $program = Join-Path $folder 'puyvim.exe'
        $old = Join-Path $folder 'puyvim.old.exe'
        # A running program can neither be overwritten nor deleted, but it can be renamed
        Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $program) {
            try {
                Move-Item -LiteralPath $program -Destination $old
            } catch {
                Fail "cannot replace $program; close every puyvim and try again"
            }
        }
        try {
            Move-Item -LiteralPath (Join-Path $tmp "$name/puyvim.exe") -Destination $program
        } catch {
            if (Test-Path -LiteralPath $old) { Move-Item -LiteralPath $old -Destination $program }
            throw
        }
        Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    Say "installed $program"

    $launcher = Join-Path $folder 'pim.cmd'
    $text = "@`"%~dp0puyvim.exe`" %*`r`n"
    $isOurs = { param($Path) (Test-Path -LiteralPath $Path) -and [System.IO.File]::ReadAllText($Path) -eq $text }
    if (-not (& $isOurs $launcher)) {
        $other = if (Test-Path -LiteralPath $launcher) {
            $launcher
        } else {
            Get-Command pim -CommandType Application -ErrorAction SilentlyContinue |
                ForEach-Object { $_.Path } | Where-Object { -not (& $isOurs $_) } | Select-Object -First 1
        }
        if ($other) {
            Say "did not make the short name pim, because there is another one: $other. Use puyvim"
        } else {
            [System.IO.File]::WriteAllText($launcher, $text)
            Say "made its short name $launcher"
        }
    }
    if (($env:PATH -split [System.IO.Path]::PathSeparator) -notcontains $folder) {
        Say "$folder is not in PATH. To add it for your user, run this and open a new terminal:"
        Say "  [Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path', 'User') + ';$folder', 'User')"
    }
}
