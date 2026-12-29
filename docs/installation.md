# Installing QMK HID Host

Use a regular user account. Your firmware needs to support the host's HID messages. Connect the keyboard via USB for the first test.

## Quick install

The one-liners execute the installer from `main` and fetch the rolling prerelease tagged `latest`. Only run them if you trust this repository. The installers verify the matching SHA-256 entry before extraction. Releases are unsigned, so the checksum guards against corruption but cannot authenticate a compromised source.

**Windows PowerShell**

```powershell
powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/forgegod/zzeneg-qmk-hid-host/main/scripts/install.ps1 | iex"
```

Windows PowerShell 5.1 can block local scripts and script modules under the Restricted execution policy. The examples use `-ExecutionPolicy Bypass` for that process only. Your saved policy stays unchanged.

**Linux and macOS** with `curl`, `tar` and either `sha256sum` or `shasum`

```sh
curl -fsSL https://raw.githubusercontent.com/forgegod/zzeneg-qmk-hid-host/main/scripts/install.sh | sh
```

| Platform | Default binary directory | Configuration |
| --- | --- | --- |
| Windows | `%LOCALAPPDATA%\qmk-hid-host\bin` | `%APPDATA%\qmk-hid-host\qmk-hid-host.json` |
| Linux and macOS | `~/.local/bin` | `~/.config/qmk-hid-host/qmk-hid-host.json` |

The installer copies the sample config only if yours is absent. Windows gets both console and silent executables and a User PATH entry. Sign out and back in to refresh PATH, or use the full paths below. On Linux and macOS, if the installer warns about PATH, add `export PATH="$HOME/.local/bin:$PATH"` to your shell profile and run it in the current terminal too.

Continue to [keyboard setup](#keyboard-setup).

## Options and upgrades

To review the script first, download it, read it, then preview the install. A dry run skips downloads and changes.

```powershell
Invoke-WebRequest -UseBasicParsing https://raw.githubusercontent.com/forgegod/zzeneg-qmk-hid-host/main/scripts/install.ps1 -OutFile install.ps1
Get-Content .\install.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1 -DryRun
```

```sh
curl -fsSL https://raw.githubusercontent.com/forgegod/zzeneg-qmk-hid-host/main/scripts/install.sh -o install.sh
cat install.sh
sh install.sh --dry-run
```

| PowerShell | POSIX shell | Environment variable | Purpose |
| --- | --- | --- | --- |
| `-Version` | `--version` | `QMK_HID_HOST_VERSION` | `latest` or a published tag like `v1.2.3` |
| `-InstallDir` | `--dir` | `QMK_HID_HOST_DIR` | Binary directory only |
| `-DryRun` | `--dry-run` | `QMK_HID_HOST_DRY_RUN` | Preview install or removal |
| `-AddToStartup` | — | `QMK_HID_HOST_ADD_TO_STARTUP` | Create a silent Windows Startup shortcut |
| `-Uninstall` | `--uninstall` | `QMK_HID_HOST_UNINSTALL` | Remove the installation |
| `-BaseUrl` | `--base-url` | `QMK_HID_HOST_BASE_URL` | Trusted release root, before the tag |

Use `1` or `0` for switches. Flags override environment defaults. When piping, set variables for the interpreter, for example `curl -fsSL https://raw.githubusercontent.com/forgegod/zzeneg-qmk-hid-host/main/scripts/install.sh | QMK_HID_HOST_DRY_RUN=1 sh`. In PowerShell, set `$env:QMK_HID_HOST_DRY_RUN = '1'` before the one-liner and run `Remove-Item Env:QMK_HID_HOST_DRY_RUN` afterward.

Stop the running host before upgrading. Repeat the one-liner or use `powershell -ExecutionPolicy Bypass -File .\install.ps1 -Version v1.2.3` or `sh install.sh --version v1.2.3` with an actual [release tag](https://github.com/forgegod/zzeneg-qmk-hid-host/releases). Repeat any custom directory option and restart the host. A version pin selects the binaries. To pin the script too, replace `main` in its URL with a tag containing the script.

For offline testing, mirror the release as `<base>/<tag>/SHA256SUMS.txt` and `<base>/<tag>/<archive>`. Use a file URL such as `file:///C:/fixtures` or `file:///tmp/fixtures` as the base. Both files come from that source, so only use a trusted mirror.

## Manual installation

In a new empty directory, download `SHA256SUMS.txt` and **one** archive from the [same release](https://github.com/forgegod/zzeneg-qmk-hid-host/releases/tag/latest). Use `uname -m` on Linux or macOS to identify the architecture.

| System | Archive |
| --- | --- |
| Windows x86_64 | `qmk-hid-host-windows-x86_64.zip` |
| Linux x86_64 | `qmk-hid-host-linux-x86_64.tar.gz` |
| macOS Intel | `qmk-hid-host-macos-x86_64.tar.gz` |
| macOS Apple silicon (arm64) | `qmk-hid-host-macos-aarch64.tar.gz` |

**Windows** — run this block in the download directory.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $file = 'qmk-hid-host-windows-x86_64.zip'
    $lines = @(Get-Content SHA256SUMS.txt | Where-Object { $_.EndsWith("  $file") })
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash
    if ($lines.Count -ne 1 -or $lines[0] -ne "$hash  $file") { throw 'Checksum verification failed' }
    Expand-Archive -LiteralPath $file -DestinationPath verified-host
}
```

**Linux or macOS** — change `file` to the exact archive from the table. The block exits before extraction if verification fails.

```sh
(
    set -eu
    file=qmk-hid-host-linux-x86_64.tar.gz
    if command -v sha256sum >/dev/null 2>&1; then
        result=$(sha256sum < "$file")
    else
        result=$(shasum -a 256 < "$file")
    fi
    awk -v file="$file" -v hash="${result%% *}" '
        { sub(/\r$/, "") }
        $2 == file {
            count++
            if (length($1) != 64 || $1 !~ /^[0-9a-fA-F]+$/ || $0 != hash "  " file) exit 1
        }
        END { if (count != 1) exit 1 }
    ' SHA256SUMS.txt || { echo "Checksum verification failed" >&2; exit 1; }
    mkdir verified-host
    tar -xzf "$file" -C verified-host
    chmod +x verified-host/qmk-hid-host
)
```

Only after a successful check, create the directories in the [quick install table](#quick-install) and move the executable(s) from `verified-host` to the binary directory. Copy `qmk-hid-host.json` to the configuration directory **only if absent**. Manual installs can use full paths without editing PATH.

## Keyboard setup

Run `qmk-hid-host -p` to list devices. To use the full path, run `& "$env:LOCALAPPDATA\qmk-hid-host\bin\qmk-hid-host.exe" -p` in PowerShell or `"$HOME/.local/bin/qmk-hid-host" -p` on Linux and macOS.

Find your keyboard's `productId`. If unsure, compare the output with the keyboard unplugged. Use the actual value in your [configuration file](#quick-install).

### Linux device access

Replace `feed` and `0844` with the four lowercase hex digits of your VID and PID, without `0x`. Use `lsusb` if the keyboard isn't visible to the host yet. This example grants the active local user access to the matching hidraw device on systems using logind. The installer only prints the rule. If the file exists, edit it to preserve any other rules.

```sh
echo 'SUBSYSTEM=="hidraw", ATTRS{idVendor}=="feed", ATTRS{idProduct}=="0844", TAG+="uaccess"' | sudo tee /etc/udev/rules.d/70-qmk-hid-host.rules
sudo udevadm control --reload-rules
```

Unplug and reconnect the keyboard. Run the host as your regular user.

### ZMK and QMK examples

For a compatible `keebart-zmk-config` build with PID `0x615e`, try this ZMK configuration.

```json
{
  "devices": [{ "name": "Keebart", "productId": "0x615e" }],
  "layouts": ["en"],
  "weather": { "url": "https://wttr.in/Hamburg?format=%t&m" }
}
```

For QMK, check the firmware's `info.json` and confirm the PID with `-p`. This example uses stront.

```json
{
  "devices": [{ "name": "stront", "productId": "0x0844" }],
  "layouts": ["en"]
}
```

On macOS, switch keyboard layouts while watching the console. Use the exact input source names from the log in `layouts`, for example `["ABC", "Russian"]`.

### Weather

Omit `weather` to disable requests. For metric temperatures use `https://wttr.in/<city>?format=%t&m` with your city in place of `<city>`. Include `https://` or `http://` and use the final endpoint directly. Redirects are disabled. The response should be a whole Celsius temperature from -128 to 127, such as `+21°C`. The host checks on connection and every 15 minutes while connected. Requests time out after 10 seconds. Failed polls leave the last reading unchanged.

### Test in a terminal

Pass `-c` explicitly because the host otherwise looks for `qmk-hid-host.json` in its current directory. Adjust the binary path for a custom installation.

```powershell
& "$env:LOCALAPPDATA\qmk-hid-host\bin\qmk-hid-host.exe" -c "$env:APPDATA\qmk-hid-host\qmk-hid-host.json"
```

```sh
"$HOME/.local/bin/qmk-hid-host" -c "$HOME/.config/qmk-hid-host/qmk-hid-host.json"
```

Check the keyboard display and logs. Press Ctrl+C before starting another copy. Restart after config changes.

## Start at login

**Windows** — after testing, run the [downloaded script](#options-and-upgrades) with `powershell -ExecutionPolicy Bypass -File .\install.ps1 -AddToStartup`. This reinstalls the selected release, so repeat any version and directory options. It creates `qmk-hid-host.lnk` in `shell:startup` pointing to `qmk-hid-host.silent.exe` with `-c` and your configuration. To set this up manually, create the same shortcut with the full executable and config paths. The silent build has no console. Stop it in Task Manager.

**Linux with systemd** — create `~/.config/systemd/user/` if needed and save this as `qmk-hid-host.service` there. Adjust the first path if necessary.

```ini
[Unit]
Description=QMK HID Host
[Service]
ExecStart="%h/.local/bin/qmk-hid-host" -c "%h/.config/qmk-hid-host/qmk-hid-host.json"
[Install]
WantedBy=default.target
```

```sh
systemctl --user daemon-reload
systemctl --user enable --now qmk-hid-host.service
```

**macOS** — create `~/Library/LaunchAgents/` if needed. Save the following as `~/Library/LaunchAgents/local.qmk-hid-host.plist`. Replace both instances of `/Users/alex` with your absolute home path. LaunchAgents do not expand `~`.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>Label</key><string>local.qmk-hid-host</string>
  <key>ProgramArguments</key>
  <array>
    <string>/Users/alex/.local/bin/qmk-hid-host</string>
    <string>-c</string>
    <string>/Users/alex/.config/qmk-hid-host/qmk-hid-host.json</string>
  </array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
```

```sh
plutil -lint "$HOME/Library/LaunchAgents/local.qmk-hid-host.plist"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/local.qmk-hid-host.plist"
```

## Troubleshooting

- **Missing download or failed checksum** — stop and discard the download. Check the tag and platform. If `latest` changed during the download, retry both files together or pin a version. Never bypass verification.
- **Command not found** — use the [full paths](#test-in-a-terminal), check your PATH and restart your session.
- **Waiting for keyboard** — confirm compatible firmware, USB connection and PID, close Vial and other host copies, and check Linux permissions. For systemd logs run `journalctl --user -u qmk-hid-host.service`.
- **Unexpected settings** — check the `-c` path, JSON syntax and layout names. Restart in the console to see errors.
- **Unsigned binary warning** — Windows SmartScreen or macOS Gatekeeper may prompt. Verify the source and archive first. On macOS inspect quarantine with `xattr -l "$HOME/.local/bin/qmk-hid-host"`. If you trust the verified release, use System Settings → Privacy & Security → Open Anyway for this binary.

## Uninstall

Stop the host and disable any login setup you enabled.

- Windows — end the silent process in Task Manager. The installer removes its shortcut. Remove any manually created shortcut from `shell:startup`.
- Linux — run `systemctl --user disable --now qmk-hid-host.service`, delete the unit you created, then run `systemctl --user daemon-reload`. Remove your rule from `/etc/udev/rules.d/70-qmk-hid-host.rules`, reload udev and reconnect.
- macOS — run `launchctl bootout "gui/$(id -u)/local.qmk-hid-host"` and delete your LaunchAgent plist.

Use the [downloaded installer](#options-and-upgrades), repeating any custom `-InstallDir` or `--dir`.

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
```

```sh
sh install.sh --uninstall
```

Removal works offline and leaves your config in place. Windows also removes the PATH entry it added. For manual installations delete the executable(s) and undo any PATH edits you made. Delete the config separately only if you want to discard your settings.

## Offline installer checks

The [installer workflow](../.github/workflows/installers.yml) requires ShellCheck on Linux and tests both Windows PowerShell 5.1 and PowerShell 7. Run the same checks from the repository root on the corresponding platform.

```sh
REQUIRE_SHELLCHECK=1 sh scripts/smoke-install.sh
```

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\smoke-install.ps1
pwsh -NoProfile -File .\scripts\smoke-install.ps1
```

The tests generate temporary release archives, exercise install and removal, and reject bad checksums. The Windows test uses an in-memory User PATH, creates the shortcut in a disposable profile directory and checks that a locked silent executable leaves both installed versions intact.
