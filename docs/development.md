# Contributing to blood-subsonic

## Development workflow

With Python 3 and [just](https://just.systems) installed, use `just setup`,
`just check`, `just test`, `just build` and `just ci`. Narrow tests with
`just test -k TEXT` or `just test --failed`. Run `just bench` for measurements.
From a sibling still-blood checkout, run `just local test subsonic` to test saved edits.

`just upgrade-blood X.Y.Z` installs that toolchain, updates dependencies and
previews the bundled rewrites in a temporary copy. Review the diff before applying changes. Update workspace.blood,
the CI setup action and README together, then run `blood pkg update` and `just ci`.

## Release

Ordinary main pushes run Linux checks. Pull requests, manual runs and version
tags also run on macOS. When main and a version tag arrive together, a short
Linux job skips the branch build and leaves verification to the tag workflow.

1. Run `just bump X.Y.Z`. Review the manifest and installation example, then commit.
2. On clean main, run `just release`. It checks the version, runs local checks
   and tests, rejects an existing tag, then pushes main and the tag together.
   For a full local rehearsal use `just release-check`.
3. GitHub Actions verifies the tag on Linux and macOS. Only a successful
   matrix creates a GitHub draft with generated notes. Review it and select
   **Publish release**. The Git tag itself is visible immediately after the push.

## Test coverage

```sh
blood check
blood lint
blood test
python3 tests/readme.py
blood bench --samples 9 --warmup-ms 200 --min-ms 200
```

The default tests use HTTP stubs and a loopback server. The README check compiles the examples without connecting to a music server. The benchmarks decode synthetic responses with 100, 1,000, 10,000 and 100,000 songs, excluding HTTP and fixture generation.

With Navidrome 0.66.0 on PATH, run `python3 tests/navidrome.py`. Linux CI runs this isolated test with a generated silent WAV. It verifies discovery, search, full file transfer, range downloads, missing media and queue restoration in a fresh client.
