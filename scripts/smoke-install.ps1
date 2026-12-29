# Run in a fresh Windows PowerShell or pwsh process.
$ErrorActionPreference = 'Stop'
$installer = Join-Path $PSScriptRoot 'install.ps1'
$errors = $null
[void][Management.Automation.Language.Parser]::ParseFile($installer, [ref]$null, [ref]$errors)
if ($errors) { throw ($errors -join [Environment]::NewLine) }

function Assert-True([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}

# Substitute only the user registry key. Exercise shortcut creation in a fake AppData.
$registry = @{ Path = '%USERPROFILE%\other;'; Kind = [Microsoft.Win32.RegistryValueKind]::ExpandString }
function Get-Item($LiteralPath, $Path, [switch]$Force) {
    if ($LiteralPath -ne 'HKCU:\Environment') {
        return Microsoft.PowerShell.Management\Get-Item @PSBoundParameters
    }
    $key = [pscustomobject]@{}
    $key | Add-Member ScriptMethod GetValue { $registry.Path }
    $key | Add-Member ScriptMethod GetValueKind { $registry.Kind }
    return $key
}
function Set-ItemProperty($LiteralPath, $Name, $Value, $Type) {
    if ($LiteralPath -ne 'HKCU:\Environment' -or $Name -ne 'Path') { throw 'Unexpected registry write' }
    $registry.Path = $Value
    $registry.Kind = $Type
}
function Remove-ItemProperty($LiteralPath, $Name) {
    if ($LiteralPath -ne 'HKCU:\Environment' -or $Name -ne 'Path') { throw 'Unexpected registry removal' }
    $registry.Path = $null
    $registry.Kind = $null
}

$root = Join-Path ([IO.Path]::GetTempPath()) "qmk smoke $([guid]::NewGuid())"
$release = Join-Path $root 'latest'
$archive = 'qmk-hid-host-windows-x86_64.zip'
$manifest = Join-Path $release 'SHA256SUMS.txt'
$env:LOCALAPPDATA = Join-Path $root 'Local'
$env:APPDATA = Join-Path $root 'Roaming'
$env:QMK_HID_HOST_BASE_URL = ([uri]$root).AbsoluteUri
$env:QMK_HID_HOST_VERSION = 'latest'
$env:QMK_HID_HOST_DIR = $null
$env:QMK_HID_HOST_ADD_TO_STARTUP = '0'
$env:QMK_HID_HOST_DRY_RUN = '0'
$env:QMK_HID_HOST_UNINSTALL = '0'
$dir = Join-Path $env:LOCALAPPDATA 'qmk-hid-host\bin'
$exe = Join-Path $dir 'qmk-hid-host.exe'
$silent = Join-Path $dir 'qmk-hid-host.silent.exe'
$json = Join-Path $env:APPDATA 'qmk-hid-host\qmk-hid-host.json'
$shortcutFile = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup\qmk-hid-host.lnk'

function Assert-Rejected($Lines, $Reason) {
    Set-Content -LiteralPath $manifest -Encoding ascii -Value $Lines
    try {
        & $installer
    } catch {
        if ($_.Exception.Message -notlike "*$Reason*") { throw }
        return
    }
    throw "Accepted an invalid manifest: $Lines"
}

try {
    $preview = & $installer -DryRun -Version v1.2.3 -InstallDir $dir -BaseUrl 'file:///C:/missing'
    Assert-True ($preview[0].Contains("/v1.2.3/$archive")) 'Wrong preview'
    Assert-True (!(Test-Path $root)) 'Preview wrote files'
    Assert-True ($registry.Path -eq '%USERPROFILE%\other;') 'Preview changed PATH'
    foreach ($option in 'DRY_RUN', 'UNINSTALL', 'ADD_TO_STARTUP') {
        $variable = "QMK_HID_HOST_$option"
        [Environment]::SetEnvironmentVariable($variable, 'on')
        try {
            & $installer -DryRun
            throw 'Invalid boolean accepted'
        } catch {
            if ($_.Exception.Message -notlike "*Invalid $variable*") { throw }
        } finally {
            [Environment]::SetEnvironmentVariable($variable, '0')
        }
    }
    & $installer -Uninstall
    try {
        & $installer -Version v9.9.9
        throw 'Missing release accepted'
    } catch [IO.IOException] {
        Assert-True (!(Test-Path $root)) 'Failed download changed files'
    }

    [void][IO.Directory]::CreateDirectory($release)
    $files = foreach ($name in 'qmk-hid-host.exe','qmk-hid-host.silent.exe','qmk-hid-host.json') {
        $path = Join-Path $root $name
        [IO.File]::WriteAllText($path, $name)
        $path
    }
    $zip = Join-Path $release $archive
    Compress-Archive -LiteralPath $files -DestinationPath $zip
    $digest = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    $line = "$digest  $archive"
    Set-Content -LiteralPath $manifest -Encoding ascii -Value @("$digest  other.zip", $line)

    Get-Content -Raw -LiteralPath $installer | Invoke-Expression
    Assert-True ([IO.File]::ReadAllText($exe) -eq 'qmk-hid-host.exe') 'Missing console binary'
    Assert-True ([IO.File]::ReadAllText($silent) -eq 'qmk-hid-host.silent.exe') 'Missing silent binary'
    Assert-True ([IO.File]::ReadAllText($json) -eq 'qmk-hid-host.json') 'Missing config'
    Assert-True (!(Test-Path $shortcutFile)) 'Unrequested startup'
    [IO.File]::WriteAllText($json, 'custom')
    [IO.File]::WriteAllText($exe, 'outdated')
    [IO.File]::WriteAllText($silent, 'old silent')
    # None blocks the initial write check. ReadWrite allows it but denies replacement.
    foreach ($sharing in 'None', 'ReadWrite') {
        $lock = [IO.File]::Open($silent, 'Open', 'Read', $sharing)
        try {
            & $installer
            throw "Upgrade succeeded with a locked silent executable ($sharing)"
        } catch {
            if ($_.Exception.Message -notlike 'Stop running qmk-hid-host*') { throw }
        } finally {
            $lock.Dispose()
        }
        Assert-True ([IO.File]::ReadAllText($exe) -ceq 'outdated') 'Partial console upgrade'
        Assert-True ([IO.File]::ReadAllText($silent) -ceq 'old silent') 'Partial silent upgrade'
        Assert-True (!([IO.Directory]::GetDirectories($dir))) 'Upgrade staging folder left behind'
    }
    & $installer -InstallDir $dir -BaseUrl $env:QMK_HID_HOST_BASE_URL -AddToStartup
    Assert-True ([IO.File]::ReadAllText($exe) -ceq 'qmk-hid-host.exe') 'Upgrade skipped binary'
    Assert-True ([IO.File]::ReadAllText($silent) -ceq 'qmk-hid-host.silent.exe') 'Upgrade skipped silent binary'
    Assert-True ($registry.Path -ceq "%USERPROFILE%\other;$dir") 'Unexpected User PATH'
    Assert-True ($registry.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString) 'Lost expandable PATH'
    Assert-True (Test-Path $shortcutFile) 'Missing shortcut'
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcutFile)
    Assert-True ($shortcut.TargetPath -eq $silent) 'Incorrect startup binary'
    Assert-True ($shortcut.Arguments -eq ('-c "' + $json + '"')) 'Incorrect startup config'
    Assert-True ([IO.File]::ReadAllText($json) -ceq 'custom') 'Config overwritten'

    [IO.File]::WriteAllText($exe, 'installed')
    function Expand-Archive { throw 'Extraction before verification' }
    Assert-Rejected "$line.extra" 'Missing'
    Assert-Rejected @($line, $line) 'duplicate'
    Assert-Rejected "$('0' * 64)  $archive" 'mismatch'
    Assert-True ([IO.File]::ReadAllText($exe) -ceq 'installed') 'Unverified binary installed'
    & $installer -DryRun -Uninstall
    Assert-True (Test-Path $exe) 'Preview removed files'
    & $installer -Uninstall
    foreach ($path in $exe, $silent, $shortcutFile, (Join-Path $dir '.qmk-hid-host-path')) {
        Assert-True (!(Test-Path $path)) "Failed to uninstall $path"
    }
    Assert-True ($registry.Path -ceq '%USERPROFILE%\other') 'PATH was not restored'
    Assert-True ($registry.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString) 'Uninstall changed PATH kind'
    Assert-True ([IO.File]::ReadAllText($json) -ceq 'custom') 'Config removed'
    Remove-Item Function:\Expand-Archive
    Set-Content -LiteralPath $manifest -Encoding ascii -Value $line
    $env:QMK_HID_HOST_DIR = Join-Path $root 'shared bin'
    $registry.Path = $env:QMK_HID_HOST_DIR
    & $installer
    & $installer -Uninstall
    Assert-True ($registry.Path -ceq $env:QMK_HID_HOST_DIR) 'Pre-existing PATH entry removed'
    foreach ($kind in 'String', 'ExpandString') {
        $registry.Path = 'C:\other'
        $registry.Kind = [Microsoft.Win32.RegistryValueKind]$kind
        & $installer
        Assert-True ($registry.Kind -eq $kind) "Install changed PATH kind $kind"
        & $installer -Uninstall
        Assert-True ($registry.Kind -eq $kind) "Uninstall changed PATH kind $kind"
    }
    $registry.Path = $null
    $registry.Kind = $null
    & $installer
    Assert-True ($registry.Kind -eq 'ExpandString') 'New PATH must be expandable'
    & $installer -Uninstall
    Assert-True ($null -eq $registry.Path) 'Uninstall left an empty PATH'
    Write-Output 'Windows installer parser and smoke tests passed'
} finally {
    if (Test-Path $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
