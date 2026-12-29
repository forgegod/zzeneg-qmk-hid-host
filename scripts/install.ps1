param(
    [string]$Version = $env:QMK_HID_HOST_VERSION,
    [string]$InstallDir = $env:QMK_HID_HOST_DIR,
    [switch]$AddToStartup = ($env:QMK_HID_HOST_ADD_TO_STARTUP -in '1','true','yes'),
    [switch]$DryRun = ($env:QMK_HID_HOST_DRY_RUN -in '1','true','yes'),
    [switch]$Uninstall = ($env:QMK_HID_HOST_UNINSTALL -in '1','true','yes'),
    [string]$BaseUrl = $env:QMK_HID_HOST_BASE_URL
)

# Limit preference changes and helper functions to this scope when run through iex.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $arch = $env:PROCESSOR_ARCHITEW6432
    if (!$arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    if ([Environment]::OSVersion.Platform -ne 'Win32NT' -or $arch -ne 'AMD64') {
        throw 'This installer requires Windows x86_64.'
    }
    if (!$Version) { $Version = 'latest' }
    if (!$BaseUrl) { $BaseUrl = 'https://github.com/forgegod/zzeneg-qmk-hid-host/releases/download' }
    if (!$InstallDir) { $InstallDir = Join-Path $env:LOCALAPPDATA 'qmk-hid-host\bin' }
    $bin = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallDir).TrimEnd('\')
    if (!$bin -or $bin.EndsWith(':') -or $bin.Contains(';')) { throw 'Choose a bin directory without semicolons.' }
    $pathMarker = Join-Path $bin '.qmk-hid-host-path'
    $configDir = Join-Path $env:APPDATA 'qmk-hid-host'
    $config = Join-Path $configDir 'qmk-hid-host.json'
    $startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    $link = Join-Path $startup 'qmk-hid-host.lnk'
    $programs = 'qmk-hid-host.exe', 'qmk-hid-host.silent.exe'

    function Update-UserPath {
        # A custom bin directory might have been on PATH before installation.
        if ($Uninstall -and ![IO.File]::Exists($pathMarker)) { return }
        # Keep references such as %USERPROFILE% intact in expandable values.
        $key = Get-Item -LiteralPath 'HKCU:\Environment'
        $current = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $remaining = @($current -split ';' | Where-Object {
            [Environment]::ExpandEnvironmentVariables($_.Trim('"')).TrimEnd('\') -ne $bin
        })
        if ($Uninstall) {
            $updated = $remaining -join ';'
        } elseif ($remaining.Count -lt ($current -split ';').Count) {
            return
        } else {
            $updated = if ($current) { "$current;$bin" } else { $bin }
            if (![IO.File]::Exists($pathMarker)) {
                [IO.File]::Open($pathMarker, 'CreateNew').Dispose()
            }
        }
        if ($updated -cne $current) {
            Set-ItemProperty -LiteralPath 'HKCU:\Environment' -Name Path -Value $updated
        }
        if ($Uninstall) { [IO.File]::Delete($pathMarker) }
    }

    if ($Uninstall) {
        Write-Output "Remove binaries in $bin, User PATH entry and Startup shortcut. Keep $config."
        if ($DryRun) { return }
        foreach ($name in $programs) {
            $program = Join-Path $bin $name
            if ([IO.File]::Exists($program)) { [IO.File]::Delete($program) }
        }
        if ([IO.File]::Exists($link)) { [IO.File]::Delete($link) }
        Update-UserPath
        return
    }

    if ($Version -cnotmatch '\A(latest|v[0-9]+\.[0-9]+\.[0-9]+)\z') {
        throw 'Expected latest or vX.Y.Z'
    }
    $archive = 'qmk-hid-host-windows-x86_64.zip'
    $url = "$($BaseUrl.TrimEnd('/'))/$Version"
    Write-Output "Verify $url/$archive against SHA256SUMS.txt and install to $bin"
    if ($DryRun) {
        Write-Output "Dry run: update User PATH and create $config only if absent."
        if ($AddToStartup) { Write-Output "Create $link" }
        return
    }

    $temp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
    [void][IO.Directory]::CreateDirectory($temp)
    try {
        foreach ($name in 'SHA256SUMS.txt', $archive) {
            $source = [uri]"$url/$name"
            $target = Join-Path $temp $name
            if ($source.IsFile) {
                [IO.File]::Copy($source.LocalPath, $target)
            } elseif ($source.Scheme -in 'http','https') {
                Invoke-WebRequest -UseBasicParsing -Uri $source -OutFile $target
            } else {
                throw 'Expected an HTTPS, HTTP or file URL.'
            }
        }

        $zip = Join-Path $temp $archive
        $lines = Get-Content -LiteralPath (Join-Path $temp 'SHA256SUMS.txt')
        $entries = @($lines | Where-Object { ($_ -split '\s+')[1] -ceq $archive })
        $pattern = '^([0-9a-fA-F]{64})  ' + [regex]::Escape($archive) + '$'
        if ($entries.Count -ne 1 -or $entries[0] -cnotmatch $pattern) {
            throw "Missing, duplicate or invalid SHA-256 entry for $archive"
        }
        $expected = $Matches[1]
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected) {
            throw "SHA-256 mismatch for $archive"
        }

        $payload = Join-Path $temp 'payload'
        Expand-Archive -LiteralPath $zip -DestinationPath $payload
        foreach ($name in $programs + 'qmk-hid-host.json') {
            if (![IO.File]::Exists((Join-Path $payload $name))) { throw "Missing $name in archive" }
        }
        [void][IO.Directory]::CreateDirectory($bin)
        [void][IO.Directory]::CreateDirectory($configDir)
        if (![IO.File]::Exists($config)) {
            [IO.File]::Copy((Join-Path $payload 'qmk-hid-host.json'), $config, $false)
        }
        foreach ($name in $programs) {
            [IO.File]::Copy((Join-Path $payload $name), (Join-Path $bin $name), $true)
        }
        Update-UserPath
        if ($AddToStartup) {
            [void][IO.Directory]::CreateDirectory($startup)
            $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
            $shortcut.TargetPath = Join-Path $bin 'qmk-hid-host.silent.exe'
            $shortcut.Arguments = '-c "' + $config + '"'
            $shortcut.WorkingDirectory = $configDir
            $shortcut.Save()
        }
    } finally {
        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    Write-Output "Sign out and back in for PATH. Run qmk-hid-host -p to check the PID (e.g. 0x615e for ZMK)."
    Write-Output "Edit $config and test before enabling silent startup with -AddToStartup:"
    Write-Output ('& "' + $bin + '\qmk-hid-host.exe" -c "' + $config + '"')
}
