# Lyrics Overlay

get your spotify lyrics on top of your screen

A menu bar app for macOS 13+ that shows the lyrics of whatever Spotify is playing, in glowing text on top of your screen, with white flashes from the corners on bass hits.

## Build
```
./build.sh
```
This makes `Lyrics Overlay.app` in this folder. Drag it to Applications if you like.

## First run
1. Open the app. A music-note icon appears in the menu bar and the settings window opens.
2. macOS asks to let Lyrics Overlay control Spotify: click **OK** (needed to read the song).
3. For the bass flashes, macOS asks for **Screen & System Audio Recording**. Turn Lyrics Overlay on in System Settings, then quit and reopen the app. (Only audio is used; nothing is recorded or saved.)

## How it works
- Song + position: read from the Spotify app on your Mac (free or Premium). Optional: log in to your Spotify account through the Web API in Settings › Spotify (needs your own Client ID and a Premium account).
- Lyrics: synced lyrics from LRCLIB (lrclib.net).
- Bass: captures Spotify's audio with ScreenCaptureKit, low-pass filters it and flashes when the bass jumps above its running average.

## Customize
Settings has tabs for font, size, weight, color, karaoke fill, glow color/size/strength/layers, position, alignment, previous/next lines, background panel, animations, lyrics timing offset, flash shape/corners/color/brightness/size/fade, bass threshold and cutoff, presets, and style export/import.

Menu bar icon: toggle lyrics and flashes, test the flash, nudge the timing, reload lyrics.
