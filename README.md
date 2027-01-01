# puyvim

A Vim-compatible editor for the terminals of Linux, Windows and macOS, written in Object Pascal
([Puy](https://github.com/puy-lang/puy)). It feels like Vim with its `defaults.vim`, and needs no configuration. Highlighting for 21
languages, a list of the buffers and a history of the yanks are built in.

**[Try it in your browser](https://tokibito.github.io/puyvim/)**, also on a phone. The files there are only in the page.

> [!NOTE]
> This is the first version. It has no folds, diff view, quickfix, tags or spell checking, and does not run Vim script.
> [LATER.md](docs/LATER.md) (in Japanese) has what is to come.

## Installation

On Linux and macOS (x86_64 or arm64), this puts `puyvim` and its short name `pim` in `~/.local/bin`:

```
curl -fsSL https://raw.githubusercontent.com/tokibito/puyvim/main/install.sh | sh
```

On Windows (x64 or Arm64), in PowerShell, they go to `%USERPROFILE%\.local\bin`:

```
irm https://raw.githubusercontent.com/tokibito/puyvim/main/install.ps1 | iex
```

- [install.sh](install.sh) and [install.ps1](install.ps1) check the hash of the download. When the folder is not in `PATH`, they ask
  whether to add it, on Linux and macOS in the profile of your shell, such as `~/.bashrc` or `~/.zshrc`. Run them again to update.
- When there is another program named `pim`, they leave it alone and tell you. `puyvim` does the same.
- `PUYVIM_VERSION` (such as `0.1.0`) and `PUYVIM_INSTALL_DIR` choose another version or folder:
  `curl ... | PUYVIM_VERSION=0.1.0 sh`.
- For scripts and CI, `PUYVIM_SILENT=1` asks nothing, shows only errors, and adds the folder to `PATH`. With `PUYVIM_ADD_TO_PATH=0` it
  leaves `PATH` alone.
- Earlier versions of the script for Windows used `%LOCALAPPDATA%\Programs\puyvim`. If you have that folder, delete it after the update, as
  the old program in it may run instead of the new one.

## Usage

```
puyvim [OPTION...] [FILE...]
puyvim +120 FILE              # start at line 120; +/PATTERN at the first match, +COMMAND runs an Ex command
puyvim -O FILE FILE           # side by side; -o one above the other, -p in tab pages
puyvim -R FILE                # read-only
git log | puyvim -            # the text from the standard input
puyvim --clean                # without settings and without a yank history
```

Keys and Ex commands are those of Vim. What works is listed in [REQUIREMENTS.md](docs/REQUIREMENTS.md), and what differs on purpose in
[VIM_DIFFERENCES.md](docs/VIM_DIFFERENCES.md) (both in Japanese).

- **Buffer list:** `F4` opens and closes it. `j` and `k` or a number choose, `Enter` switches, `s` splits, `d` deletes, `w` wipes out
  (`!d` and `!w` also with unsaved changes), and `l` shows the deleted ones.
- **Yank history:** right after `p` or `P`, `Ctrl-P` puts an older text in its place, and `Ctrl-N` a newer one. `:yankhistory` lists the
  texts to choose from, and `:yankhistory clear` deletes them. The texts are in a file that only you can read; `enabled = false` in
  `[yank_history]` turns it off.
- **Files:** the encoding (UTF-8, UTF-16, CP932, EUC-JP, Latin-1), the byte order mark, the line endings and a missing line end at the
  end are kept. `:e ++enc=cp932` reads the file again in another encoding.
- **After a crash**, puyvim offers to recover the text when you open the file again.
- **Clipboard:** `"+` and `"*` need `wl-copy`, `xclip` or `xsel` on Linux. Without them they are common registers.
  With `clipboard = "unnamedplus"` in `[editor]`, or `:set clipboard=unnamedplus`, `y`, `d`, `c`, `x` and `p` use it without `"+`.

## Settings

The settings are in `~/.config/puyvim/config.toml`, on Windows in `%APPDATA%\puyvim\config.toml`; `--config FILE` takes another one. What
you do not write keeps its standard value. Mistakes are shown with their line, and only the item in question is passed over.

```toml
[editor]
tab_width = 2
indent_width = 2
expand_tab = true

[display]
colorscheme = "auto"          # puyvim-dark or puyvim-light, after the background of the terminal
line_numbers = true
cursor_line = true
ambiguous_width = "double"    # has to be as in the terminal

[file]
detect_encodings = ["utf-8", "euc-jp", "cp932"]

[input]
mouse = true                  # off by default, so that the terminal can select text

[filetype.python]
indent_width = 4

[filetype.pascal]
extensions = ["pp"]           # more of them

[buffer_list]
key = ";;"

[yank_history]
max_entries = 100

[keymap.normal]               # also visual, operator, insert and command
"<Tab>" = ":tabnext<CR>"
"mm" = ":!make<CR>"
```

| Section | Items (each is the option of Vim with the similar name) |
| --- | --- |
| `editor` | `tab_width`, `indent_width`, `soft_tab_width`, `expand_tab`, `auto_indent`, `smart_indent`, `backspace`, `text_width`, `shift_round`, `smart_tab`, `join_spaces`, `start_of_line`, `tilde_operator`, `number_formats`, `format_options`, `which_wrap`, `match_pairs`, `history`, `confirm`, `clipboard` |
| `display` | `syntax`, `colorscheme`, `background`, `cursor_line`, `ambiguous_width`, `line_numbers`, `relative_line_numbers`, `number_width`, `wrap`, `show_invisibles`, `scroll_margin`, `side_scroll_margin`, `side_scroll`, `ruler`, `show_command`, `show_mode`, `status_line`, `tab_line`, `command_height`, `max_syntax_column`, `report`, `split_below`, `split_right` |
| `search` | `ignore_case`, `smart_case`, `incremental`, `highlight`, `wrap`, `replace_all` |
| `file` | `encoding`, `detect_encodings`, `line_endings`, `backup`, `persistent_undo`, `swap`, `swap_dir`, `auto_reload`, `hidden` |
| `input` | `mouse`, `key_timeout` |
| `shell` | `command` |

`:set` takes the names of Vim and changes an option until you leave. Your own languages go to the folder `syntax` and your own color
schemes to `colors`, both next to `config.toml`; see [how languages](packages/core/resources/syntax/README.md) and
[colors](packages/core/resources/colors) are written.

Swap files, cursor positions and the yank history are in `~/.local/state/puyvim`, on Windows in `%LOCALAPPDATA%\puyvim`.

## Development

```
curl -fsSL https://github.com/puy-lang/puy/releases/download/v0.4.0/install.sh | PUY_VERSION=0.4.0 sh
export PATH="$HOME/.puy/bin:$PATH"
puy build && puy test
python3 tests/terminal.py            # the built program in a real terminal; on Windows it needs `pip install pywinpty`
tests/install.sh                     # install.sh, with a made-up release
powershell -File tests/install.ps1   # the same for install.ps1, on Windows
packages/web/build.sh                # the page for the browser, in dist/site; serve it with `python3 -m http.server -d dist/site`
node tests/web.cjs                   # the page in Chromium; needs `npm install --no-save playwright`
```

- Each pull request is tested on Linux (x86_64 and arm64), Windows and macOS by `.github/workflows/test.yml`, unless it changes only
  documents. There, the behavior is also compared with the real Vim of Ubuntu 26.04.
- When a release is published on GitHub, `.github/workflows/release.yml` runs the tests and attaches the archives and `SHA256SUMS`. The
  installers fail until that is done.
- `.github/workflows/pages.yml` puts the page for the browser on GitHub Pages after each change on `main`. In the settings of the
  repository, *Pages > Build and deployment > Source* has to be *GitHub Actions*.

[CLAUDE.md](CLAUDE.md) describes the packages and the rules. The other documents are in Japanese:

| Document | Contents |
| --- | --- |
| [REQUIREMENTS.md](docs/REQUIREMENTS.md) | What to build, and in which order |
| [VIM_DIFFERENCES.md](docs/VIM_DIFFERENCES.md) | Where puyvim differs from Vim on purpose |
| [DECISIONS.md](docs/reports/DECISIONS.md) | Decisions and their reasons |
| [FRICTION.md](docs/reports/FRICTION.md) | Bugs, gaps and rough edges of Puy, with code to reproduce them |
| [LATER.md](docs/LATER.md) | What has been put off |

## License

[MIT](LICENSE)
