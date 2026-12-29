#!/bin/sh
set -eu

fail() {
    printf 'install: %s\n' "$*" >&2
    exit 1
}

boolean() {
    case $1 in
        1|true|TRUE|yes|YES) echo yes ;;
        0|false|FALSE|no|NO) echo no ;;
        *) fail "Expected 1 or 0, got '$1'" ;;
    esac
}

verify() {
    expected=$(awk -v file="$archive" '
        { sub(/\r$/, "") }
        $2 == file {
            if (length($1) != 64 || $1 !~ /^[0-9a-fA-F]+$/ || $0 != $1 "  " file) exit 1
            hash = tolower($1)
            count++
        }
        END { if (count != 1) exit 1; print hash }
    ' "$tmp/SHA256SUMS.txt") || fail "Missing, duplicate or invalid SHA-256 entry for $archive"

    if command -v sha256sum >/dev/null 2>&1; then
        actual=$(sha256sum < "$tmp/$archive")
    elif command -v shasum >/dev/null 2>&1; then
        actual=$(shasum -a 256 < "$tmp/$archive")
    else
        fail "Install sha256sum or shasum first"
    fi
    [ "${actual%% *}" = "$expected" ] || fail "SHA-256 mismatch for $archive"
}

next_steps() {
    case ":$PATH:" in
        *":$dir:"*) ;;
        *) printf 'Warning: add %s to PATH in your shell profile.\n' "$dir" >&2 ;;
    esac
    printf 'Run "%s" -p to check the PID (e.g. 0x615e for ZMK).\n' "$binary"
    printf 'Edit %s and test "%s" -c "%s" before enabling startup.\n' "$config" "$binary" "$config"
    if [ "$platform" = linux-x86_64 ]; then
        cat <<EOF
Linux: replace feed and 0844 with your VID and PID before running:
echo 'SUBSYSTEM=="hidraw", ATTRS{idVendor}=="feed", ATTRS{idProduct}=="0844", TAG+="uaccess"' | sudo tee /etc/udev/rules.d/70-qmk-hid-host.rules
sudo udevadm control --reload-rules
Unplug and reconnect the keyboard.

Optional ~/.config/systemd/user/qmk-hid-host.service:
[Unit]
Description=QMK HID Host
[Service]
ExecStart="$binary" -c "$config"
[Install]
WantedBy=default.target

Then run: systemctl --user daemon-reload && systemctl --user enable --now qmk-hid-host.service
EOF
    else
        cat <<EOF
macOS: if Gatekeeper blocks this unsigned binary, check quarantine with xattr -l "$binary".
After verification, use Privacy & Security > Open Anyway only if you trust the release.
For login startup, use the LaunchAgent in docs/installation.md with "$binary" and -c "$config".
EOF
    fi
}

main() {
    version=${QMK_HID_HOST_VERSION:-latest}
    dir=${QMK_HID_HOST_DIR:-"$HOME/.local/bin"}
    base=${QMK_HID_HOST_BASE_URL:-https://github.com/forgegod/zzeneg-qmk-hid-host/releases/download}
    dry_run=${QMK_HID_HOST_DRY_RUN:-0}
    uninstall=${QMK_HID_HOST_UNINSTALL:-0}
    while [ "$#" -gt 0 ]; do
        case $1 in
            --version|--dir|--base-url)
                [ -n "${2:-}" ] || fail "$1 needs a value"
                case $2 in --*) fail "$1 needs a value" ;; esac
                case $1 in
                    --version) version=$2 ;;
                    --dir) dir=$2 ;;
                    --base-url) base=$2 ;;
                esac
                shift ;;
            --dry-run) dry_run=1 ;;
            --uninstall) uninstall=1 ;;
            *) fail "Unknown option: $1" ;;
        esac
        shift
    done

    dry_run=$(boolean "$dry_run")
    uninstall=$(boolean "$uninstall")
    case $dir in /*) ;; *) dir="$PWD/$dir" ;; esac
    binary="$dir/qmk-hid-host"
    config_dir="$HOME/.config/qmk-hid-host"
    config="$config_dir/qmk-hid-host.json"
    if [ "$uninstall" = yes ]; then
        printf 'Remove %s and keep %s\n' "$binary" "$config"
        if [ "$dry_run" = no ]; then rm -f "$binary"; fi
        return
    fi

    system=$(uname -s)
    arch=$(uname -m)
    case "$system-$arch" in
        Linux-x86_64) platform=linux-x86_64 ;;
        Darwin-x86_64) platform=macos-x86_64 ;;
        Darwin-arm64|Darwin-aarch64) platform=macos-aarch64 ;;
        *) fail "Unsupported platform: $system $arch" ;;
    esac
    case $version in
        latest) ;;
        *[!v0-9.]*) fail "Expected latest or vX.Y.Z" ;;
        *) printf '%s\n' "$version" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' || fail "Expected latest or vX.Y.Z" ;;
    esac
    archive="qmk-hid-host-$platform.tar.gz"
    url="${base%/}/$version"
    printf 'Verify %s/%s against SHA256SUMS.txt and install to %s\n' "$url" "$archive" "$binary"
    if [ "$dry_run" = yes ]; then
        printf 'Dry run: create %s only if absent.\n' "$config"
        return
    fi

    tmp=$(mktemp -d "${TMPDIR:-/tmp}/qmk-hid-host.XXXXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    trap 'exit 1' HUP INT TERM
    protocols='=https'
    case $base in
        http://*) protocols='=http' ;;
        file://*) protocols='=file' ;;
    esac
    for file in SHA256SUMS.txt "$archive"; do
        curl -q -fsSL --globoff --proto "$protocols" --proto-redir '=https' \
            -o "$tmp/$file" -- "$url/$file"
    done
    verify
    tar -xzf "$tmp/$archive" -C "$tmp" qmk-hid-host qmk-hid-host.json
    for file in qmk-hid-host qmk-hid-host.json; do
        if [ ! -f "$tmp/$file" ] || [ -L "$tmp/$file" ]; then
            fail "Invalid archive member: $file"
        fi
    done
    mkdir -p "$dir" "$config_dir"
    if [ ! -e "$config" ] && [ ! -L "$config" ]; then
        (set -C; cat "$tmp/qmk-hid-host.json" > "$config")
    fi
    [ ! -d "$binary" ] || fail "$binary is a directory"
    chmod +x "$tmp/qmk-hid-host"
    mv -f "$tmp/qmk-hid-host" "$binary"
    next_steps
}

main "$@"
