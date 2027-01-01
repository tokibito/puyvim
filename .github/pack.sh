#!/usr/bin/env bash
# Builds what a release has, in dist/release. install.sh and install.ps1 rely on the names
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf dist/release
mkdir -p dist/release
for target in linux-x64 linux-arm64 macos-x64 macos-arm64 windows-x64 windows-arm64; do
  name=puyvim-$target
  folder=dist/release/$name
  mkdir "$folder"
  # Not with --compress: unpacking at each start takes longer than an editor may
  puy build --target "$target" puyvim
  cp README.md LICENSE "$folder/"
  puy licenses --with-text --include-toolchain --target "$target" > "$folder/LICENSES.txt"
  case $target in
    windows-*)
      cp "dist/$target/puyvim.exe" "$folder/"
      (cd dist/release && zip -qr "$name.zip" "$name")
      ;;
    *)
      cp "dist/$target/puyvim" "$folder/"
      # COPYFILE_DISABLE keeps the tar of macOS from adding files of its own
      COPYFILE_DISABLE=1 tar -czf "$folder.tar.gz" -C dist/release "$name"
      ;;
  esac
  rm -r "$folder"
done
cd dist/release
if command -v sha256sum >/dev/null; then sha256sum puyvim-*; else shasum -a 256 puyvim-*; fi > SHA256SUMS
cat SHA256SUMS
