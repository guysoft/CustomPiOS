#!/usr/bin/env bash
set -eu

src="$(cd "$(dirname "$0")/../src" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export CUSTOM_PI_OS_PATH="$tmp" DIST_PATH="$tmp/distro"
mkdir -p "$DIST_PATH/workspace-test"
touch "$DIST_PATH/workspace-test/existing.img"
ln -s "$src/argparse.bash" "$tmp/argparse.bash"
cat > "$tmp/base_image_downloader_wrapper.sh" <<'EOF'
echo "$BASE_BOARD $1" >> downloads
EOF

check_download_only() {
    bash "$src/nightly_build_scripts/custompios_nightly_build" "$@" --board debian_lepotato test
    [[ "$(cat "$DIST_PATH/downloads")" == "debian_lepotato test" ]]
    [[ -f "$DIST_PATH/workspace-test/existing.img" ]]
    rm "$DIST_PATH/downloads"
}

check_download_only --download-only
check_download_only -D
check_download_only --download --download-only
