# CLAUDE.md

puyvim is a Vim-compatible editor for the terminals of Linux, Windows and macOS, written in Object Pascal (Puy). The core knows
nothing of terminals, because a GUI version is to use it later. `docs/REQUIREMENTS.md` says what to build and in which order.

## Commands

Puy is fixed at 0.4.0 in `puy.toml` (see the README for installing it).

```
puy fmt                       # format; `puy fmt --check` only checks
puy build                     # dist/linux-x64/puyvim; --target windows-x64, macos-arm64 and others work on Linux, too
puy test                      # the tests of all packages
(cd packages/core && puy test)   # of one package; `puy test packages/core` does not find the units in tests/
puy test --filter Buffer_test # whose names contain the text
python3 tests/terminal.py     # the built program in a real terminal; run `puy build` before
tests/install.sh              # install.sh, with a made-up release; tests/install.ps1 is the same for Windows
packages/web/build.sh         # the page for the browser, in dist/site
node tests/web.cjs            # that page in Chromium; build it before
.github/pack.sh               # the archives of a release, in dist/release
puy doc Puy.Console           # the declarations of a unit of the standard library
puy help diff                 # what differs from Delphi
```

## Layout

A workspace of five packages. The name of a package gives the prefix of its units: `@puyvim/core` has `Puyvim.Core.*` in
`packages/core/src/Puyvim/Core/`. The tests are in `tests/` under the same path, named `*_test.pas`.

| Package | Contents | May use |
| --- | --- | --- |
| `packages/core` | The shared parts, in the folders below | nothing |
| `packages/host` | The OS: files, clipboard, external commands, time. Implements interfaces that `core` declares | `core` |
| `packages/tui` | The program `puyvim`: drawing on the terminal, reading keys, the command line | `core`, `host` |
| `packages/web` | The page for the browser: the same drawing and keys in xterm.js, with files in memory. `site/` is the page itself | `core`, `tui` |
| `packages/compat` | Only tests: the same keys go to `core` and to the real Vim, and the results are compared | `core` |

The folders of `packages/core/src/Puyvim/Core/`:

- `Chars`: encodings, width of characters
- `Text`: buffers, undo, marks, registers
- `Regex`: the patterns of Vim, search, replacement
- `Syntax`: finding the language, highlighting
- `Config`: TOML, key mappings, color schemes
- `Engine`: modes, keys, Ex commands
- `Screen`: windows, tab pages, the lines to show
- `Tools`: buffer list, yank history

`packages/core/resources/` is for the data files: `syntax/` for languages, `colors/` for color schemes.

## Rules

- `core` has no escape sequences, pixels or calls to the OS. It reaches the OS only through interfaces that can be replaced, and
  has to run without a screen.
- Input reaches `core` as a key, text, paste, resize or mouse event. The screen model gives characters with roles (keyword,
  selection); `tui` chooses the colors.
- `Chars`, `Text`, `Regex`, `Syntax` and `Config` do not use `Engine`, `Screen` or `Tools`.
- What Vim 9.1 does with its `defaults.vim` is right. Try it in the real Vim instead of relying on memory. A difference that is
  intended goes into `docs/VIM_DIFFERENCES.md` with its reason; any other is a bug.
- Never look at or copy the source code of Vim or the files it comes with (`syntax/`, `indent/` and so on). Use only its behavior
  and its documentation.
- The reference is Vim 9.1.2141 of Ubuntu 26.04. Another version is good for a quick look, not for the final comparison.
- When Puy lacks something, do not cut the requirement. Record it in `docs/reports/FRICTION.md`.
- Never lose the text of the user: a save that fails leaves the old file as it was.
- Comments give only reasons that the code does not show.

## Documents

- The README, this file, code comments and messages of the program are in English. The documents in `docs/` and the descriptions of
  pull requests are in Japanese.
- Update the README when behavior changes.
- Read `docs/reports/DECISIONS.md` before changing how something works. Add new decisions at the end with the next number (`D-nn`).
- Record problems of Puy in `docs/reports/FRICTION.md` (`F-nn`) with code to reproduce them.
- `docs/LATER.md` has what has been put off.
