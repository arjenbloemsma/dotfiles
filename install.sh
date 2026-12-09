#!/usr/bin/env bash

# macOS ships bash 3.2, this script needs 4.3+ (local -n, ${var,,}).
# Re-run under Homebrew's bash, which bootstrap.sh installs.
if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 3) )); then
    for newer_bash in /opt/homebrew/bin/bash /usr/local/bin/bash; do
        [[ -x "$newer_bash" ]] && exec "$newer_bash" "$0" "$@"
    done
    echo "bash 4.3+ required, install it with: brew install bash" >&2
    exit 1
fi

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Configuration
DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN=false
VERBOSE=false

# The GitHub repo this clone comes from, as owner/name
DOTFILES_GITHUB_REPO="arjenbloemsma/dotfiles"

# The bun version every host runs. Change it here only.
BUN_VERSION="1.4.5"

source "$DOTFILES_DIR/scripts/lib/stow-packages.sh"
source "$DOTFILES_DIR/scripts/lib/download.sh"
source "$DOTFILES_DIR/scripts/lib/os.sh"
source "$DOTFILES_DIR/scripts/lib/bun.sh"

# CLI tools to install via brew (cross-platform)
INSTALL=(
    "azure-cli"
    "azure-functions-core-tools@4"
    "bat"
    "bitwarden-cli"
    "fastfetch"
    "fd"
    "flyctl"
    "fnm"
    "fzf"
    "gitleaks"
    "herdr"
    "httpie"
    "jq"
    "lefthook"
    "nvim"
    "pandoc"
    "podman"
    # pdftotext/pdftoppm — lets tooling read PDFs
    "poppler"
    "powershell"
    "rbw"
    "ripgrep"
    "semgrep"
    "sesh"
    "starship"
    "syncthing"
    "tmux"
    "tree"
    "zoxide"
)

# Nerd Fonts — casks on macOS, manual install on Linux
FONTS=(
    "font-hack-nerd-font"
    "font-jetbrains-mono-nerd-font"
    "font-symbols-only-nerd-font"
)

# GUI apps — Homebrew casks (macOS only). Linux uses APPS_FLATPAK below.
APPS=(
    "balenaetcher"
    "claude-code"
    "firefox"
    "ghostty"
    "microsoft-azure-storage-explorer"
    "pgadmin4"
    "protonvpn"
    "tailscale-app"
    "vlc"
)

# GUI apps for Linux — Flathub IDs. Subset of APPS that's actually on flathub.
# pgadmin4, microsoft-azure-storage-explorer, claude-code: parked as devtools
# (revisit later). balenaetcher: macOS-only workflows.
APPS_FLATPAK=(
    "org.mozilla.firefox"
    "org.videolan.VLC"
)

# Get app name for package on specific OS
get_app_name() {
    local package="$1"
    local os="$2"

    case "$package" in
        nvim) echo "neovim" ;;
        bitwarden-cli)
            case "$os" in
                macos) echo "bitwarden-cli" ;;
                *) ;; # Linux: installed as a binary to ~/.local/bin
            esac
            ;;
        ghostty) ;; # cask, installed with APPS
        yabai) echo "asmvik/formulae/yabai" ;;
        skhd) echo "asmvik/formulae/skhd" ;;
        azure-functions-core-tools@4) echo "azure/functions/azure-functions-core-tools@4" ;;
        *) echo "$package" ;;
    esac
}

# Execute or dry-run a command
execute() {
    if [[ "$DRY_RUN" == true ]]; then
        if [[ "$VERBOSE" == true ]]; then
            echo -e "${BLUE}→${NC} Would run: $*"
        fi
    else
        "$@"
    fi
}

# Print message respecting dry-run and verbose
print_action() {
    local message="$1"
    local force="${2:-false}"

    # Always print if force=true, otherwise respect verbose
    if [[ "$force" == true ]] || [[ "$VERBOSE" == true ]]; then
        if [[ "$DRY_RUN" == true ]]; then
            echo -e "${BLUE}→${NC} Would $message"
        else
            echo -e "${BLUE}→${NC} $message"
        fi
    fi
}

# Append OS-specific stow packages to the given array (passed by name).
append_os_packages() {
    local -n target=$1
    local os
    os=$(detect_os)
    if [[ "$os" == "macos" ]]; then
        target+=("${STOW_PACKAGES_MACOS[@]}")
    else
        target+=("${STOW_PACKAGES_LINUX[@]}")
        # Only add the sway package if sway is installed. Checking for the
        # binary is more reliable than checking the distro.
        if command -v sway >/dev/null 2>&1; then
            target+=("${STOW_PACKAGES_SWAY[@]}")
        fi
        if [[ "$os" == "omarchy" ]]; then
            target+=("${STOW_PACKAGES_OMARCHY[@]}")
        fi
    fi
}

# Check prerequisites
check_prerequisites() {
    echo "Checking prerequisites..."

    command -v git >/dev/null 2>&1 || { echo -e "${RED}✗${NC} git not installed"; exit 1; }
    echo -e "${GREEN}✓${NC} git"

    command -v stow >/dev/null 2>&1 || { echo -e "${RED}✗${NC} stow not installed"; exit 1; }
    echo -e "${GREEN}✓${NC} stow"

    if [[ "$(detect_os)" == "macos" ]]; then
        command -v brew >/dev/null 2>&1 || { echo -e "${RED}✗${NC} homebrew not installed"; exit 1; }
        echo -e "${GREEN}✓${NC} homebrew"
    fi

    echo ""
}

# Bitwarden CLI as a binary in ~/.local/bin, for hosts without brew
install_bw() {
    command -v bw >/dev/null 2>&1 && return
    mkdir -p "$HOME/.local/bin"
    echo "Installing Bitwarden CLI to ~/.local/bin..."
    download_zipped_binary \
        "https://vault.bitwarden.com/download/?app=cli&platform=linux" \
        bw "$HOME/.local/bin"
}

# gitleaks and lefthook as binaries in ~/.local/bin, for hosts without brew.
# The hooks of this repo need both (see setup_secret_scan_hooks).
install_secret_scan_tools() {
    local arch version
    arch="$(uname -m)"
    # Git runs the hooks with the shell's PATH; make sure this run has it too
    [[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || export PATH="$HOME/.local/bin:$PATH"
    if ! command -v gitleaks >/dev/null 2>&1; then
        echo "Installing gitleaks to ~/.local/bin..."
        version="$(latest_release_version gitleaks/gitleaks)"
        local gitleaks_arch="x64"
        [[ "$arch" == "aarch64" ]] && gitleaks_arch="arm64"
        download_tarred_binary \
            "https://github.com/gitleaks/gitleaks/releases/download/v${version}/gitleaks_${version}_linux_${gitleaks_arch}.tar.gz" \
            gitleaks "$HOME/.local/bin"
    fi
    if ! command -v lefthook >/dev/null 2>&1; then
        echo "Installing lefthook to ~/.local/bin..."
        version="$(latest_release_version evilmartians/lefthook)"
        download_binary \
            "https://github.com/evilmartians/lefthook/releases/download/v${version}/lefthook_${version}_Linux_${arch}" \
            "$HOME/.local/bin/lefthook"
    fi
}

# Provision a Fedora Atomic host for the devpod-based workflow.
# Host stays minimal: host packages (tmux, stow, syncthing) come from
# rpm-ostree layering in bootstrap.sh; user-space host tools that
# can't or shouldn't be layered install to ~/.local/bin and
# ~/.docker/cli-plugins/. Per-project dev environments live in each
# repo's .devcontainer/ and run via `devpod up <repo>`.
setup_fedora_atomic_host() {
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${BLUE}→${NC} Would install starship, devpod, bw, gitleaks, lefthook and docker-compose, enable podman and tailscaled, set the time servers, and power off at 5% battery"
        echo ""
        return
    fi
    mkdir -p "$HOME/.local/bin"
    if ! command -v starship >/dev/null 2>&1; then
        echo "Installing starship to ~/.local/bin..."
        # Installer prints ~50 lines of per-shell setup notes — redirect to
        # /dev/null. Verify the binary lands and runs, since "installer exited
        # 0" alone is not proof of a working binary.
        if curl -sS https://starship.rs/install.sh | sh -s -- -y -b "$HOME/.local/bin" >/dev/null \
            && [[ -x "$HOME/.local/bin/starship" ]] \
            && "$HOME/.local/bin/starship" --version >/dev/null 2>&1; then
            echo -e "${GREEN}✓${NC} starship installed"
        else
            echo -e "${RED}✗${NC} starship install failed" >&2
            return 1
        fi
    fi
    if ! command -v devpod >/dev/null 2>&1; then
        echo "Installing devpod to ~/.local/bin..."
        download_binary \
            "https://github.com/loft-sh/devpod/releases/latest/download/devpod-linux-amd64" \
            "$HOME/.local/bin/devpod"
    fi
    install_bw
    install_secret_scan_tools
    # docker-compose v2. `podman compose` looks in ~/.docker/cli-plugins/
    # and delegates to whatever it finds there. Needed because devpod
    # calls `compose ls`, which podman-compose v1 doesn't support.
    if [[ ! -x "$HOME/.docker/cli-plugins/docker-compose" ]]; then
        echo "Installing docker-compose v2 to ~/.docker/cli-plugins/..."
        download_binary \
            "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-x86_64" \
            "$HOME/.docker/cli-plugins/docker-compose"
    fi
    # podman's user socket exposes a Docker-compatible API at
    # /run/user/$UID/podman/podman.sock. docker-compose v2 (and devpod
    # through it) talks to this as if it were a Docker daemon.
    systemctl --user enable --now podman.socket >/dev/null
    sudo systemctl enable --now tailscaled >/dev/null
    # devpod provider: tell its 'docker' provider to use podman + the
    # podman user socket. devpod runs subprocesses with a clean env, so
    # the shell-level DOCKER_HOST does not carry through; the value has
    # to live in devpod's own provider config.
    devpod provider add docker 2>/dev/null || true
    devpod provider set-options docker \
        -o DOCKER_PATH=podman \
        -o DOCKER_HOST="unix:///run/user/$UID/podman/podman.sock" >/dev/null
    # Dotfiles hook: devpod clones this repo inside every container and runs
    # the configured script, which stows the devcontainer-only packages.
    devpod context set-options \
        -o DOTFILES_URL=https://github.com/arjenbloemsma/dotfiles \
        -o DOTFILES_SCRIPT=scripts/devcontainer-install.sh >/dev/null
    "$DOTFILES_DIR/scripts/setup-time-sync.sh"
    "$DOTFILES_DIR/scripts/setup-low-battery-poweroff.sh"
    echo -e "${GREEN}✓${NC} Fedora Atomic: host provisioned (per-project dev envs via devpod)"
    echo ""
}

# Provision an Omarchy host. Omarchy ships its own desktop and dev tools;
# host packages come from pacman in bootstrap.sh.
setup_omarchy_host() {
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${BLUE}→${NC} Would install bw, gitleaks and lefthook, enable sshd and tailscaled, set the time servers, hibernate after lid close, and power off at 5% battery"
        echo ""
        return
    fi
    install_bw
    install_secret_scan_tools
    sudo systemctl enable --now sshd >/dev/null
    sudo systemctl enable --now tailscaled >/dev/null
    "$DOTFILES_DIR/scripts/setup-time-sync.sh"
    "$DOTFILES_DIR/scripts/setup-lid-hibernate.sh"
    "$DOTFILES_DIR/scripts/setup-low-battery-poweroff.sh"
    echo -e "${GREEN}✓${NC} Omarchy: host provisioned"
    echo ""
}

# Provision a macOS host for the devpod-based workflow.
# Installs the devpod CLI via brew, points its docker provider at podman
# (Mac uses a podman machine, not a system daemon), and sets the dotfiles
# context options so every devcontainer gets the personal config.
setup_macos_devpod_host() {
    if ! podman machine list --format '{{.Name}}' 2>/dev/null | grep -q .; then
        echo "Initializing podman machine..."
        # Sized for parallel TS/Svelte builds and an LSP that sits at ~1-2 GiB.
        podman machine init --cpus 4 --memory 4096 --disk-size 100
    fi
    if ! podman machine list --format '{{.Running}}' 2>/dev/null | grep -q true; then
        echo "Starting podman machine..."
        podman machine start
    fi
    if ! command -v devpod >/dev/null 2>&1; then
        echo "Installing devpod via brew..."
        brew trust --tap loft-sh/tap
        brew install loft-sh/tap/devpod
    fi
    devpod provider add docker 2>/dev/null || true
    devpod provider set-options docker \
        -o DOCKER_PATH=podman >/dev/null
    devpod context set-options \
        -o DOTFILES_URL=https://github.com/arjenbloemsma/dotfiles \
        -o DOTFILES_SCRIPT=scripts/devcontainer-install.sh >/dev/null
    echo -e "${GREEN}✓${NC} macOS: devpod provisioned"
    echo ""
}

# Print the given brew formulae or casks that are not installed yet.
missing_brew() {
    local kind=$1
    shift
    local installed name
    local -a missing=()
    installed=" $(brew list "--$kind" -1 | tr '\n' ' ') "
    for name in "$@"; do
        # Tap formulae (owner/tap/name) are listed by their last part
        [[ "$installed" == *" ${name##*/} "* ]] || missing+=("$name")
    done
    echo "${missing[*]:-nothing}"
}

# Reinstall apps that Homebrew lists as installed while the app itself is
# gone, for example after an install that was cancelled halfway.
reinstall_missing_apps() {
    local cask kind name
    local -a missing=()
    while IFS=$'\t' read -r cask kind name; do
        case "$kind" in
            app) [[ -e "/Applications/$name" ]] && continue ;;
            pkg) pkgutil --pkgs="$name" 2>/dev/null | grep -q . && continue ;;
        esac
        [[ " ${missing[*]} " == *" $cask "* ]] || missing+=("$cask")
    done < <(brew info --cask --json=v2 "${APPS[@]}" | jq -r '
        .casks[] | select(.installed) | .token as $t | .artifacts[]
        | (.app? // empty | .[] | strings | "\($t)\tapp\t\(.)"),
          (.uninstall? // empty | .[] | .pkgutil? // empty
           | (if type == "array" then .[] else . end) | "\($t)\tpkg\t\(.)")')

    if (( ${#missing[@]} > 0 )); then
        echo -e "${YELLOW}→${NC} reinstalling missing apps: ${missing[*]}"
        brew reinstall --cask "${missing[@]}"
    fi
}

# Install applications
install_applications() {
    local os=$(detect_os)
    local -a formulae=()
    local -a packages=("${INSTALL[@]}")

    # Add OS-specific packages
    append_os_packages packages

    if [[ "$os" == "fedora" ]] && [[ -f /run/ostree-booted ]]; then
        setup_fedora_atomic_host
        return
    fi

    if [[ "$os" == "omarchy" ]]; then
        setup_omarchy_host
        return
    fi

    echo "Installing applications for $os..."

    for package in "${packages[@]}"; do
        local app_name
        app_name=$(get_app_name "$package" "$os")
        [[ -n "$app_name" ]] && formulae+=("$app_name")
    done

    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${BLUE}→${NC} Would install formulae: $(missing_brew formula "${formulae[@]}")"
        echo -e "${BLUE}→${NC} Would install apps: $(missing_brew cask "${APPS[@]}")"
        echo ""
        return
    fi

    # Install formulae
    case "$os" in
        macos|ubuntu|debian)
            if command -v brew >/dev/null 2>&1; then
                # Homebrew only loads formulae from a tap once it is trusted.
                # Trust the whole tap of each formula listed here, because an
                # upgrade can load other formulae from it.
                local formula
                for formula in "${formulae[@]}"; do
                    if [[ "$formula" == */*/* ]]; then
                        brew trust --tap "${formula%/*}"
                    fi
                done
                brew install "${formulae[@]}"
            else
                echo -e "${YELLOW}⚠${NC} Homebrew not found, skipping"
                return
            fi
            ;;
        *)
            echo -e "${YELLOW}⚠${NC} Unknown OS, skipping"
            return
            ;;
    esac

    # Install tools that need custom install on Linux
    if [[ "$os" != "macos" ]]; then
        if ! command -v bw >/dev/null 2>&1; then
            echo "Installing Bitwarden CLI..."
            download_zipped_binary \
                "https://vault.bitwarden.com/download/?app=cli&platform=linux" \
                bw "$HOME/.local/bin"
        fi
    fi

    # Install Node LTS via fnm (needed by Mason for LSPs)
    if command -v fnm >/dev/null 2>&1 && ! command -v node >/dev/null 2>&1; then
        echo "Installing Node LTS via fnm..."
        eval "$(fnm env --shell bash)" && fnm install --lts
        fnm default lts-latest # persist across shells, fnm env alone is session-only
    fi

    # Skip fonts and GUI apps in containers
    if in_container; then
        echo -e "${YELLOW}⚠${NC} Container detected, skipping fonts and GUI apps"
    else
        # Install Nerd Fonts (macOS only — the Linux shell + tmux setup uses a
        # bare prompt and default status bar that don't need icon glyphs).
        if [[ "$os" == "macos" ]] && command -v brew >/dev/null 2>&1; then
            echo "Installing fonts..."
            brew install --cask "${FONTS[@]}"
        fi

        # Install GUI apps
        echo "Installing apps..."
        if [[ "$os" == "macos" ]] && command -v brew >/dev/null 2>&1; then
            brew install --cask "${APPS[@]}"
            reinstall_missing_apps
        elif command -v flatpak >/dev/null 2>&1; then
            flatpak remote-add --if-not-exists --user flathub https://flathub.org/repo/flathub.flatpakrepo
            flatpak install --user -y flathub "${APPS_FLATPAK[@]}"
        else
            echo -e "${YELLOW}⚠${NC} flatpak not found, skipping GUI apps"
        fi

        # Fedora Wayland: use foot instead of ghostty
        if [[ "$os" == "fedora" ]]; then
            if command -v foot >/dev/null 2>&1; then
                echo -e "${GREEN}✓${NC} foot terminal present"
            else
                echo -e "${YELLOW}⚠${NC} foot terminal not found, install via: sudo dnf install foot"
            fi
        fi

        if [[ "$os" == "macos" ]]; then
            setup_macos_devpod_host
        fi
    fi

    echo -e "${GREEN}✓${NC} Applications installed"
    echo ""
}

# Classify each conflict for a package and auto-resolve safe ones.
# Categories:
# - Path resolves into the dotfiles repo (already stowed via direct symlink or tree-folded
#   parent dir) → no-op; stow will refresh the link as part of restow.
# - Real file with content identical to dotfiles version → remove (safe replace).
# - Real file with differing content → unresolvable; human must reconcile.
# - Directory → unresolvable; recursive auto-merge is unsafe.
# - Symlink pointing outside the dotfiles repo → unresolvable.
# Returns 0 if package is clear, 1 if any unresolvable conflicts remain.
classify_and_resolve_conflicts() {
    local package="$1"
    local -a unresolvable=()

    # Walk the package via `git ls-files`: every tracked file maps to a target symlink at
    # $HOME/<rel_path>. Using git as the source of truth means the walk respects .gitignore
    # (so junk like .DS_Store, lockfiles, and backup dirs are excluded by the same rules
    # that keep them out of the repo).
    while IFS= read -r -d '' rel_path; do
        [[ -z "$rel_path" ]] && continue

        local target_file="$HOME/$rel_path"
        local source_file="$DOTFILES_DIR/$package/$rel_path"

        # Nothing there → no conflict
        [[ ! -e "$target_file" ]] && continue

        # CRITICAL SAFETY: bash's -ef returns true when both paths point to
        # the same file on disk, no matter what symlinks are in between.
        # Catches every "already stowed" shape — including when the file is
        # reached through a symlinked parent directory. Without this, the
        # next check would see target and source as identical, run `rm`, and
        # delete the dotfiles source through the symlink chain.
        if [[ "$target_file" -ef "$source_file" ]]; then
            continue
        fi

        # Symlink pointing somewhere other than the source (or broken)
        if [[ -L "$target_file" ]]; then
            local link_dest
            link_dest=$(readlink -f "$target_file" 2>/dev/null || readlink "$target_file")
            unresolvable+=("symlink → $link_dest: $rel_path")
            continue
        fi

        # Directory always needs human review
        if [[ -d "$target_file" ]]; then
            unresolvable+=("directory: $rel_path")
            continue
        fi

        # Real file: identical content → safe auto-resolve. Differing content → show
        # the diff and ask for approval; accepting replaces the local file, declining
        # marks the package unresolvable and aborts.
        if cmp -s "$target_file" "$source_file" 2>/dev/null; then
            if [[ "$DRY_RUN" == false ]]; then
                rm -f "$target_file"
            fi
            print_action "resolved (identical): $rel_path" false
        elif [[ "$DRY_RUN" == true ]]; then
            unresolvable+=("differs (dry-run, skipped prompt): $rel_path")
        else
            echo -e "${YELLOW}⚠${NC} $rel_path differs from dotfiles version" >&2
            echo "─── diff: $target_file vs $source_file ───" >&2
            diff "$target_file" "$source_file" || true
            echo "─── end diff ───" >&2
            local ans
            read -r -p "Replace? [y/N] " ans </dev/tty
            if [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]]; then
                rm -f "$target_file"
                print_action "replaced after approval: $rel_path" false
            else
                unresolvable+=("differs (declined): $rel_path")
            fi
        fi
    done < <(git -C "$DOTFILES_DIR/$package" ls-files -z)

    if [[ ${#unresolvable[@]} -gt 0 ]]; then
        echo -e "${RED}✗${NC} $package — unresolvable conflicts:" >&2
        for entry in "${unresolvable[@]}"; do
            echo -e "${RED}  ✗${NC} $entry" >&2
        done
        return 1
    fi

    return 0
}

# Setup git config.local
setup_git_config() {
    echo "Checking git config..."

    local config_local="$HOME/.config/git/config.local"
    local old_config="$HOME/.gitconfig.local"

    if [[ ! -f "$config_local" && -f "$old_config" ]]; then
        print_action "migrate $old_config to XDG location" true
        execute mkdir -p "$HOME/.config/git"
        execute mv "$old_config" "$config_local"
    fi

    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${BLUE}→${NC} Would check git user.name and user.email against the vault"
        echo ""
        return
    fi

    # The vault holds the correct name and email, so they stay out of this
    # public repo. Item body: "name=..." and "email=..." lines, then a note after ---
    echo ""
    login_vault
    local identity name email
    if ! identity=$(rbw get git-identity 2>/dev/null); then
        echo -e "${RED}✗${NC} vault item git-identity not found" >&2
        exit 1
    fi
    identity=$(sed '/^---$/,$d' <<<"$identity")
    name=$(sed -n 's/^name=//p' <<<"$identity" | head -1)
    email=$(sed -n 's/^email=//p' <<<"$identity" | head -1)
    if [[ -z "$name" || -z "$email" ]]; then
        echo -e "${RED}✗${NC} vault item git-identity needs name= and email= lines" >&2
        exit 1
    fi

    local current_name current_email ans
    current_name=$(git config --global --includes user.name || true)
    current_email=$(git config --global --includes user.email || true)
    if [[ "$current_name" == "$name" && "$current_email" == "$email" ]]; then
        echo -e "${GREEN}✓${NC} git user.name and user.email match the vault"
        echo ""
        return
    fi

    # Ask before replacing a name or email that is already set
    if [[ -n "$current_name" || -n "$current_email" ]]; then
        echo -e "${YELLOW}⚠${NC} git identity differs from the vault"
        echo "    current: $current_name <$current_email>"
        echo "    vault:   $name <$email>"
        read -r -p "Replace with the vault values? [y/N] " ans </dev/tty
        if [[ "${ans,,}" != "y" && "${ans,,}" != "yes" ]]; then
            echo -e "${YELLOW}→${NC} kept the current git identity"
            echo ""
            return
        fi
    fi

    echo -e "${BLUE}→${NC} set git user.name and user.email from the vault"
    mkdir -p "$HOME/.config/git"
    git config --file "$config_local" user.name "$name"
    git config --file "$config_local" user.email "$email"

    echo ""
}

# Pin the vault prompt to the terminal. The plain pinentry binary resolves to
# whatever is installed, which can be a GUI window.
setup_rbw_config() {
    command -v rbw >/dev/null 2>&1 || return
    command -v pinentry-curses >/dev/null 2>&1 || return

    echo "Checking rbw config..."

    local want="pinentry-curses"
    local current
    # A fresh rbw has no config file, so show fails; that means nothing is set
    current=$(rbw config show 2>/dev/null | grep -o '"pinentry": *"[^"]*"' | cut -d'"' -f4) || current=""

    if [[ "$current" == "$want" ]]; then
        echo -e "${GREEN}✓${NC} rbw pinentry is $want"
    else
        print_action "set rbw pinentry to $want" true
        execute rbw config set pinentry "$want"
    fi

    echo ""
}

# Join the tailnet, limit SSH to it, log in to Vaultwarden and start Proton VPN
# on boot. Each step needs the one before: Vaultwarden is only reachable over
# the tailnet, and the Proton config comes from Vaultwarden.
# Fedora Atomic and Omarchy. macOS only joins the tailnet: its firewall and
# Proton VPN are apps. Each step skips what is already done.
setup_network_access() {
    local os
    os=$(detect_os)
    if [[ "$os" != "macos" && "$os" != "omarchy" ]] && ! [[ "$os" == "fedora" && -f /run/ostree-booted ]]; then
        return 0
    fi
    [[ "$DRY_RUN" == true ]] && return 0

    join_tailnet
    [[ "$os" == "macos" ]] && return 0
    restrict_ssh_to_tailnet
    login_vault
    start_proton_vpn
}

join_tailnet() {
    echo "Checking tailnet..."

    local -a tailscale=(tailscale)
    local -a tailscale_up=(sudo tailscale up)
    if [[ "$(detect_os)" == "macos" ]]; then
        # The app's CLI talks to the running app, so start it first
        tailscale=(/Applications/Tailscale.app/Contents/MacOS/Tailscale)
        tailscale_up=("${tailscale[@]}" up)
        open -a Tailscale
        echo "Waiting for Tailscale to start, allow its VPN configuration if macOS asks..."
        local tries=0
        until "${tailscale[@]}" status --json >/dev/null 2>&1; do
            if (( ++tries > 60 )); then
                echo -e "${RED}✗${NC} Tailscale did not start" >&2
                exit 1
            fi
            sleep 2
        done
    fi

    # Only online counts: a node deleted in the admin console still reports
    # a working status. A node that just started needs a few seconds to get there.
    local online=false
    for _ in {1..10}; do
        if "${tailscale[@]}" status --json --peers=false 2>/dev/null | grep -q '"Online": true'; then
            online=true
            break
        fi
        sleep 2
    done

    if [[ "$online" == true ]]; then
        echo -e "${GREEN}✓${NC} on the tailnet"
    else
        echo -e "${YELLOW}→${NC} joining the tailnet, open the printed URL to log in"
        # Always sign in fresh: a kept key of a deleted node is refused
        if ! "${tailscale_up[@]}" --force-reauth; then
            echo -e "${RED}✗${NC} could not join the tailnet" >&2
            exit 1
        fi
    fi

    echo ""
}

# Accept SSH only over the tailnet. Only hosts with ufw (Omarchy).
restrict_ssh_to_tailnet() {
    command -v ufw >/dev/null 2>&1 || return 0

    echo "Checking SSH firewall rules..."

    local rules rule
    rules=$(sudo ufw show added)
    if [[ "$rules" != *"allow in on tailscale0 to any port 22 proto tcp"* ]]; then
        print_action "allow SSH on tailscale0" true
        sudo ufw allow in on tailscale0 to any port 22 proto tcp >/dev/null
    fi
    # Remove every other rule that opens port 22
    while IFS= read -r rule; do
        print_action "remove rule: $rule" true
        # shellcheck disable=SC2086 # the rule is split into ufw arguments
        sudo ufw delete ${rule#ufw } >/dev/null
    done < <(grep -E '^ufw (allow|limit) (.* )?((22|ssh|SSH|OpenSSH)(/tcp)?|port 22)( |$)' <<<"$rules" \
        | grep -v 'tailscale0' || true)

    echo -e "${GREEN}✓${NC} SSH only on tailscale0"
    echo ""
}

# Point rbw at Vaultwarden and log in. Asks for the email once.
login_vault() {
    # Install calls this from more than one step; once per run is enough
    [[ "${VAULT_READY:-false}" == true ]] && return 0

    echo "Checking Vaultwarden login..."

    local base_url="https://vault.bloemium.ninja"
    local config email
    # A fresh rbw has no config file, so show fails; that means nothing is set
    config=$(rbw config show 2>/dev/null) || config=""
    if [[ "$(grep -o '"base_url": *"[^"]*"' <<<"$config" | cut -d'"' -f4)" != "$base_url" ]]; then
        print_action "set rbw base_url to $base_url" true
        rbw config set base_url "$base_url"
    fi
    if ! grep -q '"email": *"[^"]' <<<"$config"; then
        while [[ -z "${email:-}" ]]; do
            read -r -p "Vaultwarden email: " email </dev/tty
        done
        rbw config set email "$email"
    fi
    if ! rbw unlocked >/dev/null 2>&1; then
        if ! { rbw login && rbw unlock; }; then
            echo -e "${RED}✗${NC} could not log in to Vaultwarden" >&2
            exit 1
        fi
    fi

    # The local copy only has items from the last sync
    if ! rbw sync; then
        echo -e "${RED}✗${NC} could not sync with Vaultwarden" >&2
        exit 1
    fi

    VAULT_READY=true
    echo -e "${GREEN}✓${NC} Vaultwarden unlocked"
    echo ""
}

# Install this host's Proton config from the vault and start it on boot.
start_proton_vpn() {
    local item
    item="proton-wireguard-$(hostname -s)"

    echo "Checking Proton VPN..."

    if ! rbw get "$item" >/dev/null 2>&1; then
        echo -e "${RED}✗${NC} vault item $item not found" >&2
        echo "    Create a WireGuard config in the Proton dashboard, store it as $item and re-run." >&2
        exit 1
    fi

    "$DOTFILES_DIR/scripts/setup-proton-vpn.sh"

    # The tunnel cuts off IPv6, so a control connection tailscaled opened over
    # IPv6 before the tunnel came up stalls. Start tailscaled after the tunnel.
    local drop_in="/etc/systemd/system/tailscaled.service.d/after-proton.conf"
    local tmp
    tmp=$(mktemp)
    printf '[Unit]\nAfter=wg-quick@proton.service\n' > "$tmp"
    if ! cmp -s "$tmp" "$drop_in"; then
        echo -e "${YELLOW}→${NC} writing $drop_in"
        sudo install -D -m 644 -o root -g root "$tmp" "$drop_in"
        sudo systemctl daemon-reload
    fi
    rm -f "$tmp"

    local was_running=false
    systemctl is-active --quiet wg-quick@proton && was_running=true
    sudo systemctl enable --now wg-quick@proton >/dev/null
    # tailscale up ran before the tunnel, so reconnect through it
    if [[ "$was_running" == false ]]; then
        echo -e "${YELLOW}→${NC} restarting tailscaled to reconnect through the tunnel"
        sudo systemctl restart tailscaled
    fi
    echo -e "${GREEN}✓${NC} Proton VPN starts on boot"
    echo ""
}

# One SSH key per device, named id_ed25519 and commented arjen@<hostname>. It
# has no passphrase, like the other cattle machines. The public key still has
# to be added to the authorized_keys of every machine this device should reach.
setup_ssh_key() {
    echo "Checking SSH key..."

    local key="$HOME/.ssh/id_ed25519"
    if [[ -f "$key" ]]; then
        echo -e "${GREEN}✓${NC} SSH key exists: $(awk '{print $NF}' "$key.pub")"
    else
        print_action "create the SSH key arjen@$(hostname -s)" true
        execute ssh-keygen -q -t ed25519 -N "" -C "arjen@$(hostname -s)" -f "$key"
    fi

    echo ""
}

# Push this clone over SSH. bootstrap.sh clones over HTTPS, which cannot push.
# GitHub gets its own key per device, id_ed25519_github, made like the device
# key above. The key is wired through core.sshCommand of this clone only, so
# no global git or ssh config changes. Adding the public key to GitHub stays a
# manual step: origin switches on the first run after GitHub accepts the key.
setup_dotfiles_remote() {
    echo "Checking dotfiles remote..."

    local key="$HOME/.ssh/id_ed25519_github"
    local ssh_url="git@github.com:$DOTFILES_GITHUB_REPO.git"
    local ssh_command="ssh -i ~/.ssh/id_ed25519_github -o IdentitiesOnly=yes"
    local keys_page="https://github.com/settings/keys"

    local origin current_command
    origin=$(git -C "$DOTFILES_DIR" config --local --get remote.origin.url 2>/dev/null || true)
    current_command=$(git -C "$DOTFILES_DIR" config --local --get core.sshCommand 2>/dev/null || true)

    case "$origin" in
        "$ssh_url"|"${ssh_url%.git}") ;;
        "https://github.com/$DOTFILES_GITHUB_REPO"|"https://github.com/$DOTFILES_GITHUB_REPO.git") ;;
        "ssh://git@github.com/$DOTFILES_GITHUB_REPO"|"ssh://git@github.com/$DOTFILES_GITHUB_REPO.git") ;;
        *)
            echo -e "${YELLOW}→${NC} origin is ${origin:-not set}, not the dotfiles GitHub repo, skipped"
            echo ""
            return 0
            ;;
    esac

    if [[ -n "$current_command" && "$current_command" != "$ssh_command" ]]; then
        echo -e "${YELLOW}→${NC} this clone has its own core.sshCommand ($current_command), skipped"
        echo ""
        return 0
    fi

    if [[ "$origin" == "$ssh_url" && "$current_command" == "$ssh_command" && -f "$key" ]]; then
        echo -e "${GREEN}✓${NC} origin already uses SSH with the GitHub key, nothing to change"
        echo ""
        return 0
    fi

    if [[ ! -f "$key" ]]; then
        print_action "create the GitHub SSH key arjen@$(hostname -s)" true
        execute ssh-keygen -q -t ed25519 -N "" -C "arjen@$(hostname -s)" -f "$key"
    fi

    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${BLUE}→${NC} Would ask GitHub whether it accepts $key"
        echo -e "${BLUE}→${NC} Would set origin to $ssh_url and core.sshCommand of this clone, if it does"
        echo ""
        return 0
    fi

    # BatchMode never prompts, accept-new takes GitHub's host key on first contact
    local probe="ssh -i $key -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10"
    if GIT_SSH_COMMAND="$probe" git ls-remote "$ssh_url" HEAD >/dev/null 2>&1; then
        git -C "$DOTFILES_DIR" config --local core.sshCommand "$ssh_command"
        git -C "$DOTFILES_DIR" remote set-url origin "$ssh_url"
        echo -e "${GREEN}✓${NC} origin set to $ssh_url, using the GitHub key"
    else
        echo -e "${YELLOW}⚠${NC} GitHub does not accept this key yet, origin stays $origin"
        echo "    Public key:"
        echo "    $(cat "$key.pub")"
        echo "    Add it at $keys_page, then re-run ./install.sh"
    fi

    echo ""
}

# Dark mode for GTK4 and libadwaita apps, which read this through the desktop
# portal. GTK3 apps read the stowed gtk-3.0/settings.ini instead.
# Fedora only. Omarchy's theme switcher sets these itself.
setup_dark_mode() {
    [[ "$(detect_os)" == "fedora" ]] || return 0
    command -v gsettings >/dev/null 2>&1 || return

    echo "Checking dark mode..."

    local schema="org.gnome.desktop.interface"
    local key value
    for key in color-scheme:prefer-dark gtk-theme:Adwaita-dark; do
        value="${key#*:}"
        key="${key%%:*}"
        if [[ "$(gsettings get "$schema" "$key" 2>/dev/null)" == "'$value'" ]]; then
            echo -e "${GREEN}✓${NC} $key is $value"
        else
            print_action "set $key to $value" true
            execute gsettings set "$schema" "$key" "$value"
        fi
    done

    echo ""
}

# Brave Origin as the default browser on the Linux desktops (bootstrap.sh
# installs it). On Fedora Atomic the package only exists after the reboot that
# follows the first bootstrap pass, so this skips until then.
setup_default_browser() {
    local os
    os="$(detect_os)"
    [[ "$os" == "fedora" || "$os" == "omarchy" ]] || return 0
    command -v xdg-settings >/dev/null 2>&1 || return 0

    echo "Checking default browser..."

    local desktop="brave-origin.desktop"
    if [[ ! -f "/usr/share/applications/$desktop" ]]; then
        echo -e "${YELLOW}!${NC} Brave Origin is not installed yet. Reboot if bootstrap just layered it, then re-run."
        echo ""
        return 0
    fi

    # Omarchy sets $BROWSER, which xdg-settings refuses to set through. Its
    # Hyprland list also answers every read with omarchy-browser.desktop, and
    # xdg-settings reads back what it set. Without a desktop it sees only
    # mimeapps.list, where the browser itself is kept.
    local xdg=(env -u BROWSER XDG_CURRENT_DESKTOP= xdg-settings)

    if [[ "$("${xdg[@]}" get default-web-browser 2>/dev/null)" == "$desktop" ]]; then
        echo -e "${GREEN}✓${NC} Brave Origin is the default browser"
    else
        print_action "set Brave Origin as the default browser" true
        execute "${xdg[@]}" set default-web-browser "$desktop"
    fi

    echo ""
}

# Scripts and skills use ~/drive for Proton Drive on every machine. macOS fixes
# the sync folder location, so there ~/drive links to it. The folder appears
# once the Proton Drive app is signed in. Elsewhere ~/drive is the sync folder.
setup_drive_link() {
    echo "Checking drive link..."

    local link="$HOME/drive" target="" folder
    for folder in "$HOME"/Library/CloudStorage/ProtonDrive-*-folder; do
        [[ -d "$folder" ]] && target="$folder"
    done

    if [[ -z "$target" && -d "$link" && ! -L "$link" ]]; then
        echo -e "${GREEN}✓${NC} ~/drive is the sync folder"
    elif [[ -z "$target" ]]; then
        echo -e "${YELLOW}!${NC} No Proton Drive folder found. Sign in to Proton Drive and re-run."
    elif [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then
        echo -e "${GREEN}✓${NC} ~/drive links to Proton Drive"
    elif [[ -e "$link" || -L "$link" ]]; then
        echo -e "${RED}✗${NC} ~/drive exists and is not a link to $target. Move it away and re-run." >&2
        exit 1
    else
        print_action "link ~/drive to $target" true
        execute ln -s "$target" "$link"
    fi

    echo ""
}

# Scan every commit and push of this repo for secrets. lefthook runs gitleaks
# from the git hooks (lefthook.yml, .gitleaks.toml). The tools come from brew,
# or from install_secret_scan_tools on Fedora Atomic and Omarchy. A missing
# tool stops the install, because the hooks cannot scan without it.
setup_secret_scan_hooks() {
    echo "Checking secret scan hooks..."

    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${BLUE}→${NC} Would install the git hooks of this repo with lefthook"
        echo ""
        return
    fi

    local tool
    for tool in gitleaks lefthook; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            echo -e "${RED}✗${NC} $tool not installed, the git hooks cannot scan for secrets" >&2
            exit 1
        fi
    done

    # Skips hooks that are already in place
    if ! (cd "$DOTFILES_DIR" && lefthook install >/dev/null); then
        echo -e "${RED}✗${NC} lefthook install failed" >&2
        exit 1
    fi
    echo -e "${GREEN}✓${NC} gitleaks scans every commit and push"
    echo ""
}

# Resolve safe conflicts and abort on anything ambiguous, BEFORE any package gets stowed.
# Single complete picture for the user instead of a half-applied bootstrap.
check_all_conflicts() {
    echo "Checking for conflicts..."

    local has_unresolvable=0
    local -a all_stow=("${STOW_PACKAGES[@]}")
    append_os_packages all_stow

    for package in "${all_stow[@]}"; do
        if [[ -d "$DOTFILES_DIR/$package" ]]; then
            if ! classify_and_resolve_conflicts "$package"; then
                has_unresolvable=1
            fi
        fi
    done

    if [[ $has_unresolvable -eq 1 ]]; then
        echo "" >&2
        echo -e "${RED}✗${NC} Bootstrap aborted — resolve the conflicts above and re-run." >&2
        echo "    For files that differ: pick the canonical version (dotfiles or local)," >&2
        echo "    update the dotfiles repo or remove the local file accordingly." >&2
        exit 1
    fi

    echo -e "${GREEN}✓${NC} No conflicts (or all auto-resolved)"
    echo ""
}

# Install a single package
install_package() {
    local package="$1"

    if [[ ! -d "$DOTFILES_DIR/$package" ]]; then
        echo -e "${YELLOW}⚠${NC} $package directory not found, skipping"
        return
    fi

    # Omarchy themes nvim itself (lua/plugins/theme.lua follows the desktop
    # theme), so the repo's fixed colorscheme stays out there.
    local -a stow_args=()
    if [[ "$package" == "nvim" && "$(detect_os)" == "omarchy" ]]; then
        stow_args+=(--ignore='colorscheme\.lua')
        local colorscheme="$HOME/.config/nvim/lua/plugins/colorscheme.lua"
        if [[ -L "$colorscheme" && "$(readlink "$colorscheme")" == *"$(basename "$DOTFILES_DIR")/"* ]]; then
            if [[ "$DRY_RUN" == true ]]; then
                echo -e "${BLUE}→${NC} Would remove ${colorscheme/#"$HOME"/"~"}"
            else
                rm "$colorscheme"
            fi
        fi
    fi

    if [[ "$DRY_RUN" == false ]]; then
        stow --target="$HOME" --restow "${stow_args[@]}" "$package"
        echo -e "${GREEN}✓${NC} $package"
    else
        echo -e "${BLUE}→${NC} Would install: $package"
    fi
}

# Keep ~/.claude/skills, agents and plugins real folders. Stow then links
# each shared skill and agent on its own, and new local ones stay out of
# the repo. A whole-folder link into the repo is replaced. Plugins hold
# Claude Code's own data, so that folder is moved out of the repo.
prepare_claude_dirs() {
    local dir
    for dir in "$HOME/.claude/skills" "$HOME/.claude/agents" "$HOME/.claude/plugins"; do
        if [[ -L "$dir" && "$(readlink "$dir")" == *"$(basename "$DOTFILES_DIR")/claude/"* ]]; then
            if [[ "$DRY_RUN" == true ]]; then
                echo -e "${BLUE}→${NC} Would replace the link ${dir/#"$HOME"/"~"} with a folder"
                continue
            fi
            rm "$dir"
            if [[ "$dir" == */plugins && -d "$DOTFILES_DIR/claude/.claude/plugins" ]]; then
                mv "$DOTFILES_DIR/claude/.claude/plugins" "$dir"
            fi
        fi
        [[ "$DRY_RUN" == true ]] || mkdir -p "$dir"
    done
}

# Install all packages
install_packages() {
    echo "Installing packages..."
    cd "$DOTFILES_DIR"
    prepare_claude_dirs

    # Stow links single files into ~/.local/bin only when it is a real folder.
    # Without it, stow links the whole folder into this repo, and every binary
    # installed there later (bw, starship, devpod) lands in the repo.
    [[ "$DRY_RUN" == true ]] || mkdir -p "$HOME/.local/bin"

    # The same for ~/.ssh, which holds the private keys.
    [[ "$DRY_RUN" == true ]] || mkdir -p -m 700 "$HOME/.ssh"

    local -a all_packages=("${STOW_PACKAGES[@]}")
    append_os_packages all_packages

    for package in "${all_packages[@]}"; do
        install_package "$package"
    done

    echo ""
}

# Install the optional private dotfiles, a second repo that holds what must
# stay out of this public one. It brings its own install.sh and is cloned by
# hand with the machine's own key.
install_private_dotfiles() {
    local private_dir="${DOTFILES_PRIVATE_DIR:-$HOME/dev/dotfiles-private}"
    if [[ ! -x "$private_dir/install.sh" ]]; then
        echo -e "${YELLOW}⚠${NC} No private dotfiles at ${private_dir/#"$HOME"/"~"}, skipping"
        echo ""
        return
    fi
    echo "Installing private dotfiles..."
    local -a args=()
    [[ "$DRY_RUN" == true ]] && args+=(--dry-run)
    "$private_dir/install.sh" ${args[@]+"${args[@]}"}
    echo ""
}

# Remove links into the dotfiles whose target was deleted from the repo.
# Stow does not clean these up on restow.
remove_broken_links() {
    echo "Removing broken links..."
    local -a all_packages=("${STOW_PACKAGES[@]}")
    append_os_packages all_packages

    # The folders each package fills, plus $HOME, ~/.config and the folders
    # in ~/.claude for links whose whole folder was removed from the repo
    local -a dirs=("$HOME" "$HOME/.config")
    local package dir
    for dir in "$HOME/.claude"/*/; do
        dirs+=("${dir%/}")
    done
    for package in "${all_packages[@]}"; do
        [[ -d "$DOTFILES_DIR/$package" ]] || continue
        while IFS= read -r dir; do
            dirs+=("$HOME${dir#"$DOTFILES_DIR/$package"}")
        done < <(find "$DOTFILES_DIR/$package" -type d)
    done

    local repo link found=false
    repo="$(basename "$DOTFILES_DIR")"
    while IFS= read -r dir; do
        [[ -d "$dir" && ! -L "$dir" ]] || continue
        for link in "$dir"/* "$dir"/.*; do
            [[ -L "$link" && ! -e "$link" ]] || continue
            [[ "$(readlink "$link")" == *"$repo/"* ]] || continue
            found=true
            if [[ "$DRY_RUN" == true ]]; then
                echo -e "${BLUE}→${NC} Would remove ${link/#"$HOME"/"~"}"
            else
                rm "$link"
                echo -e "${GREEN}✓${NC} removed ${link/#"$HOME"/"~"}"
            fi
        done
    done < <(printf '%s\n' "${dirs[@]}" | sort -u)

    if [[ "$found" == false ]]; then
        echo -e "${GREEN}✓${NC} No broken links"
    fi
    echo ""
}

# Install tmux plugin manager
install_tmux_plugins() {
    if [[ "$DRY_RUN" == true ]]; then
        return
    fi

    echo "Checking tmux plugins..."

    if [[ -d "$HOME/.config/tmux/plugins/tpm" ]]; then
        echo -e "${GREEN}✓${NC} TPM already installed"
    else
        echo -e "${YELLOW}→${NC} Installing TPM..."
        git clone https://github.com/tmux-plugins/tpm "$HOME/.config/tmux/plugins/tpm"
        echo -e "${GREEN}✓${NC} TPM installed"
    fi

    # Skips plugins that are already installed
    "$HOME/.config/tmux/plugins/tpm/bin/install_plugins" >/dev/null
    echo -e "${GREEN}✓${NC} tmux plugins installed"

    echo ""
}

# Print completion message
print_completion() {
    echo ""

    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${YELLOW}Dry run complete - no changes made${NC}"
        return
    fi

    echo -e "${GREEN}✓${NC} Dotfiles installation complete!"
    echo ""
    local rc_file
    if [[ "$(detect_os)" == "macos" ]]; then
        rc_file="~/.config/zsh/.zshrc"
    else
        rc_file="~/.bashrc"
    fi

    echo "Next steps:"
    local step=0
    echo "  $((++step)). Restart your shell or run: source $rc_file"
    echo "  $((++step)). Install tmux plugins: prefix + I (in tmux)"
    if command -v tailscale >/dev/null 2>&1 && ! tailscale status >/dev/null 2>&1; then
        echo "  $((++step)). Sign into tailnet: sudo tailscale up"
    fi
    if [[ "$(detect_os)" == "macos" ]] && ! command -v ghostty >/dev/null 2>&1; then
        echo "  $((++step)). Set terminal font to 'JetBrainsMono Nerd Font' for icon support"
    fi
    # The ssh alias comes with the Omarchy packages. Herdr cannot add the
    # machine itself, because the alias needs this machine's key on the host.
    if [[ "$(detect_os)" == "omarchy" ]] && command -v herdr >/dev/null 2>&1 \
        && ! herdr machine list 2>/dev/null | grep -qw akira; then
        echo "  $((++step)). Attach herdr to the agent's pod: herdr machine add akira --label akira"
    fi
}

# Parse command line arguments
parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            --verbose|-v)
                VERBOSE=true
                shift
                ;;
            *)
                echo -e "${RED}Unknown option: $1${NC}"
                echo "Usage: $0 [--dry-run] [--verbose|-v]"
                exit 1
                ;;
        esac
    done
}

# Main execution
main() {
    parse_args "$@"

    # Setup Homebrew environment for Linux (must be in main scope)
    local os=$(detect_os)
    if [[ "$os" == "ubuntu" ]] || [[ "$os" == "debian" ]]; then
        if [[ -x "/home/linuxbrew/.linuxbrew/bin/brew" ]]; then
            eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
        fi
    fi

    # Print header
    echo "🌸 Dotfiles Installation"
    [[ "$DRY_RUN" == true ]] && echo -e "${YELLOW}(DRY RUN MODE - no changes will be made)${NC}"
    echo ""

    # Run installation steps
    check_prerequisites
    install_applications
    install_bun
    setup_secret_scan_hooks
    check_all_conflicts
    install_packages
    install_private_dotfiles
    remove_broken_links
    setup_rbw_config
    setup_network_access
    # After the vault login, so the identity can be checked against the vault
    setup_git_config
    setup_ssh_key
    setup_dotfiles_remote
    setup_dark_mode
    setup_default_browser
    setup_drive_link
    install_tmux_plugins
    print_completion
}

main "$@"
