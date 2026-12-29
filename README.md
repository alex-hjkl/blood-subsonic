# blood-subsonic

A Blood client for the [OpenSubsonic](https://opensubsonic.github.io/docs/) and Subsonic REST APIs. Use it to browse a music library, manage playlists and queues, or feed audio to a player. Your application handles decoding and playback.

Tested with **Blood 0.0.26** and **Navidrome 0.66.0**. Other Subsonic servers may support different extensions.

## Installation

For a standalone application, start with this `package.blood`. If you already have a project, merge the dependencies and grants. In a workspace, put the grants in `workspace.blood`.

```blood
Package {
    name: "my_player"
    entry: "my_player.main"
    deps: [
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "subsonic", source: .Git { url: "https://github.com/alex-hjkl/blood-subsonic.git", tag: "v0.4.0" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    ]
    grants: [
        Grant { via: ["http", "schedule"], caps: [.Clock] }
        Grant { via: ["http", "tls"], caps: [.Fs] }
        Grant { via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
```

Run `blood pkg lock`. Native builds require Clang 16+. For a local checkout, see the [CLI package](examples/browse_cli/package.blood) and [workspace](workspace.blood).

## Quick start

Save this as `main.blood`. Set `SUBSONIC_URL`, `SUBSONIC_USER` and `SUBSONIC_PASS` in your environment, then run `blood run`. Use a public HTTPS server with the default transport.

```blood
namespace my_player

pub fn main() fails { subsonic.Error, std.sys.IoError } {
    provide { http.Client.Host } {
        let client = subsonic.Client.connect(
            std.sys.Env.var("SUBSONIC_URL") ?? "",
            std.sys.Env.var("SUBSONIC_USER") ?? "",
            std.sys.Env.var("SUBSONIC_PASS") ?? "",
        )?
        let caps = client.discover()?
        let client = if caps.supports_form_post() {
            client.with_request_method(.PostForm)
        } else {
            move client
        }
        let results = client.search3("Radiohead", subsonic.SearchOptions {
            song_count: .Some(20u64),
        })?
        for i in 0..results.songs.len() {
            std.sys.Stdio.write_out("${results.songs[i].title}\n")?
        }
    }
}
```

To try the [included CLI](examples/browse_cli/main.blood) from this repository, run `blood run browse_cli.main`. It discovers server capabilities and lists the five newest albums. It also accepts `SUBSONIC_API_KEY` instead of a username and password.

## Connection and authentication

- `Client.connect` uses salted token authentication. For an API key, pass `Auth.api_key(key)` in `Config` to `Client.new`. Use `Auth.legacy_password` only with older servers over HTTPS.
- `PostForm` moves JSON request parameters into the POST body. Media requests still use GET. Signed URLs contain credentials. Pass them through `subsonic.redact_url` before logging. Usernames, search terms and IDs may remain visible.
- Blood's pre-alpha HTTP, TLS and cryptography implementations are unaudited. Use HTTPS even on private networks where possible.

For LAN access, replace the `provide` block in `main` with the following and put the client code inside it. Set `allow_http` to `true` only for a trusted cleartext server such as `http://127.0.0.1:4533`.

```blood
provide {
    std.sys.Host,
    std.tasks.PoolTasks,
    http.DnsLookup,
    http.Client.Reactor(http.ClientReactorConfig {
        allow_private_ips: true,
        allow_http: false,
    }),
} {
    // Client code goes here.
}
```

## Streaming and downloads

For an external player, pass `client.stream_url(id, options)?` directly to the playback engine. For incremental reads in Blood, use `http.Client.Reactor`. The alternative `http.ClientFetch` buffers the entire file and enforces `max_response_bytes` (16 MiB by default).

```blood
pub fn read_track(client: subsonic.Client, id: str)
    needs { http.Client, std.sys.Random } fails { subsonic.Error } {
    let stream = client.open_stream(id, subsonic.StreamOptions {})?
    defer stream.close()
    loop {
        let chunk = stream.read_chunk(16_384u64)?
        // Feed chunk.data to the decoder before checking done.
        if chunk.done { break }
    }
}
```

- **Seeking** — use `StreamOptions.range` with `open_stream` for raw audio. For transcoded audio, check `caps.supports_transcode_offset()` before setting `time_offset` in seconds.
- **Offline files** — `open_download(id, .None)` returns a linear stream of the original file. To resume, pass `.Some(subsonic.ByteRange.from(offset))`. Append only after verifying HTTP 206 and the start of `content_range`. HTTP 200 means restart from zero.
- **Ownership** — close the handle with `defer` or consume it with `read_all(max_bytes)?`, which closes it even on failure. Use only one of these approaches.

On the development branch, use
`client.cover_art(id, subsonic.CoverOptions { size: .Some(240), max_bytes: .Some(4194304) })?`
to lower the response cap for one request. The client limit still applies.
The original `fetch_cover_art` call remains available.

## API guide

| Task | Methods and reference |
|---|---|
| [Discovery](system.blood) | `discover`, `ping`, extension checks, scan status and users |
| [Browsing](browse.blood) and [search](lists.blood) | `get_artists`, `get_album`, `get_song`, `get_album_list2`, `search3`, genres and lyrics |
| [Media](media.blood) | Streaming, downloads, `cover_art_url` and `fetch_cover_art` |
| [Playlists](playlists.blood) and [playback](actions.blood) | Playlist edits, ratings, favorites, scrobbling and queues |
| [Bookmarks](bookmarks.blood), [radio](radio.blood) and [shares](shares.blood) | List, create and delete saved items |
| [Custom endpoints](client.blood) | `call_raw` returns the parsed JSON envelope and server metadata |

For repeated tracks, check `caps.supports_index_based_queue()` and use `save_play_queue_by_index` with a zero-based index and a position in milliseconds. Empty options clear the queue.

## Errors and retries

Client methods report [subsonic.Error](error.blood). An HTTP 200 response can still contain an API error. Use `is_auth_error()` or `is_not_found()` to branch on the typed code. The library generates API error messages locally to avoid echoing credentials. Unexpected XML or HTML media responses raise `Error.Decode`.

Scope `http.Client.Retry` to reads. Subsonic also uses GET for writes. A lost response followed by a retry can duplicate a scrobble or playlist entry. `is_retryable()` indicates a transient failure only.

## Development

```sh
blood check
blood lint
blood test
python3 tests/readme.py
blood bench --samples 9 --warmup-ms 200 --min-ms 200
```

The default tests use HTTP stubs and a loopback server. The README check compiles the examples without connecting to a music server. The benchmarks decode synthetic responses with 100, 1,000, 10,000 and 100,000 songs, excluding HTTP and fixture generation.

With Navidrome 0.66.0 on PATH, run `python3 tests/navidrome.py`. Linux CI runs this isolated test with a generated silent WAV. It verifies discovery, search, full file transfer, range downloads, missing media and queue restoration in a fresh client.

## Contributor commands

With [just](https://just.systems), Python 3 and the build prerequisites installed,
run `just setup` to fetch pinned packages and diagnose the environment. Run
`just check`, `just test`, `just dev`, `just bench` or `just ci`. Use
`just test -k TEXT` and `just test --failed` for short feedback loops.
A sibling still-blood checkout can run `just test-local` against saved edits.

For a release, run `just bump X.Y.Z`, review and commit the manifest and README,
then run `just release-check`. On clean main, `just release` repeats verification,
pushes main and the matching tag together, and publishes GitHub release notes
using the authenticated GitHub CLI.

## License

[MIT](LICENSE)

## Library enumeration (0.3.0)

These APIs require v0.3.0 or later. On Navidrome and other
servers supporting empty search3 queries, consume one page at a time.

```blood
let pages = client.song_pages(subsonic.PageOptions { size: 500 })?
loop {
    let .Some(songs) = pages.next()? else { break }
    for song in songs { process(song) }
}
```

The cursor advances by the number returned, including rows the caller skips.
A short page may reflect server limits. An empty page finishes the scan.
A repeated sequence of song IDs raises a Decode error and ends the cursor.
Drop the cursor between requests to cancel. A transport failure leaves the
offset unchanged for a retry. The server may change during enumeration, so
deduplicate individual IDs when building an index.

Use client.set_song_starred(id, true)? to favorite a song and false to undo it.

### Compact song pages (0.4.0)

Use `pages.next_summaries()?` for a library index. Each `SongSummary` contains
the ID, title, album and artist names, album ID, display album artist, cover art,
path, suffix, bitrate, track and disc numbers, year, duration, starred timestamp
and directory/video flags. Use `next()?` for full metadata. Both calls advance
the same cursor and reject a repeated page even when its IDs are reordered.
