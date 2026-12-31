# puyvim

A Vim-compatible editor for the terminals of Linux, Windows and macOS, written in Object Pascal
([Puy](https://github.com/puy-lang/puy)). It is to feel like Vim without any configuration.

> [!NOTE]
> Work has just begun: the program only knows `--version` and cannot edit yet.

## Development

```
curl -fsSL https://github.com/puy-lang/puy/releases/download/v0.4.0/install.sh | PUY_VERSION=0.4.0 sh
export PATH="$HOME/.puy/bin:$PATH"
puy build && puy test
dist/linux-x64/puyvim --version
```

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
