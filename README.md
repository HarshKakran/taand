# Taand

A small Mac app that puts the notch to work. Rest the pointer on it and a panel
opens. A *taand* (टाँड) is the high shelf in a house where you put things up out
of the way.

| Part | What it does |
|---|---|
| Copied | Keeps the text you copy for a day, up to 30 items. Click one to copy it again. |
| Shelf | Drag files onto the notch, then drag them out somewhere else. It points at your files and never copies them. |
| Reopen | Lists the last six apps you quit. Click one to start it again. |
| Next meeting | Shows a countdown, and a Join button for Zoom, Meet, Teams and Webex links. |
| Music | Shows the current song from Apple Music or Spotify. |

Closed, the notch widens a little when a meeting is within 15 minutes, music is
playing, or files are on the shelf. Screens without a notch get a drawn one.

## Run it

You need macOS 14 or later and Apple's Command Line Tools
(`xcode-select --install`). Full Xcode isn't needed.

```sh
git clone https://github.com/HarshKakran/taand.git
cd taand
./scripts/bundle.sh          # runs the checks, then builds
open dist/Taand.app
```

There is no Dock icon. Quit with the power button in the open panel.

- **Calendar:** press "Show my next meeting" and allow access. It reads the
  Mac's own Calendar app, so a Google calendar shows only once that account is
  added in System Settings under Internet Accounts.
- **Clipboard:** newer macOS versions may ask whether Taand can paste from
  other apps. The Copied list needs a yes.
- Start the bundled app, not `swift run Taand`. Without the bundle, macOS has
  no reason text to show and will stop it when it asks for the calendar.

## Status

**First version, not yet compiled or run on a Mac.** It was written on Linux.

| Checked | How |
|---|---|
| Rules in `TaandCore` (geometry, hover timing, clipboard, shelf, quit list, meetings, join links, music notices) | 48 checks pass: `swift run taand-check` |
| Code in `Taand` | Parses, and type-checks against hand-written stand-ins for Apple's frameworks. The real ones may still disagree. |
| Not checked at all | How it looks, whether clicks pass through when closed, dragging in and out, calendar access, music notices |

Watch the shelf first. The closed panel ignores the mouse and only starts
listening when a file drag reaches the notch, which is the least certain part.

## Privacy

It makes no network requests and saves nothing to disk. Copies that password
managers mark as private are skipped before they are read. That relies on the
app marking them: a password copied from a plain note is kept like other text.

## How it's put together

- `Sources/TaandCore` holds every rule that doesn't need a Mac, so it can be
  checked anywhere. Start reading here.
- `Sources/Taand/Watchers.swift` has four small watchers that write to
  `AppModel`. The views only read from it.
- `Sources/Taand/NotchController.swift` places one see-through panel that never
  changes size. Only the shape drawn inside it does, which keeps the edges steady.
- It uses only public Apple APIs.

## Left to do

1. Build and fix it on a real Mac.
2. Playback buttons, and music from browsers. macOS gives that only through a
   private framework, which the projects below reach with `mediaremote-adapter`.
3. A keyboard shortcut, start at login, images in Copied, a choice of screen.
4. A way for scripts to put a line in the notch, such as a finished build.

## Projects that already do this

Checked on 25 December 2026, from their own pages.

- **[Veylit](https://github.com/code-savan/veylit)**, from the reel. MIT license.
  Does all of the above and much more. Its README says it sends an anonymous
  usage count, which can be turned off, and that it isn't notarized by Apple.
- **[boring.notch](https://github.com/TheBoredTeam/boring.notch)**, the most
  established, with about 11,500 stars. GPL-3.0, so a version you share has to
  be GPL too.

Taand shares the idea, and none of their code, names or artwork.
