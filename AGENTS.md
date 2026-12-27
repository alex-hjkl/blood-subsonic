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
