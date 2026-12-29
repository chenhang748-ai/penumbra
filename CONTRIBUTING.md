# Contributing

Bug reports, device test results and pull requests are all welcome.

## Report a bug or test result

Use the [issue forms](https://github.com/TararaDotJoshua/penumbra/issues/new/choose).
Include:

- your device model and exact iOS build, such as `iPhone17,3` and `24A446`
- the Penumbra version
- the newest log, plus the panic log if the device restarted

Remove anything private from logs before you post them.

If the problem also happens in
[Cyanide-terminus](https://github.com/kolbicz/Cyanide-terminus) or
[Terminus](https://github.com/Revealer-team/Terminus), please report it there
too, because Penumbra takes its fixes from those projects.

## Send a pull request

1. Create a branch from `main`.
2. Keep each pull request to one change.
3. Run `./scripts/run-tests.sh` and `./build.sh`.
4. Say which device and iOS build you tested on, or that you didn't test on a
   device.

Penumbra's own interface is in `Cyanide/Penumbra/`. Keep changes to the other
upstream folders small so new upstream versions stay easy to merge. If you
change a file in `Cyanide/terminus/`, also update
`Cyanide/terminus/PROVENANCE.txt`.

If you port someone else's work, credit them and check that its license is
compatible.

## Release notes

Draft notes for an unreleased version go in `RELEASE_NOTES_<version>.md` at the
repository root, where `scripts/release.sh` reads them. After the release, move
the file to `docs/releases/`.

## License

By contributing, you agree that your work is licensed under AGPL-3.0, or
GPL-3.0 for the parts derived from Terminus.
