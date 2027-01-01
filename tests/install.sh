#!/usr/bin/env bash
# Tests install.sh with a made-up release on disk. Needs neither the network nor a build
set -euo pipefail
cd "$(dirname "$0")/.."
script=$PWD/install.sh

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export PUYVIM_RELEASES_URL="file://$work/releases"
export PUYVIM_INSTALL_DIR="$work/my bin"
unset PUYVIM_VERSION PUYVIM_SILENT ZDOTDIR XDG_CONFIG_HOME
export PUYVIM_ADD_TO_PATH=0
export HOME="$work/home" SHELL=/bin/zsh GITHUB_PATH="$work/github-path"
mkdir "$HOME"
bin=$PUYVIM_INSTALL_DIR

fail() {
  echo "FAILED: $1" >&2
  cat "$work/log" >&2
  exit 1
}

sums() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# release <folder> <version>
release() {
  local out="$work/releases/$1" target
  mkdir -p "$out"
  for target in linux-x64 linux-arm64 macos-x64 macos-arm64; do
    mkdir -p "$work/puyvim-$target"
    printf '#!/bin/sh\necho "%s %s"\n' "$target" "$2" > "$work/puyvim-$target/puyvim"
    tar -czf "$out/puyvim-$target.tar.gz" -C "$work" "puyvim-$target"
  done
  (cd "$out" && sums puyvim-* > SHA256SUMS)
}

# A uname for other computers. Its sysctl keeps a real Mac from being recognized
mkdir "$work/fake"
# shellcheck disable=SC2016  # the variables are for the made-up program
printf '#!/bin/sh\nif [ "$1" = -s ]; then echo "$FAKE_OS"; else echo "$FAKE_ARCH"; fi\n' > "$work/fake/uname"
printf '#!/bin/sh\necho 0\n' > "$work/fake/sysctl"
chmod +x "$work/fake/uname" "$work/fake/sysctl"
computer() { FAKE_OS=$1 FAKE_ARCH=$2 PATH="$work/fake:$PATH" install; }

# Through a pipe, as users run it
install() { sh < "$script" > "$work/log" 2>&1; }
installed() { [ "$("$bin/puyvim")" = "$1" ]; }

release latest/download 2.0.0
release download/v1.0.0 1.0.0

PUYVIM_VERSION=1.0.0 computer Linux x86_64 || fail 'install a version'
installed 'linux-x64 1.0.0' || fail 'the version asked for is installed'
[ "$("$bin/pim")" = 'linux-x64 1.0.0' ] || fail 'pim is the same program'
[ -L "$bin/pim" ] || fail 'pim is a link'
grep -qF "export PATH=\"$bin:\$PATH\"" "$work/log" || fail 'show how to change PATH'
PATH="$bin:$PATH" computer Linux x86_64 || fail 'update to the latest'
installed 'linux-x64 2.0.0' || fail 'the latest version is installed'
[ "$("$bin/pim")" = 'linux-x64 2.0.0' ] || fail 'pim follows the update'
if grep -q 'not in PATH\|another' "$work/log"; then fail 'say nothing of PATH and pim when they are right'; fi
for computer in 'Linux aarch64 linux-arm64' 'Darwin x86_64 macos-x64' 'Darwin arm64 macos-arm64'; do
  read -r os arch target <<< "$computer"
  computer "$os" "$arch" || fail "install for $target"
  installed "$target 2.0.0" || fail "the program for $target is installed"
done
PUYVIM_SILENT=1 PATH="$bin:$PATH" computer Darwin arm64 || fail 'install silently'
[ ! -s "$work/log" ] || fail 'print nothing when silent'

# Another pim, in the same folder
rm "$bin/pim"
echo other > "$bin/pim"
computer Linux x86_64 || fail 'install beside another pim'
[ "$(cat "$bin/pim")" = other ] || fail 'leave another pim alone'
grep -q 'another one' "$work/log" || fail 'say that there is another pim'
rm "$bin/pim"
# And one elsewhere in PATH
mkdir "$work/elsewhere"
printf '#!/bin/sh\n' > "$work/elsewhere/pim"
chmod +x "$work/elsewhere/pim"
PATH="$work/elsewhere:$PATH" computer Linux x86_64 || fail 'install with another pim in PATH'
[ ! -e "$bin/pim" ] || fail 'do not hide another pim'
grep -q "elsewhere/pim" "$work/log" || fail 'say where the other pim is'

(unset PUYVIM_INSTALL_DIR && computer Linux x86_64) || fail 'install without any setting'
[ -x "$HOME/.local/bin/puyvim" ] || fail 'it is in ~/.local/bin'

if computer Linux riscv64; then fail 'refuse another processor'; fi
if computer FreeBSD x86_64; then fail 'refuse another system'; fi
if PUYVIM_INSTALL_DIR=/dev/null/puyvim computer Linux x86_64; then fail 'refuse a folder it cannot write to'; fi

release latest/download 3.0.0
for archive in "$work"/releases/latest/download/*.tar.gz; do echo broken >> "$archive"; done
if computer Linux x86_64; then fail 'refuse a wrong hash'; fi
grep -q 'nothing was installed' "$work/log" || fail 'say that the hash is wrong'
if PUYVIM_VERSION=9.9.9 computer Linux x86_64; then fail 'refuse a version that does not exist'; fi
installed 'linux-x64 2.0.0' || fail 'keep the old version after a failure'

# From here on, PATH in the profile
unset PUYVIM_VERSION
release latest/download 2.0.0
rc="$HOME/.zshrc"
line="export PATH=\"$PUYVIM_INSTALL_DIR:\$PATH\""
unset PUYVIM_ADD_TO_PATH
CI=true install || fail 'do not wait for an answer in CI'
[ ! -e "$rc" ] || fail 'leave the profile alone in CI'

PUYVIM_SILENT=1 PUYVIM_ADD_TO_PATH=0 install || fail 'install silently without PATH'
[ ! -e "$rc" ] || fail 'leave the profile alone when told to'
printf 'made up' > "$rc"
PUYVIM_SILENT=1 install || fail 'install silently'
[ ! -s "$work/log" ] || fail 'print nothing when silent'
[ "$(head -n 1 "$rc")" = 'made up' ] || fail 'keep the profile as it is'
[ "$(cat "$GITHUB_PATH")" = "$PUYVIM_INSTALL_DIR" ] || fail 'add the folder for the next steps'
PUYVIM_SILENT=1 install || fail 'install silently again'
[ "$(grep -cxF "$line" "$rc")" = 1 ] || fail 'add the folder only once'

# answer <text>: runs the installer in a terminal of its own, and types the text and Enter
answer() {
  env -u CI python3 - "$1" > "$work/log" 2>&1 <<'PYTHON'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp('sh', ['sh', '-c', 'cat install.sh | sh'])
output, asked = b'', False
while True:
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    output += data
    if not asked and b'[Y/n]' in output:
        asked = True
        os.write(fd, sys.argv[1].encode() + b'\n')
print(output.decode())
sys.exit(0 if asked and os.waitpid(pid, 0)[1] == 0 else 1)
PYTHON
}
rm "$rc"
answer n || fail 'ask, and take no for an answer'
[ ! -e "$rc" ] || fail 'leave the profile alone after no'
answer '' || fail 'ask, and take Enter for yes'
grep -qxF "$line" "$rc" || fail 'add the folder after yes'

# Each shell finds the program with what is written for it, whatever is in the name of the folder
export PUYVIM_INSTALL_DIR="$work/it's \$HOME \"\`x\\y"
for shell in bash zsh fish dash; do
  command -v "$shell" > /dev/null || continue
  rm -rf "$HOME"
  mkdir "$HOME"
  SHELL="/bin/$shell" PUYVIM_SILENT=1 install || fail "install for $shell"
  file=$(find "$HOME" -type f)
  # shellcheck disable=SC2016  # $1 is for the shell under test
  if [ "$shell" = fish ]; then
    found=$(fish --no-config -c 'source $argv[1]; puyvim' "$file")
  else
    found=$("$shell" -c '. "$1"; puyvim' "$shell" "$file")
  fi
  [[ $found == *' 2.0.0' ]] || fail "$shell finds the program through $file"
done

echo 'install.sh: all passed'
