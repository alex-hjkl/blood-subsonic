# blood-subsonic

A Blood client for the [OpenSubsonic](https://opensubsonic.github.io/docs/) and Subsonic REST APIs. Use it to browse a music library, manage playlists and queues, or feed audio to a player. Your application handles decoding and playback.

Tested with **Blood 0.0.28** and **Navidrome 0.66.0**. Other Subsonic servers may support different extensions.

## Installation

For a standalone application, start with this `package.blood`. If you already have a project, merge the dependencies and grants. In a workspace, put the grants in `workspace.blood`.

```blood
Package {
    name: "my_player"
    entry: "my_player.main"
    deps: [
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "tls", source: .Blood, caps: [.Fs] }
        Dep { name: "tls.awslc", source: .Blood, allow_ffi: true, caps: [.Fs, .Random] }
        Dep { name: "subsonic", source: .Git { url: "https://github.com/alex-hjkl/blood-subsonic.git", tag: "v0.5.2" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    ]
    grants: [
        Grant { via: ["http", "schedule"], source: .Blood, caps: [.Clock] }
        Grant { via: ["http", "tls.io"], source: .Blood, caps: [.Fs, .Net] }
    ]
}
```

Run `blood pkg lock`. Native builds require Clang 16+. For a local checkout, see the [CLI package](examples/browse_cli/package.blood) and [workspace](workspace.blood).

## Quick start

Save this as `main.blood`. Set `SUBSONIC_URL`, `SUBSONIC_USER` and `SUBSONIC_PASS` in your environment, then run `blood run`. Use a public HTTPS server with the default transport.

```blood
namespace my_player

pub fn main() fails { subsonic.Error, std.sys.IoError } {
    provide { tls.awslc.Sys, tls.awslc.Live, http.Client.Host } {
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
- The application chooses the TLS backend. These examples use `tls.awslc`, which links AWS-LC statically. Provide `tls.Disabled` instead when every request is plain HTTP, such as in loopback tests.
- Blood's pre-alpha HTTP, TLS and cryptography packages are unaudited, including the AWS-LC binding. Use HTTPS even on private networks where possible.

For LAN access, replace the `provide` block in `main` with the following and put the client code inside it. Set `allow_http` to `true` only for a trusted cleartext server such as `http://127.0.0.1:4533`.

```blood
provide {
    std.sys.Host,
    std.tasks.PoolTasks,
    http.DnsLookup,
    tls.awslc.Sys,
    tls.awslc.Live,
    http.Client.Reactor(http.ClientReactorConfig {
        allow_private_ips: true,
        allow_http: false,
    }),
} {
    // Client code goes here.
}
```

## Common tasks

- [Streaming, range downloads and cover art](docs/usage.md#streaming-and-downloads)
- [Indexing a library with compact song pages](docs/usage.md#library-enumeration)
- [Development, testing and releasing](docs/development.md)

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

## License

[MIT](LICENSE)
