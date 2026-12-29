# QMK HID Host

Host component for communicating with QMK keyboards using Raw HID feature.

Your keyboard firmware must support the host's HID messages. Examples include [stront](https://github.com/zzeneg/stront) and compatible ZMK builds such as `keebart-zmk-config`.

## Installation

These commands run a script from `main` and install the rolling [`latest` release](https://github.com/forgegod/zzeneg-qmk-hid-host/releases/tag/latest) for your user. The scripts check the archive against `SHA256SUMS.txt` before extracting it. Prefer to inspect the script or verify the download yourself? See [installation options](docs/installation.md).

**Windows x86_64** (PowerShell)

```powershell
powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/forgegod/zzeneg-qmk-hid-host/main/scripts/install.ps1 | iex"
```

The execution policy override applies only to this PowerShell process. To preview a [downloaded script](docs/installation.md#options-and-upgrades) on Windows PowerShell 5.1, run `powershell -ExecutionPolicy Bypass -File .\install.ps1 -DryRun`.

**Linux x86_64 and macOS Intel or Apple silicon**

```sh
curl -fsSL https://raw.githubusercontent.com/forgegod/zzeneg-qmk-hid-host/main/scripts/install.sh | sh
```

1. On Windows, sign out and back in to pick up the new PATH. On Linux and macOS, run `export PATH="$HOME/.local/bin:$PATH"` if necessary.
2. Connect your keyboard over USB and run `qmk-hid-host -p`. On Linux, follow the [udev instructions](docs/installation.md#linux-device-access) with your own VID and PID.
3. Edit the installed `qmk-hid-host.json` using the [configuration examples](#configuration). Test in a terminal before enabling [login startup](docs/installation.md#start-at-login).

| Platform | Command to run with your installed config |
| --- | --- |
| Windows PowerShell | `qmk-hid-host -c "$env:APPDATA\qmk-hid-host\qmk-hid-host.json"` |
| Linux or macOS | `qmk-hid-host -c "$HOME/.config/qmk-hid-host/qmk-hid-host.json"` |

To upgrade, stop the host and repeat the install command. Existing settings are preserved. See the [installation guide](docs/installation.md) for version pins, [manual verification](docs/installation.md#manual-installation), [troubleshooting](docs/installation.md#troubleshooting) and [removal](docs/installation.md#uninstall).

## Architecture

Application is written in Rust which gives easy access to HID libraries, low-level Windows/Linux APIs and cross-platform compatibility.

## Supported platforms/providers

|              | Windows            | Linux                           | MacOS                        |
| ------------ | ------------------ | ------------------------------- | ------------------           |
| Time         | :heavy_check_mark: | :heavy_check_mark:              | :heavy_check_mark:           |
| Volume       | :heavy_check_mark: | :heavy_check_mark: (PulseAudio) | :heavy_check_mark:           |
| Input layout | :heavy_check_mark: | :heavy_check_mark: (X11)        | :heavy_check_mark:           |
| Media info   | :heavy_check_mark: | :heavy_check_mark: (MPRIS/D-Bus)[^linux-spotify] | :heavy_check_mark: (Spotify) |
| Relay        | :heavy_check_mark: | :heavy_check_mark:              | :heavy_check_mark:           |
| Weather      | :heavy_check_mark: | :heavy_check_mark:              | :heavy_check_mark:           |

MacOS is partially supported, as I don't own any Apple devices, feel free to raise PRs.

## Relay mode (device-to-device communication) - experimental

This allows for communication between two or more devices. `qmk-hid-host` only receives information from any device and broadcasts it to all devices. The actual sending and receiving should be configured in devices' firmware, but you have to set first byte in the data array - `0xCC` for sending and `0xCD` for receiving.

Example for syncing layers between two devices:

### Data type enum (common between `qmk-hid-host` and all devices)

```c
typedef enum {
    _TIME = 0xAA, // random value that does not conflict with VIA, must match companion app
    _VOLUME,
    _LAYOUT,
    _MEDIA_ARTIST = 0xAD,
    _MEDIA_TITLE = 0xAE,
    _WEATHER = 0xAF,
    _MEDIA_PLAYER_LINUX = 0xB0,
    _MEDIA_EXTENDED = 0xB1,

    _RELAY_FROM_DEVICE = 0xCC,
    _RELAY_TO_DEVICE,
} hid_data_type;
```

### Source device

```c
typedef enum {
    _LAYER = 0,
} relay_data_type;

layer_state_t layer_state_set_user(layer_state_t state) {
    uint8_t data[32];
    memset(data, 0, 32);
    data[0] = _RELAY_FROM_DEVICE;
    data[1] = _LAYER;
    data[2] = get_highest_layer(state);
    raw_hid_send(data, 32);

    return state;
}
```

#### Destination device

```c
typedef enum {
    _LAYER = 0,
} relay_data_type;

void raw_hid_receive_kb(uint8_t *data, uint8_t length) {
    if (data[0] == _RELAY_TO_DEVICE) {
        switch (data[1]) {
            case _LAYER:
                layer_move(data[2]);
                break;
        }
    }
}
```

## Configuration

Use `-c` (or `--config`) as shown above. Without it the host reads or creates `qmk-hid-host.json` in the current working directory. Restart after editing.

**ZMK** example for a compatible `keebart-zmk-config` build reporting PID `0x615e`

```json
{
  "devices": [{ "name": "Keebart", "productId": "0x615e" }],
  "layouts": ["en"],
  "weather": { "url": "https://wttr.in/Hamburg?format=%t&m" }
}
```

**QMK** example for stront, the default keyboard

```json
{
  "devices": [{ "name": "stront", "productId": "0x0844" }],
  "layouts": ["en"]
}
```

- Use the `productId` printed by `qmk-hid-host -p` for each entry in `devices`. The optional `name` appears in logs. Set `usage` and `usagePage` only for firmware with custom Raw HID values.
- Order `layouts` as your firmware expects. The host sends the index. On macOS use input source names such as `"ABC"` and `"Russian"` from the console log.
- The optional `reconnectDelay` is in milliseconds and defaults to 5000.
- Weather is optional. Use a direct URL like `https://wttr.in/<city>?format=%t&m` for metric units. Redirects are disabled. See [weather setup](docs/installation.md#weather) for accepted responses.

### Linux media

Linux media info uses D-Bus/MPRIS, so the active player must expose MPRIS metadata. Spotify works out of the box. Other players, like mpv, depend on how they publish metadata.

The Linux media provider sends `_MEDIA_ARTIST` (0xAD), `_MEDIA_TITLE` (0xAE), and `_MEDIA_PLAYER_LINUX` (0xB0, 8 bytes space-padded compact text) on title changes. When `"extendedMedia": true` is set in config, it also sends `_MEDIA_EXTENDED` (0xB1) on play/pause/track-change events, containing: 2-byte total time (seconds, u16 LE), 2-byte current position (seconds, u16 LE), 1-byte playback status (0=stopped, 1=playing, 2=paused), 1-byte artist name length, and the artist name (up to 21 bytes).

## Development

### Nix

1. `nix develop`

### Native

1. Install Rust
2. Run `cargo run`
3. If needed, edit `qmk-hid-host.json` in root folder and run again

## Changelog

- 2026-06-19 - add Linux weather, compact media player, and extended media HID support
- 2025-11-11 - add support for weather and spotify with MacOS
- 2024-10-03 - add support for multiple devices, restructure config
- 2024-09-15 - add MacOS support
- 2024-02-06 - add Linux support
- 2024-01-21 - remove run as windows service, add silent version instead
- 2024-01-02 - support RUST_LOG, run as windows service
- 2023-07-30 - rewritten to Rust

[^linux-spotify]: Tested with Spotify on Linux, where media metadata is reported correctly.
