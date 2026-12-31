#!/bin/sh
# Installs puyvim, and its short name `pim`, from the releases on GitHub, on Linux and macOS (x86_64 and arm64):
#
#     curl -fsSL https://raw.githubusercontent.com/tokibito/puyvim/main/install.sh | sh
#
# Environment variables, which belong before `sh`, as in `curl ... | PUYVIM_VERSION=0.1.0 sh`:
#   PUYVIM_VERSION       the version to install, such as `0.1.0`; the latest by default
#   PUYVIM_INSTALL_DIR   where to put the program; `~/.local/bin` by default
#   PUYVIM_SILENT        `1` shows only errors
#   PUYVIM_RELEASES_URL  where to download from instead of GitHub, for tests
#
# Run it again to update. It changes no settings, and leaves another program named `pim` alone.

set -eu

say() {
    [ "${PUYVIM_SILENT:-}" = 1 ] || printf 'puyvim-install: %s\n' "$1"
}

fail() {
    printf 'puyvim-install: error: %s\n' "$1" >&2
    exit 1
}

detect_target() {
    os=$(uname -s)
    arch=$(uname -m)
    # A shell under Rosetta reports x86_64 on Apple Silicon
    if [ "$os" = Darwin ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then
        arch=arm64
    fi
    case "$os" in
        Linux) system=linux ;;
        Darwin) system=macos ;;
        *) fail "this script does not support $os; on Windows, use install.ps1" ;;
    esac
    case "$arch" in
        x86_64 | amd64) echo "$system-x64" ;;
        aarch64 | arm64) echo "$system-arm64" ;;
        *) fail "there is no release for $arch" ;;
    esac
}

fetch() {
    curl -fsSL --retry 3 -o "$2" "$1" || fail "cannot download $1"
}

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1"
    else
        shasum -a 256 "$1"
    fi | cut -d ' ' -f 1
}

# Whether $1 is the link that this script makes
is_ours() {
    [ -L "$1" ] && [ "$(readlink "$1")" = puyvim ]
}

link_pim() {
    if is_ours "$bin/pim"; then
        return
    fi
    if [ -e "$bin/pim" ] || [ -L "$bin/pim" ]; then
        other=$bin/pim
    else
        other=$(command -v pim 2>/dev/null || true)
        # That of an earlier installation in another folder does not count
        if [ -n "$other" ] && is_ours "$other"; then
            other=
        fi
    fi
    if [ -n "$other" ]; then
        say "did not make the short name pim, because there is another one: $other. Use puyvim"
        return
    fi
    ln -s puyvim "$bin/pim" || fail "cannot make $bin/pim"
    say "made its short name $bin/pim"
}

# In a function, so that a download of this script that is cut off runs nothing
main() {
    target=$(detect_target)
    command -v curl >/dev/null 2>&1 || fail "curl is needed; install it and try again"
    url=${PUYVIM_RELEASES_URL:-https://github.com/tokibito/puyvim/releases}
    if [ -n "${PUYVIM_VERSION:-}" ]; then
        url=$url/download/v${PUYVIM_VERSION#v}
    else
        url=$url/latest/download
    fi
    bin=${PUYVIM_INSTALL_DIR:-${HOME:?}/.local/bin}
    name=puyvim-$target
    archive=$name.tar.gz

    # Before the download
    { mkdir -p "$bin" && [ -w "$bin" ]; } 2>/dev/null ||
        fail "cannot write to $bin; set PUYVIM_INSTALL_DIR to another folder"
    bin=$(cd "$bin" && pwd)

    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    trap 'exit 1' INT TERM

    say "downloading $url/$archive"
    fetch "$url/SHA256SUMS" "$tmp/SHA256SUMS"
    fetch "$url/$archive" "$tmp/$archive"
    want=$(awk -v name="$archive" '$2 == name { print $1 }' "$tmp/SHA256SUMS")
    [ -n "$want" ] || fail "SHA256SUMS of the release does not list $archive"
    got=$(sha256 "$tmp/$archive")
    [ "$got" = "$want" ] || fail "the SHA-256 of $archive is '$got' instead of '$want'; nothing was installed, try again"
    tar -xzf "$tmp/$archive" -C "$tmp" || fail "cannot unpack $archive"

    # A running program cannot be overwritten, but it can be replaced
    cp "$tmp/$name/puyvim" "$bin/.puyvim.new" || fail "cannot write to $bin"
    chmod 755 "$bin/.puyvim.new"
    mv -f "$bin/.puyvim.new" "$bin/puyvim" || fail "cannot write to $bin"
    version=$("$bin/puyvim" --version 2>/dev/null) ||
        fail "installed $bin/puyvim, but it does not run on this computer"
    say "installed $version at $bin/puyvim"
    link_pim
    case ":$PATH:" in
        *":$bin:"*) ;;
        *) say "$bin is not in PATH" ;;
    esac
}

main
