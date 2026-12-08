#!/usr/bin/env bash
# Tests install_bun (scripts/lib/bun.sh) in a scratch HOME. No network: the
# download is stubbed. Run: bash test/install-bun.sh
set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RED='' GREEN='' YELLOW='' BLUE='' NC=''
BUN_VERSION="1.4.5"
DRY_RUN=false
source "$DOTFILES_DIR/scripts/lib/os.sh"
source "$DOTFILES_DIR/scripts/lib/bun.sh"

SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT
PATH="/usr/bin:/bin"
FAILED=0

# Stub: log the call, then drop a fake bun that prints the pinned version
download_zipped_binary() {
    echo "$1 $2" >> "$SCRATCH/calls"
    mkdir -p "$3"
    printf '#!/bin/sh\necho %s\n' "$BUN_VERSION" > "$3/${2##*/}"
    chmod +x "$3/${2##*/}"
}

fresh_home() {
    HOME="$SCRATCH/home"
    rm -rf "$HOME" "$SCRATCH/calls"
    mkdir -p "$HOME"
    touch "$SCRATCH/calls"
    CONTAINER_MARKERS="$SCRATCH/no-such-marker"
}

check() {
    local name="$1"
    shift
    if "$@"; then
        echo "ok   $name"
    else
        echo "FAIL $name"
        FAILED=1
    fi
}

calls() { wc -l < "$SCRATCH/calls"; }
installed_version() { "$HOME/.bun/bin/bun" --version; }

# Installs when missing, from the pinned release URL
fresh_home
install_bun > /dev/null
check "installs when missing" [ "$(installed_version)" = "1.4.5" ]
check "downloads once" [ "$(calls)" = 1 ]
check "pinned release url" grep -q \
    "^https://github.com/oven-sh/bun/releases/download/bun-v1.4.5/bun-linux-x64.zip bun-linux-x64/bun$" "$SCRATCH/calls"
check "links bunx" [ "$(readlink "$HOME/.bun/bin/bunx")" = bun ]

# Skips when the pinned version is already there
install_bun > /dev/null
check "skips when pinned version is present" [ "$(calls)" = 1 ]

# Replaces any other version, newer or older
printf '#!/bin/sh\necho 9.9.9\n' > "$HOME/.bun/bin/bun"
install_bun > /dev/null
check "replaces a different version" [ "$(calls)" = 2 ]
check "ends on the pinned version" [ "$(installed_version)" = "1.4.5" ]

# Skips inside a container
fresh_home
touch "$SCRATCH/marker"
CONTAINER_MARKERS="$SCRATCH/marker"
install_bun > /dev/null
check "skips in a container" [ ! -e "$HOME/.bun" ]
check "no download in a container" [ "$(calls)" = 0 ]

# Dry run changes nothing
fresh_home
DRY_RUN=true install_bun > /dev/null
check "dry run installs nothing" [ ! -e "$HOME/.bun" ]
check "dry run downloads nothing" [ "$(calls)" = 0 ]

# Release asset per platform
check_asset() {
    local fake_os="$1" fake_arch="$2" want="$3"
    fresh_home
    uname() { [[ "$1" == "-s" ]] && echo "$fake_os" || echo "$fake_arch"; }
    install_bun > /dev/null
    unset -f uname
    grep -q "/${want}.zip ${want}/bun$" "$SCRATCH/calls"
}
check "asset linux x86_64" check_asset Linux x86_64 bun-linux-x64
check "asset linux aarch64" check_asset Linux aarch64 bun-linux-aarch64
check "asset macos arm64" check_asset Darwin arm64 bun-darwin-aarch64
check "asset macos x86_64" check_asset Darwin x86_64 bun-darwin-x64

# Warns about a second bun on PATH (mise on Omarchy, brew)
fresh_home
mkdir -p "$SCRATCH/other"
printf '#!/bin/sh\necho 1.0.0\n' > "$SCRATCH/other/bun"
chmod +x "$SCRATCH/other/bun"
warning="$(PATH="$SCRATCH/other:$PATH" install_bun)"
check "warns about another bun on PATH" grep -qF "Another bun is on PATH: $SCRATCH/other/bun" <<< "$warning"
quiet="$(install_bun)"
check "no warning when it is the only bun" [ -z "$(grep -F "Another bun" <<< "$quiet")" ]

exit "$FAILED"
