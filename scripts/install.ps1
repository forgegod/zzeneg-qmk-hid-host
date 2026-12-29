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
    foreach ($option in 'ADD_TO_STARTUP', 'DRY_RUN', 'UNINSTALL') {
        $variable = "QMK_HID_HOST_$option"
        $value = [Environment]::GetEnvironmentVariable($variable)
        if ($value -and $value -notin '1','true','yes','0','false','no') {
            throw "Invalid $variable value '$value'. Expected 1 or 0."
        }
    }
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
        $location = 'HKCU:\Environment'
        $key = Get-Item -LiteralPath $location
        $current = $key.GetValue('Path', $null, 'DoNotExpandEnvironmentNames')
        $entries = @($current -split ';' | Where-Object { $_ })
        $remaining = @($entries | Where-Object {
            [Environment]::ExpandEnvironmentVariables($_.Trim('"')).TrimEnd('\') -ne $bin
        })
        if ($Uninstall) {
            $updated = $remaining -join ';'
        } elseif ($remaining.Count -lt $entries.Count) {
            return
        } else {
            $updated = ($entries + $bin) -join ';'
            if (![IO.File]::Exists($pathMarker)) {
                [IO.File]::Open($pathMarker, 'CreateNew').Dispose()
            }
        }
        if (!$updated -and $null -ne $current) {
            Remove-ItemProperty -LiteralPath $location -Name Path
        } elseif ($updated -and $updated -cne $current) {
            $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
            if ($null -ne $current -and !$updated.Contains('%')) {
                $kind = $key.GetValueKind('Path')
            }
            Set-ItemProperty -LiteralPath $location -Name Path -Value $updated -Type $kind
        }
        if ($Uninstall) { [IO.File]::Delete($pathMarker) }
    }

    function Install-Programs {
        # Stage on the destination volume so each replacement can keep a backup.
        $stage = Join-Path $bin ([guid]::NewGuid().ToString())
        [void][IO.Directory]::CreateDirectory($stage)
        $swapped = @()
        $keepBackup = $false
        try {
            foreach ($name in $programs) {
                $target = Join-Path $bin $name
                if ([IO.File]::Exists($target)) {
                    [IO.File]::Open($target, 'Open', 'Write', 'Read').Dispose()
                }
                [IO.File]::Copy((Join-Path $payload $name), (Join-Path $stage $name))
            }
            foreach ($name in $programs) {
                $target = Join-Path $bin $name
                $source = Join-Path $stage $name
                if ([IO.File]::Exists($target)) {
                    [IO.File]::Replace($source, $target, "$source.bak")
                } else {
                    [IO.File]::Move($source, $target)
                }
                $swapped += $name
            }
        } catch {
            $reason = $_.Exception.Message
            try {
                foreach ($name in $swapped) {
                    $target = Join-Path $bin $name
                    $backup = Join-Path $stage "$name.bak"
                    if ([IO.File]::Exists($backup)) {
                        [IO.File]::Replace($backup, $target, "$backup.failed")
                    } else {
                        [IO.File]::Delete($target)
                    }
                }
            } catch {
                $keepBackup = $true
                throw "Stop qmk-hid-host. Rollback failed. Recover backups in $stage. $_"
            }
            throw "Stop running qmk-hid-host and qmk-hid-host.silent.exe before retrying. $reason"
        } finally {
            if (!$keepBackup) { Remove-Item -LiteralPath $stage -Recurse -Force }
        }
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
                if ($PSVersionTable.PSVersion.Major -eq 5) {
                    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                }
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
        Install-Programs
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
