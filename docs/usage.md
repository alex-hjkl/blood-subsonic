# Working with media and libraries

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

## Library enumeration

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

### Compact song pages

Use `pages.next_summaries()?` for a library index. Each `SongSummary` contains
the ID, title, album and artist names, album ID, display album artist, cover art,
path, suffix, bitrate, track and disc numbers, year, duration, starred timestamp
and directory/video flags. Use `next()?` for full metadata. Both calls advance
the same cursor and reject a repeated page even when its IDs are reordered.

## Default options on the development branch

For the common case call `client.song_pages()?`, `client.search3(query)?`,
`client.stream_url(id)?`, `client.open_stream(id)?` or `client.cover_art(id)?`.
The explicit options remain available. Treat stream URLs as credentials.
