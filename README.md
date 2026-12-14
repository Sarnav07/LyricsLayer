# LyricLayer

LyricLayer is a personal macOS menu-bar app that shows line-synced Spotify Desktop lyrics over your work. Use a thin strip while coding, a two-line card while reading, or hide it in a particular app.

## Build and open

Requires macOS 14 or later and the Xcode Command Line Tools.

```sh
./build-app.sh
open dist/LyricLayer.app
```

Open Spotify Desktop and play a track. Select the musical-list icon in the menu bar, then **Connect Spotify**. Approve the macOS Automation prompt so LyricLayer can read the track and its position. If you denied access, enable Spotify for LyricLayer in **System Settings → Privacy & Security → Automation**, then reconnect.

## Set up layouts

- In **Settings → Layouts**, edit Strip and Card or create another preset. Each preset remembers its display, position, width, font, text color, and background opacity.
- **Match Foreground App Colors** uses the active app’s icon to tint the lyric lines and keeps their background transparent, even when you select a preset manually. Turn it off for a fixed text color and adjustable background opacity.
- To move a preset, choose **Reposition Overlay**, drag it, then select **Finish Positioning** in the menu bar.
- In **Settings → App Rules**, pair an app with a preset. Choose **Auto** in the menu bar to follow those assignments. For two tasks inside the same app, choose a preset from the menu. That manual override stays selected until you return to Auto.
- In **Settings → Page Colors**, choose the current app or enter a page URL. Name a color and choose **Save As** to add it to that page’s options. Choose **Default Lyric Color** to apply one automatically. A browser page’s default takes priority over its app’s default and the layout color.
- Enable **Read Current Page** for Chrome or Safari and approve its macOS Automation prompt. Page rules use the HTTP(S) address and path, ignoring queries and fragments. Saved page addresses and colors stay on this Mac.
- In **Settings → Spotify**, import an LRC for the current song or adjust its timing in 0.1-second steps. Imported lyrics take priority over online results. The **Lyrics Reader** displays available text, including lyrics without timestamps.

Playback detection happens locally. Online lookups send the track title, artist, album, and duration to [LRCLIB](https://lrclib.net/docs). The app stores settings and imports locally. Missing or instrumental lyrics fall back to the track title.

## Check a build

Run `./build-app.sh --test` for the lyric timeline, playback clock, app rules, and LRCLIB request handling. In the packaged app, try switching between two apps with different rules, skipping or seeking in a track, and moving the overlay to a second display. The optional terminal probe at `dist/LyricLayer.app/Contents/MacOS/LyricLayer --spotify-probe` reads one Spotify snapshot. macOS can attribute the probe’s permission to the terminal running it.
