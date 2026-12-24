# SoundLounge

A pocket music player for Windows and Android, with a click wheel and mixtapes. Audio only, no ads.

- `app/`: the Flutter app
- `docs/`: [product idea](docs/PRODUCT.md), [design](docs/DESIGN.md), [current state](docs/SUMMARY.md)
- `packaging/`: the Windows installer script; finished installers land in `packaging/out/` (not in git)

The original SoundLounge 1.x (Python and React) is in the git history up to commit `3ab709c`.

## Working on it

    cd app
    flutter test
    flutter analyze

How to build each version is in [docs/SUMMARY.md](docs/SUMMARY.md).
