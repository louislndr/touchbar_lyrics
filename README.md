# Touch Bar Lyrics

A Touch Bar app for MacBooks that shows the current song (cover, title, artist) and Apple Music–style
time-synced lyrics, with playback controls, over a gradient made from the album's colors.

- Works with Music and Spotify (read through AppleScript)
- Lyrics from [LRCLIB](https://lrclib.net), cached in `~/Library/Caches/TouchBarLyrics`
- Takes over the whole Touch Bar using the private system-modal Touch Bar API (as MTMR / Pock do)
- Menu bar ♫ icon: show/hide, full-width toggle, explicit-word censoring, lyrics timing offset

## Build & run

```sh
./build.sh --run
```

Builds `build/TouchBarLyrics.app` with `swiftc` (no Xcode project needed).
