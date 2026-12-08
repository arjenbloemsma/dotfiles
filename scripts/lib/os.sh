# OS detection, sourced by bootstrap.sh, install.sh and scripts/join-notes-mesh.sh.
# Prints macos, the ID from /etc/os-release (fedora, ubuntu, omarchy, ...) or unknown.
# OS_RELEASE_FILE and OMARCHY_DIR only exist so a test can point them at fakes.

detect_os() {
    local release_file="${OS_RELEASE_FILE:-/etc/os-release}"

    if [[ "$OSTYPE" == "darwin"* ]]; then
        echo "macos"
    elif [[ -f "$release_file" ]]; then
        . "$release_file"
        # Omarchy on ARM reports Arch Linux ARM as its ID; its own files tell it apart
        if [[ "${ID,,}" == "archarm" && -d "${OMARCHY_DIR:-/usr/share/omarchy}" ]]; then
            echo "omarchy"
        else
            echo "${ID,,}"
        fi
    else
        echo "unknown"
    fi
}

# Succeeds inside a container (docker or podman).
# CONTAINER_MARKERS only exists so a test can point it at fakes.
in_container() {
    local marker
    for marker in ${CONTAINER_MARKERS:-/.dockerenv /run/.containerenv}; do
        [[ -f "$marker" ]] && return 0
    done
    return 1
}
