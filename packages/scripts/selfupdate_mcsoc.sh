#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                    Update MCSOC itself
#
#   Usage: selfupdate_mcsoc.sh [--check] [-y]
#
#   Source: the latest release of https://github.com/kokoroq/mcsoc
#     asset names : mcsoc_X.Y.Z-N_all.deb / mcsoc-X.Y.Z-N.noarch.rpm
#     checksum    : the asset digest of the GitHub API, or a SHA256SUMS asset
#   The source is deliberately NOT configurable (the settings are
#   group-writable and the package is installed as root).
########################################################################

# shellcheck source=../lib/mcsoc_common.sh
source /opt/mcsoc/lib/mcsoc_common.sh
mc_init

# The whole program is inside main: this file is replaced while it runs
main () {
    local repo="kokoroq/mcsoc" check=0 yes=0 arg
    for arg in "$@"; do
        case "$arg" in
            --check)  check=1 ;;
            -y|--yes) yes=1 ;;
            *)        die "Usage: mcsoc self-update [--check] [-y]" ;;
        esac
    done

    WORK=$(mktemp -d /var/tmp/mcsoc_selfupdate.XXXXXX) || die "Cannot create a temporary directory"
    trap 'rm -rf "$WORK"' EXIT

    fetch "https://api.github.com/repos/$repo/releases/latest" "$WORK/release.json" \
        || die "Cannot get the release information from GitHub (network, or API rate limit: try later)"

    local tag latest current
    tag=$(jq -r '.tag_name // empty' "$WORK/release.json") || die "Invalid answer from GitHub"
    [[ "$tag" =~ ^v?([0-9]+\.[0-9]+\.[0-9]+)$ ]] || die "Unexpected release tag: '$tag'"
    latest="${BASH_REMATCH[1]}"
    current=$(mc_version); current="${current%%-*}"
    [[ "$current" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Unknown installed version: '$current'"

    echo "Installed: $current    Latest release: $latest"
    if [ "$(printf '%s\n%s\n' "$current" "$latest" | sort -V | tail -n 1)" = "$current" ]; then
        echo "MCSOC is up to date."
        return 0
    fi
    if [ "$check" -eq 1 ]; then
        echo "A new version is available. Install it with:  sudo mcsoc self-update"
        return 0
    fi
    [ "$(id -u)" -eq 0 ] || die "Installing a package needs root:  sudo mcsoc self-update"

    local kind pattern v="${latest//./\\.}"
    if [ "$(dpkg-query -W -f='${db:Status-Status}' mcsoc 2>/dev/null)" = "installed" ]; then
        kind=deb; pattern="^mcsoc_${v}-[0-9]+_all\\.deb$"
    elif rpm -q mcsoc >/dev/null 2>&1; then
        kind=rpm; pattern="^mcsoc-${v}-[0-9]+(\\.el[0-9]+)?\\.noarch\\.rpm$"
    else
        die "MCSOC was not installed from a package: update it by hand"
    fi

    local name url digest
    IFS=$'\t' read -r name url digest < <(jq -r --arg re "$pattern" \
        '[.assets[] | select(.name | test($re))][0] // empty | [.name, .browser_download_url, (.digest // "-")] | @tsv' \
        "$WORK/release.json")
    [ -n "$name" ] || die "Release $tag has no $kind package"
    check_url "$url"
    echo "Download: $name"
    fetch "$url" "$WORK/$name" || die "Download failed"

    local expected=""
    if [[ "$digest" =~ ^sha256:([0-9a-f]{64})$ ]]; then
        expected="${BASH_REMATCH[1]}"
    else
        url=$(jq -r '[.assets[] | select(.name == "SHA256SUMS")][0].browser_download_url // empty' "$WORK/release.json")
        if [ -n "$url" ]; then
            check_url "$url"
            fetch "$url" "$WORK/SHA256SUMS" || die "Download failed (SHA256SUMS)"
            expected=$(awk -v n="$name" '$2 == n || $2 == "*" n { print $1; exit }' "$WORK/SHA256SUMS")
        fi
    fi
    [ -n "$expected" ] || die "No checksum is published for $name. Not installed."
    [ "$(sha256sum "$WORK/$name" | awk '{print $1}')" = "$expected" ] || die "Checksum mismatch: $name. Not installed."
    echo "Checksum OK"

    local meta
    if [ "$kind" = deb ]; then meta="$(dpkg-deb -f "$WORK/$name" Package) $(dpkg-deb -f "$WORK/$name" Version)"
    else meta=$(rpm -qp --queryformat '%{NAME} %{VERSION}-%{RELEASE}' "$WORK/$name" 2>/dev/null); fi
    [[ "$meta" = "mcsoc $latest-"* ]] || die "The package content does not match the release ($meta)"

    if [ "$yes" -eq 0 ]; then
        local ans
        read -rp "Install MCSOC $latest now? [y/n] > " ans
        [[ $ans = [yY]* ]] || { echo "Aborted"; return 0; }
    fi
    chmod 755 "$WORK"; chmod 644 "$WORK/$name"     # apt reads the file as user _apt
    mc_log INFO "self-update: $current -> $latest ($name)"
    if [ "$kind" = deb ]; then
        # keep the edited settings files
        apt-get install -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$WORK/$name" \
            || die "Installation failed (try 'sudo apt-get update' and run it again)"
    else
        dnf install -y "$WORK/$name" || die "Installation failed"
    fi
    mc_log INFO "self-update: finished ($latest)"
    echo "MCSOC has been updated to $latest. Containers and data were not touched."
}

fetch () { # URL FILE
    wget -q --timeout=30 --tries=2 -O "$2" -- "$1"
}
check_url () {
    [[ "$1" = "https://github.com/kokoroq/mcsoc/releases/download/"* && "$1" != *..* ]] \
        || die "Unexpected download URL: $1"
}

main "$@"; exit
