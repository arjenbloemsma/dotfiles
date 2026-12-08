# bun install step, sourced by install.sh (and by test/install-bun.sh).
# Needs BUN_VERSION, DRY_RUN and the colors from install.sh, plus
# download_zipped_binary (download.sh) and in_container (os.sh).

# bun as the official layout in ~/.bun/bin, the same way on every host OS.
# Skills run their TypeScript scripts with it on the host, so the version is
# pinned: an older or newer bun gets replaced. Containers bring their own.
install_bun() {
    if in_container; then
        echo -e "${YELLOW}⚠${NC} Container detected, skipping bun"
        return
    fi

    local bin="$HOME/.bun/bin/bun"
    if [[ "$("$bin" --version 2>/dev/null)" == "$BUN_VERSION" ]]; then
        echo -e "${GREEN}✓${NC} bun $BUN_VERSION"
    elif [[ "$DRY_RUN" == true ]]; then
        echo -e "${BLUE}→${NC} Would install bun $BUN_VERSION to ~/.bun/bin"
        return
    else
        local os arch asset
        case "$(uname -s)" in Darwin) os=darwin ;; *) os=linux ;; esac
        case "$(uname -m)" in arm64|aarch64) arch=aarch64 ;; *) arch=x64 ;; esac
        asset="bun-$os-$arch"
        echo "Installing bun $BUN_VERSION to ~/.bun/bin..."
        download_zipped_binary \
            "https://github.com/oven-sh/bun/releases/download/bun-v${BUN_VERSION}/${asset}.zip" \
            "$asset/bun" "$HOME/.bun/bin"
        ln -sf bun "$HOME/.bun/bin/bunx"
        if [[ "$("$bin" --version)" != "$BUN_VERSION" ]]; then
            echo -e "${RED}✗${NC} bun install failed" >&2
            return 1
        fi
        echo -e "${GREEN}✓${NC} bun $BUN_VERSION installed"
    fi

    # A second bun on PATH (mise on Omarchy, brew) can shadow this one
    local other
    other="$(type -ap bun | grep -vxF "$bin" | head -1 || true)"
    if [[ -n "$other" ]]; then
        echo -e "${YELLOW}⚠${NC} Another bun is on PATH: $other. Remove it so ~/.bun/bin/bun is the only one."
    fi
}
