# Touch Bar Lyrics

![Touch Bar showing synced lyrics on a blue, purple and orange gradient](docs/hero.png)

Apple Music–style, time-synced lyrics on your MacBook Pro's Touch Bar, with the current song, album
cover and playback controls, over a gradient made from the album's colors.

Works with **Apple Music** and **Spotify**.

## Features

- **Synced lyrics** that fill in as they're sung, word by word when the lyrics include word timing
- **Playback controls**: previous, play/pause and next; tapping the cover also plays or pauses
- **Colors from the album cover**, adjusted to keep the text readable
- **Stays visible in every app**, across the full Touch Bar or next to the Control Strip
- **Explicit-word censoring**, on by default
- **Adjustable lyrics timing**, in 0.1 s steps

## Screenshots

Real Touch Bar captures. Click one to see it full size.

**Every album gets its own gradient**, made from the two main colors of its cover:

![Passionfruit: brown, purple and deep blue gradient](docs/passionfruit.png)

![NOKIA: green gradient](docs/nokia.png)

![Take Care: warm brown gradient](docs/take-care.png)

![Classic: gold gradient](docs/classic.png)

**Instrumental breaks** show dots that fill up until the next line:

![Three dots filling up during an instrumental break](docs/instrumental.png)

## Requirements

- A MacBook Pro with a Touch Bar
- macOS 12 or later
- The Music or Spotify desktop app
- Xcode or its Command Line Tools (`xcode-select --install`) to build

## Build and run

```sh
./build.sh --run
```

This builds `build/TouchBarLyrics.app` with `swiftc` and opens it. No Xcode project is needed.
To keep the app, move it to `/Applications`.

On first launch, macOS asks for permission to control Music or Spotify. The app needs it to read the
current song and control playback. You can change it later in **System Settings > Privacy & Security >
Automation**.

## Menu bar options

| Option | What it does |
|---|---|
| Show on / Hide from Touch Bar | Shows or hides the lyrics; the ♪ button in the Control Strip brings them back |
| Use Full Touch Bar | Hides the Control Strip to give the lyrics more room |
| Censor Explicit Words | Masks the middle of explicit words |
| Lyrics Earlier / Later | Shifts the lyrics by 0.1 s |

## How it works

- The current song is read through AppleScript once a second and when the player reports a change.
  The position is interpolated in between to keep the lyrics smooth.
- Lyrics come from [LRCLIB](https://lrclib.net). Synced lyrics are cached in
  `~/Library/Caches/TouchBarLyrics`.
- Covers come from the player, with the iTunes Search API as a fallback.

| File | Role |
|---|---|
| `main.swift` | App setup, menu and playback history |
| `NowPlaying.swift` | Reads and controls Music and Spotify, fetches covers |
| `Lyrics.swift` | Finds, caches and parses lyrics |
| `LyricsView.swift` | Lyrics animation |
| `BarView.swift` | Touch Bar layout and colors |
| `TouchBarController.swift` | Shows the bar in every app |
| `Censor.swift` | Masks explicit words |

## Limitations

- It uses private Apple APIs to stay on the Touch Bar, so a macOS update could break it, and it
  can't be distributed on the Mac App Store.
- Not every song has synced lyrics on LRCLIB.
- The layout is sized for the 13-inch Touch Bar.

## Privacy

There are no accounts or analytics. Song details (title, artist, album and duration) are sent to
LRCLIB to find lyrics. The artist and album or title may be sent to Apple to find a missing cover.
