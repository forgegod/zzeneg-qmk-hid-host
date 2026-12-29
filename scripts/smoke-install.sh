#!/bin/sh
set -eu

script=$(dirname "$0")/install.sh
sh -n "$script"
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck "$script" "$0"
elif [ "${REQUIRE_SHELLCHECK:-0}" = 1 ]; then
    echo 'ShellCheck is required but missing' >&2
    exit 1
fi

root=$(mktemp -d "${TMPDIR:-/tmp}/qmk-smoke.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
export HOME="$root/test home" TMPDIR="$root/tmp"
unset QMK_HID_HOST_DIR QMK_HID_HOST_DRY_RUN QMK_HID_HOST_UNINSTALL
export QMK_HID_HOST_BASE_URL="file://$root" QMK_HID_HOST_VERSION=latest
release="$root/latest"
archive=qmk-hid-host-linux-x86_64.tar.gz
manifest="$release/SHA256SUMS.txt"
binary="$HOME/.local/bin/qmk-hid-host"
config="$HOME/.config/qmk-hid-host/qmk-hid-host.json"
mkdir "$TMPDIR" "$root/bin" "$release"
cat > "$root/bin/uname" <<'EOF'
#!/bin/sh
case $1 in
    -s) echo "${TEST_OS:-Linux}" ;;
    -m) echo "${TEST_ARCH:-x86_64}" ;;
esac
EOF
export PATH="$root/bin:$PATH" TEST_OS=Linux TEST_ARCH=x86_64
printf 'fixture\n' > "$root/qmk-hid-host"
printf '{}\n' > "$root/qmk-hid-host.json"
tar -czf "$release/$archive" -C "$root" qmk-hid-host qmk-hid-host.json
if command -v sha256sum >/dev/null 2>&1; then
    digest=$(sha256sum < "$release/$archive")
else
    digest=$(shasum -a 256 < "$release/$archive")
fi
digest=${digest%% *}
# Record extraction attempts even when the installer subsequently fails.
REAL_TAR=$(command -v tar)
export REAL_TAR TAR_MARKER="$root/extracted"
cat > "$root/bin/tar" <<'EOF'
#!/bin/sh
touch "$TAR_MARKER"
exec "$REAL_TAR" "$@"
EOF
chmod +x "$root/bin/uname" "$root/bin/tar"

reject() {
    rm -f "$TAR_MARKER"
    if sh "$script" "$@" > "$root/log" 2>&1; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
    [ ! -e "$TAR_MARKER" ]
}

sh "$script" --dry-run --version v1.2.3 --base-url "file://$root/missing" > "$root/log"
grep -F "/v1.2.3/$archive" "$root/log"
[ ! -e "$HOME" ]
TEST_ARCH=aarch64 reject --dry-run
grep -F 'Unsupported platform' "$root/log"
TEST_OS=FreeBSD reject --dry-run
grep -F 'Unsupported platform' "$root/log"
reject --version v9.9.9
printf '%s  %s\r\n' "$digest" "$archive" > "$manifest"
sh < "$script" > "$root/log"
grep -F 'TAG+="uaccess"' "$root/log"
grep -F 'ExecStart=' "$root/log"
[ -x "$binary" ]
cmp "$root/qmk-hid-host" "$binary"
cmp "$root/qmk-hid-host.json" "$config"
printf 'custom\n' > "$config"
printf 'outdated\n' > "$binary"
sh "$script" > "$root/log"
cmp "$root/qmk-hid-host" "$binary"
grep -qx custom "$config"
printf 'installed\n' > "$binary"
printf '%s  %s.extra\n' "$digest" "$archive" > "$manifest"
reject
grep -F 'Missing' "$root/log"
printf '%s  %s\n' "$digest" "$archive" "$digest" "$archive" > "$manifest"
reject
grep -F 'duplicate' "$root/log"
printf '%064d  %s\n' 0 "$archive" > "$manifest"
reject
grep 'SHA-256 mismatch' "$root/log"
grep -qx installed "$binary"
sh "$script" --uninstall --dry-run
[ -x "$binary" ]
sh "$script" --uninstall
[ ! -e "$binary" ]
grep -qx custom "$config"

export TEST_OS=Darwin QMK_HID_HOST_DIR="$HOME/custom bin" QMK_HID_HOST_VERSION=v1.2.3
mkdir "$root/v1.2.3"
for arch in arm64 aarch64 x86_64; do
    case $arch in
        arm64|aarch64) asset=qmk-hid-host-macos-aarch64.tar.gz ;;
        x86_64) asset=qmk-hid-host-macos-x86_64.tar.gz ;;
    esac
    cp "$release/$archive" "$root/v1.2.3/$asset"
    printf '%s  %s\n' "$digest" "$asset" > "$root/v1.2.3/SHA256SUMS.txt"
    TEST_ARCH=$arch sh "$script" > "$root/log"
    grep -F 'LaunchAgent' "$root/log"
    [ -x "$QMK_HID_HOST_DIR/qmk-hid-host" ]
    QMK_HID_HOST_UNINSTALL=1 sh < "$script"
    [ ! -e "$QMK_HID_HOST_DIR/qmk-hid-host" ]
done
grep -qx custom "$config"
[ -z "$(ls -A "$TMPDIR")" ]
echo "POSIX installer smoke tests passed"
