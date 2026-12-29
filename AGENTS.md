# blood-subsonic

Standalone Blood library (`namespace subsonic`) implementing an OpenSubsonic / Subsonic REST API client.

## Commands

```sh
blood check   # typecheck and ownership verification
blood lint    # soundness, style, and lexicon lints (blood-lint.json)
blood test    # unit tests (http.Client.Stub) + loopback integration tests (http.BoundServer)
```

## Conventions

- Keep all network I/O behind `needs { http.Client }` and salt generation behind `needs { std.sys.Random }`.
- Never log or embed raw passwords, tokens, salts, or API keys in `Show` output or `Error` values; always pass URLs through `redact_url`.
- Keep JSON decoding resilient to omitted fields, explicit `null`s, stringified numbers, and single-item-as-array server quirks.

## Development and release

- `just ci` runs the Blood checks and builds the CLI and README examples.
  Use `just bench` to compare full and compact decoding with the same fixtures.
- Close streaming response bodies even on short reads and failure paths.
  Keep compact and full decoders consistent for common fields.
- Check integration with uncommitted changes using `just local test` from a
  sibling still-blood checkout. Use `just bump VERSION` to prepare a version.
  `just release-check` stays local. Only run `just release` when asked to push a release tag.
