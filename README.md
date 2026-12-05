<p align="center">
  <img src="assets/icon/icon.png" width="140" alt="Mashify logo" />
</p>

<h1 align="center">Mashify</h1>

<p align="center">
  A Spotify / YouTube&nbsp;Music-style, audio-only music player built with Flutter.<br/>
  Search, queue, playlists, synced lyrics and background playback — in a dark, native-feeling UI.
</p>

> ## ⚠️ Educational use only
> This project is a **personal, educational experiment** in building a music-player UI and audio pipeline with Flutter.
> It is **not affiliated with, endorsed by, or connected to YouTube or Google**.
> Streaming or downloading content from YouTube outside its official apps may violate YouTube's Terms of Service.
> It is not intended for distribution or commercial use, and you are solely responsible for how you use it.
> Please support artists through official services.

## Features

**Player**
- Audio-only playback with background play, lock-screen and notification controls (previous / play-pause / next / seek)
- Dynamic accent colour taken from the current song's artwork
- Full-screen Now Playing with blurred artwork, glow, custom seek bar
- Shuffle, repeat (off / all / one), sleep timer, queue sheet with drag-to-reorder and swipe-to-remove
- Double-tap the artwork to like a song
- Playback stops when the app is swiped away from recents
- In-app updates: checks GitHub Releases for a newer version, downloads the APK inside the app and hands it to the Android installer
- Faster starts: next tracks are resolved ahead of time

**Lyrics**
- Live, time-synced lyrics with auto-scroll and tap-to-seek
- Lyrics written in Bengali / Hindi script shown in Latin letters (e.g. Banglish) via a built-in transliterator

**Discover**
- Home with greeting, quick picks, recently played, genre carousels (Trending, Lo-fi, Bollywood, Coke Studio, Acoustic, Workout, Old is gold, Hip-hop, Pop, Party), "See all" for any category and infinite scroll
- Live search-as-you-type, suggestions, search history, infinite results
- Home content is cached so the app opens instantly

**Library**
- Liked Songs, Recently played and custom playlists (create / rename / delete), all stored on-device
- Track menu: like, add to playlist, play next, add to queue, copy link

**Design**
- Deep-black premium dark theme, skeleton loading, animated equalizer on the playing track
- Frosted-glass mini player that expands into Now Playing
- Native feel: Cupertino transitions on iOS, predictive back on Android, haptics, edge-to-edge

## Tech

| | |
|---|---|
| Framework | Flutter (Dart 3) |
| Audio | `just_audio`, `audio_service` |
| Stream resolving | NewPipe Extractor (Android, via Kotlin platform channel), `youtube_explode_dart` (iOS) |
| Lyrics | [LRCLIB](https://lrclib.net) |
| Storage | `shared_preferences`, `cached_network_image` |

## Platforms

- **Android** — primary, tested on a Pixel 8 Pro
- **iOS** — experimental, less tested

## Disclaimer

Mashify is provided "as is", without warranty of any kind. All trademarks and content belong to their respective owners.
