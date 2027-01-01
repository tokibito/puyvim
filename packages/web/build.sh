#!/usr/bin/env bash
# Builds the page with puyvim in it, in dist/site. Needs only to be served: python3 -m http.server -d dist/site
set -euo pipefail
cd "$(dirname "$0")/../.."
site=dist/site
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# fetch <package of npm> <file name> <version> <SHA-256>
fetch() {
  curl -fsSL --retry 3 -o "$work/$2.tgz" "https://registry.npmjs.org/$1/-/$2-$3.tgz"
  actual=$(python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$work/$2.tgz")
  if [ "$actual" != "$4" ]; then
    echo "build.sh: $1 $3 has another hash: $actual" >&2
    exit 1
  fi
  mkdir "$work/$2"
  tar -xzf "$work/$2.tgz" -C "$work/$2" --strip-components 1
}
fetch @xterm/xterm xterm 6.0.0 908e66e04af6c8dc6b00dd3b54de088e2e81e5ed866284fd6c2fb3c2d1c7a3f6
fetch @xterm/addon-fit addon-fit 0.11.0 26003b4517a132b64e4ff228fd88a5fda3fff5e606c76093f6dcff772e9ecec0

rm -rf "$site"
mkdir -p "$site"
# Compressed by itself, as not every server does it
puy build --target web --compress -o "$work/program" puyvim-web
cp "$work"/program/{puy.js,puy-stub.wasm,puyvim-web.wasm,puyvim-web.puyc} "$site/"
cp packages/web/site/* "$site/"
cp "$work/xterm/lib/xterm.mjs" "$work/xterm/css/xterm.css" "$work/addon-fit/lib/addon-fit.mjs" "$site/"
{
  echo "puyvim"
  echo
  cat LICENSE
  echo
  puy licenses --with-text --include-toolchain --target web
  for name in xterm addon-fit; do
    echo
    echo "@xterm/$name"
    echo
    cat "$work/$name/LICENSE"
  done
} > "$site/LICENSES.txt"
du -sh "$site"
