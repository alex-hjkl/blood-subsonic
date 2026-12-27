# blood-subsonic

A standalone, pure-Blood client library for the [OpenSubsonic](https://opensubsonic.netlify.app/docs/) and Subsonic REST APIs (used by [Navidrome](https://www.navidrome.org/), Gonic, Airsonic, and other self-hosted music servers).

Designed for music players, CLI tools, and automation in Blood, with Navidrome compatibility as a practical priority while remaining independent of any UI framework or audio playback engine.

## Features

- **Pure Blood, minimal dependencies** — depends only on Blood's `std` and built-in `http` package.
- **Idiomatic Blood effects** — all I/O flows through `http.Client` and salt generation through `std.sys.Random`, making every workflow deterministic and testable without external servers.
- **Credential safety by design** — passwords and API keys are stored in `std.Redacted<str>`, `Show` never prints secrets, temporary password buffers are zeroized after MD5 hashing, and all URLs recorded in `subsonic.Error` have `p`, `t`, `s`, and `apiKey` automatically redacted.
- **Multiple authentication modes** — recommended salted MD5 token (`Auth.token`), OpenSubsonic API key (`Auth.api_key`), legacy hex-encoded password (`Auth.legacy_password`), and unauthenticated discovery (`Auth.Anonymous`).
- **GET & OpenSubsonic `formPost`** — switch to `RequestMethod.PostForm` to send credentials and large parameter lists in `application/x-www-form-urlencoded` POST bodies.
- **Resilient JSON decoding** — tolerates real-world server differences (omitted optional fields, explicit `null`s, stringified integers, omitted empty arrays, and single-item objects where arrays are expected) plus OpenSubsonic/Navidrome extensions (ReplayGain, multi-artist tags, contributors, bit depth / sampling rate, structured lyrics).
- **Streaming & artwork** — build signed URLs (`stream_url`, `cover_art_url`, `download_url`) for external playback engines, fetch cover art into memory (`fetch_cover_art`), or stream audio incrementally with Blood's linear `MediaStream` handle (`open_stream`) so connections can never leak.
- **Extensible** — call any newer or server-specific endpoint via `Client.call_raw` and `Client.build_url`.

> [!NOTE]
> Blood's pre-alpha `std.crypto` and `pkg/tls` / `pkg/http` are currently unaudited upstream. Keep that in mind when evaluating transport security for production deployments.

## Installation

Requires **Blood 0.0.25+** (and Clang 16+ for native builds).

Add `blood-subsonic` to your Blood project with `blood pkg add`:

```sh
blood pkg add github:alex-hjkl/blood-subsonic@v0.1.0
blood pkg lock
```

`blood pkg add` will print the exact `caps` and transitive `grants` required by `http` (for `schedule`, `tls`, and `tls.io`).

For local development inside a Blood workspace (`workspace.blood` at a common ancestor), list both packages in `workspace.blood` with the `http` grants and reference the library via `.Path`:

```blood
// package.blood
Package {
    name: "my_player"
    deps: [
        Dep { name: "subsonic", source: .Path { path: "../blood-subsonic" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    ]
}
```

## Quick Start

```blood
namespace my_player

pub fn main() fails { subsonic.Error, std.sys.IoError } {
    provide { http.Client.Host } {
        let client: subsonic.Client = subsonic.Client.connect(
            "https://music.example.com",
            "alice",
            "my-password",
        )?

        let server: subsonic.ServerInfo = client.ping()?
        std.sys.Stdio.write_out("Server: ${server.server_type ?? "subsonic"} (API ${server.version})\n")?

        let results: subsonic.SearchResult3 = client.search3("Radiohead", subsonic.SearchOptions {
            album_count: .Some(10u64),
            song_count: .Some(20u64),
        })?

        for i in 0..results.songs.len() {
            let song = results.songs[i]
            let url: str = client.stream_url(song.id, subsonic.StreamOptions {
                format: .Some("opus"),
                max_bit_rate: .Some(192u64),
            })?
            std.sys.Stdio.write_out("${song.title} -> ${subsonic.redact_url(url)}\n")?
        }
    }
}
```

### Connecting to a Local / LAN Server (e.g. `http://127.0.0.1:4533`)

Blood's `http.Client.Host` fails closed on cleartext `http://` and private RFC 6890 IP addresses by default. For local or LAN Navidrome instances, use `http.Client.Reactor` with explicit opt-in:

```blood
provide {
    std.sys.Host,
    std.tasks.PoolTasks,
    http.DnsLookup,
    http.Client.Reactor(http.ClientReactorConfig {
        allow_http: true,
        allow_private_ips: true,
    }),
} {
    let client = subsonic.Client.connect("http://127.0.0.1:4533", "alice", "sesame")?
    let info = client.ping()?
}
```

## Configuration & Authentication

```blood
let client = subsonic.Client.new(subsonic.Config {
    base_url: "https://music.example.com",
    auth: subsonic.Auth.api_key("nd-api-key"), // or Auth.token(user, pass)
    client_name: "my-desktop-player",
    request_method: .PostForm,                 // OpenSubsonic formPost extension
    timeout: http.ClientTimeout {
        connect_ms: 5_000,
        headers_ms: 15_000,
        total_ms: 30_000,
        idle_ms: 15_000,
    },
    user_agent: .Some("my-desktop-player/1.0"),
})?
```

## Server Discovery & Upgrading to `formPost`

```blood
let client: subsonic.Client = subsonic.Client.connect(url, user, pass)?
let caps: subsonic.ServerCapabilities = client.discover()?
let client: subsonic.Client = if caps.supports_form_post() {
    client.with_request_method(.PostForm)
} else {
    move client
}
```

## Retries & Concurrency

Keep retry middleware scoped to reads. Subsonic uses GET for writes too. Retrying a failed `scrobble` or `updatePlaylist` can record a play or append a track twice if the response was lost. `Error.is_retryable()` indicates a transient failure only.

```blood
provide { http.Client.Host } {
    let client = subsonic.Client.connect("https://music.example.com", "alice", "sesame")?
    let retry = http.RetryConfig.backoff(http.BackoffOptions { attempts: 3u64 })
    provide { http.Client.Retry(move retry) } {
        scope {
            let t1 = fork { client.get_artists(.None)? }
            let t2 = fork { client.get_playlists(.None)? }
            let r1 = t1.join()
            let r2 = t2.join()
            let artists = r1?
            let playlists = r2?
        }
    }
    // Send writes outside the retry scope.
}
```

## Streaming Audio Without Buffering

Use `http.Client.Reactor` for incremental reads. `http.ClientFetch` buffers the entire response before returning and rejects files above `max_response_bytes` (16 MiB by default). The same limit protects buffered JSON, artwork and downloads.

`Client.open_stream` returns a `linear` `MediaStream` handle (optionally with a `ByteRange` for HTTP `206 Partial Content` seeking). Blood's compiler enforces that `stream.close()` is called on every control-flow path (including early `?` exits via `defer`), or you can drain a bounded slice with `stream.read_all(max_bytes)?`:

```blood
let stream: subsonic.MediaStream = client.open_stream(song.id, subsonic.StreamOptions {
    range: .Some(subsonic.ByteRange.from(0u64)),
})?
defer stream.close()
loop {
    let chunk: http.ClientBodyChunk = stream.read_chunk(16_384u64)?
    // Feed chunk.data to your audio decoder
    if chunk.done { break }
}
```

For offline storage, call `client.open_download(song.id, .None)?` and consume the same linear handle. To resume, pass `.Some(subsonic.ByteRange.from(offset))`. Check for HTTP 206 and a matching `content_range` before appending. HTTP 200 means the server returned the whole file. A rejected range raises `Error.HttpStatus` with status 416.

Internal media requests ask for JSON error envelopes. Unexpected XML and HTML content types raise `Error.Decode`. External playback URLs keep the server's default response format and contain credentials. Redact them before logging.

Use `caps.supports_transcode_offset()` before seeking by time in transcoded music and `caps.supports_index_based_queue()` before saving duplicate tracks by index. Provide a valid zero-based index for a non-empty queue. Empty options clear it.

## Calling Custom or Future OpenSubsonic Endpoints

```blood
let raw: subsonic.RawResponse = client.call_raw(
    "getPodcasts",
    [subsonic.Param.new("includeEpisodes", "false")],
)?
// Inspect raw.body (std.json.Value) and raw.server (subsonic.ServerInfo)
```

## Supported Endpoints

| Category | Methods |
|---|---|
| **System & Discovery** | `ping`, `discover`, `get_open_subsonic_extensions`, `supports_extension`, `get_license`, `get_scan_status`, `start_scan`, `get_user` |
| **Browsing** | `get_music_folders`, `get_genres`, `get_artists` (`ArtistsIndex.all_artists`), `get_artist`, `get_artist_info2`, `get_album`, `get_album_info2`, `get_song`, `get_top_songs`, `get_similar_songs2`, `get_lyrics_by_song_id`, `get_music_directory` |
| **Lists & Search** | `get_album_list2`, `get_random_songs`, `get_songs_by_genre`, `get_starred2`, `get_now_playing`, `search3` |
| **Playlists** | `get_playlists`, `get_playlist`, `create_playlist`, `update_playlist`, `delete_playlist` |
| **Annotations & Playback** | `star`, `unstar`, `set_rating`, `scrobble`, `report_now_playing`, `scrobble_played`, `get_play_queue`, `save_play_queue`, `get_play_queue_by_index`, `save_play_queue_by_index` |
| **Bookmarks, Radio & Shares** | `get_bookmarks`, `create_bookmark`, `delete_bookmark`, `get_internet_radio_stations`, `create_internet_radio_station`, `update_internet_radio_station`, `delete_internet_radio_station`, `get_shares`, `create_share`, `update_share`, `delete_share` |
| **Media & Artwork** | `stream_url`, `download_url`, `cover_art_url`, `open_stream` (with `ByteRange` / `MediaStream.read_all`), `fetch_cover_art`, `fetch_download`, `open_download` |
| **Extensibility & Config** | `call_raw`, `build_url`, `build_url_with_salt`, `with_request_method`, `with_timeout`, `with_max_response_bytes`, `with_use_view_suffix` |

## Error Handling

All fallible client methods raise `subsonic.Error`:

- `Error.InvalidConfig` — invalid URL, empty client name, rating outside `0..=5`, etc.
- `Error.Api { code, message, endpoint }` — typed `ApiErrorCode` (`WrongCredentials`, `InvalidApiKey`, `DataNotFound`, `NotAuthorized`, etc.). The library generates the message locally because server text may echo credentials.
- `Error.HttpStatus { status, endpoint, url }` — non-2xx HTTP status (URL redacted)
- `Error.Timeout { phase, endpoint, url }` — connect, header, idle, or total timeout (URL redacted)
- `Error.Cancelled { endpoint }` — structured task-scope cancellation
- `Error.Transport { detail, endpoint, url, retryable }` — DNS, connect, TLS, or body-read failure (URL redacted)
- `Error.Decode { detail, endpoint }` — invalid JSON or unexpected envelope shape
- `Error.RandomFailed { detail }` — OS entropy failure while generating salt

Helper predicates: `err.is_auth_error()`, `err.is_not_found()`, `err.is_timeout()`, `err.is_cancelled()`, `err.is_retryable()`.

## Development & Testing

```sh
blood check
blood lint
blood test
```

For CPU and peak memory measurements run `blood bench --samples 9 --warmup-ms 200 --min-ms 200 -k bench_search3`. Each benchmark parses a synthetic JSON response and decodes 100, 1,000 or 10,000 songs. Fixture generation and HTTP are outside the timed loop.

Tests include:
- **Deterministic unit tests** (`auth_tests.blood`, `models_tests.blood`, `client_tests.blood`) using `http.Client.Stub` and `std.sys.Random.Fixed`.
- **End-to-end loopback HTTP integration tests** (`integration_tests.blood`) running an in-process mock OpenSubsonic/Navidrome server on `127.0.0.1:0` via `http.BoundServer`.

With Navidrome 0.66.0 and Python 3 on PATH, run `python3 tests/navidrome.py` for an additional compatibility test. It starts an isolated loopback server and generates a silent WAV larger than 16 MiB. It checks discovery, search, complete playback, partial download, missing media and a duplicate-track queue round trip. Linux CI runs this test.

Run the included CLI example ([examples/browse_cli/main.blood](examples/browse_cli/main.blood)) against your server:

```sh
SUBSONIC_URL=https://music.example.com SUBSONIC_USER=alice SUBSONIC_PASS=secret blood run browse_cli.main
```

## License

MIT — see [LICENSE](LICENSE).
