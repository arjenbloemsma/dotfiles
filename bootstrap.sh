#!/usr/bin/env bash

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Configuration
# The clone goes over HTTPS, because a fresh machine has no GitHub key yet.
# install.sh switches origin to SSH once GitHub accepts this machine's key.
DOTFILES_REPO="https://github.com/arjenbloemsma/dotfiles.git"
DOTFILES_DIR="$HOME/dotfiles"

# Host packages for the Linux desktops; names are the same on Fedora and Omarchy
HOST_PACKAGES=(tmux stow syncthing tailscale rbw neovim wireguard-tools)

# Omarchy-only additions; Fedora Atomic ships podman in its base image
OMARCHY_PACKAGES=(podman)

# Brave Origin is the default browser on the Linux desktops. It is free on
# Linux and comes from Brave's own repo on Fedora and from the AUR on Omarchy.
BRAVE_REPO_URL="https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo"
BRAVE_REPO_FILE="/etc/yum.repos.d/brave-browser.repo"
BRAVE_AUR_PACKAGE="brave-origin-bin"

# Omarchy defaults that hosts don't keep
OMARCHY_REMOVE=(docker docker-buildx docker-compose ufw-docker obsidian chromium)

# Omarchy web apps that hosts don't keep
OMARCHY_REMOVE_WEBAPPS=("Discord" "Google Contacts" "Google Maps" "Google Messages" "Google Photos" "HEY" "Basecamp" "WhatsApp" "X")

# detect_os lives in scripts/lib/os.sh. On a first run the repo is not cloned
# yet, so fetch that one file from the same repo the one-liner comes from.
OS_LIB_URL="https://raw.githubusercontent.com/arjenbloemsma/dotfiles/trunk/scripts/lib/os.sh"
if [[ -f "$DOTFILES_DIR/scripts/lib/os.sh" ]]; then
    source "$DOTFILES_DIR/scripts/lib/os.sh"
else
    source <(curl -fsSL "$OS_LIB_URL")
fi

# Install prerequisites based on OS
install_prerequisites() {
    local os=$(detect_os)

    echo "Detected OS: $os"
    echo ""
    echo "Installing prerequisites..."

    case "$os" in
        macos)
            if ! command -v brew >/dev/null 2>&1; then
                echo -e "${YELLOW}→${NC} Installing Homebrew..."
                /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
            fi
            brew install bash git stow
            ;;
        ubuntu|debian)
            # Install build essentials and curl for Homebrew
            sudo apt update
            sudo apt install -y build-essential curl git

            if ! command -v brew >/dev/null 2>&1; then
                echo -e "${YELLOW}→${NC} Installing Homebrew..."
                /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

                # Add Homebrew to PATH (idempotent — only append once)
                if ! grep -q "linuxbrew/.linuxbrew/bin/brew shellenv" "$HOME/.profile" 2>/dev/null; then
                    echo 'eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"' >> "$HOME/.profile"
                fi
                eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
            fi
            brew install stow
            ;;
        fedora)
            # Fedora Atomic: layer host-only packages. Layer the missing ones
            # and exit so the user reboots. Packages the base image already
            # ships are left out, because rpm-ostree refuses to layer those.
            # On the next run all packages pass the check and bootstrap continues.
            local missing=()
            local pkg
            local -a fedora_packages=("${HOST_PACKAGES[@]}" brave-origin)
            for pkg in "${fedora_packages[@]}"; do
                rpm -q "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
            done
            if (( ${#missing[@]} > 0 )); then
                # brave-origin comes from Brave's repo, which has to be in place first
                if [[ ! -f "$BRAVE_REPO_FILE" ]]; then
                    echo -e "${YELLOW}→${NC} Adding the Brave repo..."
                    sudo curl -fsSLo "$BRAVE_REPO_FILE" "$BRAVE_REPO_URL"
                fi
                rpm-ostree install --idempotent "${missing[@]}"
                echo ""
                echo -e "${YELLOW}→${NC} Layered packages installed (missing: ${missing[*]})."
                echo -e "${YELLOW}→${NC} Reboot now (sudo systemctl reboot), then re-run this bootstrap."
                exit 0
            fi
            ;;
        omarchy)
            # --needed skips what Omarchy already ships
            sudo pacman -S --needed --noconfirm "${HOST_PACKAGES[@]}" "${OMARCHY_PACKAGES[@]}"
            # Brave Origin comes from the AUR. Omarchy's installer adds the
            # package and the policy that lets Brave follow the theme.
            if ! pacman -Q "$BRAVE_AUR_PACKAGE" >/dev/null 2>&1; then
                echo -e "${YELLOW}→${NC} Installing Brave Origin through Omarchy..."
                omarchy-install-browser brave-origin
            fi
            ;;
        *)
            echo -e "${RED}✗${NC} Unsupported OS: $os"
            echo "Supported: macOS, Fedora Atomic, Omarchy, Ubuntu"
            exit 1
            ;;
    esac

    echo -e "${GREEN}✓${NC} Prerequisites installed"
    echo ""
}

# Remove the Omarchy defaults listed in OMARCHY_REMOVE. Safe to re-run, so
# it also undoes an Omarchy update that brings one back.
remove_omarchy_defaults() {
    [[ "$(detect_os)" == "omarchy" ]] || return 0

    local installed=()
    local pkg
    for pkg in "${OMARCHY_REMOVE[@]}"; do
        pacman -Q "$pkg" >/dev/null 2>&1 && installed+=("$pkg")
    done

    if (( ${#installed[@]} > 0 )); then
        echo "Removing Omarchy defaults: ${installed[*]}..."
        sudo systemctl disable --now docker.socket docker.service containerd.service 2>/dev/null || true
        # -Rns also takes containerd and runc, which only docker needs
        sudo pacman -Rns --noconfirm "${installed[@]}"
        echo -e "${GREEN}✓${NC} Omarchy defaults removed"
    fi

    sudo rm -rf /etc/docker

    # ufw-docker leaves its DOCKER-USER rules behind in after.rules
    if sudo grep -q '^# BEGIN UFW AND DOCKER' /etc/ufw/after.rules 2>/dev/null; then
        sudo sed -i '/^# BEGIN UFW AND DOCKER/,/^# END UFW AND DOCKER/d' /etc/ufw/after.rules
        sudo ufw reload >/dev/null
        echo -e "${GREEN}✓${NC} ufw-docker rules removed"
    fi

    local app
    for app in "${OMARCHY_REMOVE_WEBAPPS[@]}"; do
        if [[ -f "$HOME/.local/share/applications/$app.desktop" ]]; then
            OMARCHY_REMOVE_NOTIFY=false omarchy-webapp-remove "$app"
            echo -e "${GREEN}✓${NC} $app web app removed"
        fi
    done

    echo ""
}



# Clone or update dotfiles repo
clone_dotfiles() {
    if [[ -d "$DOTFILES_DIR/.git" ]]; then
        echo "Updating dotfiles..."
        cd "$DOTFILES_DIR"
        git pull
        echo -e "${GREEN}✓${NC} Dotfiles updated"
        cd -
    else
        echo "Cloning dotfiles..."
        git clone "$DOTFILES_REPO" "$DOTFILES_DIR"
        echo -e "${GREEN}✓${NC} Dotfiles cloned"
    fi

    echo ""
}

# Apply host-level DNS convention (Linux only)
setup_system_dns() {
    local os
    os=$(detect_os)
    [[ "$os" == "macos" ]] && return 0

    local dns_script="$DOTFILES_DIR/scripts/setup-system-dns.sh"
    if [[ -x "$dns_script" ]]; then
        echo "Applying system-level DNS convention..."
        "$dns_script"
        echo ""
    fi
}

# Give the login greeter the dark wallpaper (Fedora Sway only)
setup_sddm_theme() {
    [[ "$(detect_os)" == "fedora" ]] || return 0
    command -v sway >/dev/null 2>&1 || return 0

    local sddm_script="$DOTFILES_DIR/scripts/setup-sddm-theme.sh"
    if [[ -x "$sddm_script" ]]; then
        echo "Setting the login greeter background..."
        "$sddm_script"
        echo ""
    fi
}

# Run install script
run_install() {
    cd "$DOTFILES_DIR"

    if [[ -x "./install.sh" ]]; then
        echo "Running install.sh..."
        echo ""
        ./install.sh "$@"
    else
        echo -e "${YELLOW}⚠${NC} install.sh not found or not executable"
        echo "Run manually: cd $DOTFILES_DIR && ./install.sh"
    fi
}

# Main
main() {
    # As root, $HOME is /root, so everything would land in root's home
    if [[ $EUID -eq 0 ]]; then
        echo -e "${RED}✗${NC} Run bootstrap without sudo. It asks for your password when it needs it."
        exit 1
    fi

    echo "🚀 Dotfiles Bootstrap"
    echo ""

    remove_omarchy_defaults
    install_prerequisites
    clone_dotfiles
    mkdir -p "$HOME/dev"
    setup_system_dns
    setup_sddm_theme
    run_install "$@"

    echo ""
    echo -e "${GREEN}✓${NC} Bootstrap complete!"
}

main "$@"
