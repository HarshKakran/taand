# Taand

A small Mac app that puts the notch to work. Rest the pointer on it and a panel
opens, or press Control-Option-T. A *taand* (टाँड) is the high shelf in a house
where you put things up out of the way.

| Part | What it does |
|---|---|
| Copied | Keeps the text and images you copy for a day, up to 30 items. Click one to copy it again, or pin it to keep it until you quit Taand. |
| Shelf | Drag files onto the notch, then drag them out somewhere else. It points at your files and never copies them. One click sends them all with AirDrop. |
| Next meeting | Shows a countdown, and a Join button for Zoom, Meet, Teams and Webex links. |
| Music | Shows what's playing in any app or browser, with its cover, the time, and previous, play/pause and next. |
| Batteries | Shows how full this Mac and each connected Bluetooth device is, if the device says. Opens for a few seconds when a device other than the Mac drops to 20%. |
| Speed test | Measures download, upload and delay, only when you start it. Names the server it used. A test takes up to 30 seconds and can use over 100 MB. |
| Focus timer | Counts down 5, 15, 25 or 50 minutes, then opens with a sound. |
| Settings | Start at login, album art lookup, and Quit. |

Open, it is Liquid Glass on macOS 26 and later, and black before that. Closed,
it stays exactly the size of the notch. Screens without a notch get a
drawn one.

## Run it

You need macOS 14 or later and Apple's Command Line Tools
(`xcode-select --install`). Full Xcode isn't needed.

```sh
git clone https://github.com/HarshKakran/taand.git
cd taand
./scripts/bundle.sh          # runs the checks, then builds
open dist/Taand.app
```

If it says an SDK is incomplete, a folder in
`/Library/Developer/CommandLineTools/SDKs` has no `SDKSettings.plist`. That
breaks Swift's default build system for every project, so the script falls back
to the older one, which Apple is retiring. Move that folder elsewhere to fix it.

There is no Dock icon. Quit from the gear in the open panel.

- **Calendar:** press "Show my next meeting" on the calendar card and allow
  access. It reads the Mac's own Calendar app, so a Google calendar shows only
  once that account is added in System Settings under Internet Accounts.
- **Clipboard:** newer macOS versions may ask whether Taand can paste from
  other apps. The Copied list needs a yes.
- **Speed test:** works as it is, using Cloudflare's test, or Apple's
  `networkQuality` when Cloudflare has had enough tests for the hour. For servers
  nearer to you, install Ookla's tool. Run it once yourself to read and accept
  its terms, which allow personal, non-commercial use only:

  ```sh
  brew tap teamookla/speedtest
  brew install speedtest
  speedtest
  ```
- Start the bundled app, not `swift run Taand`. Without the bundle, macOS has
  no reason text to show and will stop it when it asks for the calendar.

## Status

Builds and runs on macOS 27 with the Command Line Tools alone. The rules in
`TaandCore` have 74 checks: `swift run taand-check`.

## Privacy

It saves nothing you copy or park to disk, and goes online for two things only:

- **Speed tests**, when you start one. Ookla, Cloudflare or Apple runs the test
  and sees your IP address, as any website does. Ookla's own
  [privacy policy](https://www.speedtest.net/about/privacy) applies to its tool.
- **Album covers.** It sends a song's title and artist to Apple's iTunes search,
  and to MusicBrainz if Apple has no match, once a song while the panel is open.
  MusicBrainz covers come from the Internet Archive. It never does so for a plain browser tab,
  whose title may be any page or video. The gear has a switch to turn it off.

Copies that password managers mark as private are skipped before they are read.
That relies on the app marking them: a password copied from a plain note is kept
like other text.

## How it's put together

- `Sources/TaandCore` holds every rule that doesn't need a Mac, so it can be
  checked anywhere. Start reading here.
- `Sources/Taand/Watchers.swift` has the small classes that watch the
  clipboard, music, batteries and calendar and run speed tests. They write to
  `AppModel`, which the views read from.
- `Sources/Taand/NotchController.swift` places one see-through panel that never
  changes size. Only the shape drawn inside it does, which keeps the edges steady.
- It uses public Apple APIs, except for music. macOS keeps that in a private
  framework that answers only Apple's own programs, so `PanelWatcher` asks
  through `osascript` while the panel is open. A macOS update could break it.
- The waves behind the song are only an animation. They don't follow the sound.
- Views keep no `@State`: since the macOS 27 SDK it needs full Xcode.

## Left to do

1. A choice of screen, and of keyboard shortcut.
2. A way for scripts to put a line in the notch, such as a finished build.

## Projects that already do this

Checked on 25 December 2026, from their own pages.

- **[Veylit](https://github.com/code-savan/veylit)**, from the reel. MIT license.
  Does most of the above and much more. Its README says it sends an anonymous
  usage count, which can be turned off, and that it isn't notarized by Apple.
- **[boring.notch](https://github.com/TheBoredTeam/boring.notch)**, the most
  established, with about 11,500 stars. GPL-3.0, so a version you share has to
  be GPL too.

Taand shares the idea, and none of their code, names or artwork.
