# Taand

A small Mac app that puts the notch to work. Rest the pointer on it and a panel
opens, or press Control-Option-T. A *taand* (टाँड) is the high shelf in a house
where you put things up out of the way.

| Part | What it does |
|---|---|
| Copied | Keeps the text and images you copy for a day, up to 30 items. Click one to copy it again, or pin it to keep it until you quit Taand. |
| Shelf | Drag files onto the notch, then drag them out somewhere else. It points at your files and never copies them. One click sends them all with AirDrop. |
| Calendar | Shows your next event of any kind, and a Join button for Zoom, Meet, Teams and Webex links. Click it for today and tomorrow. |
| Event reminders | For the last five minutes before an event, an orange line around the notch runs down. When it starts, the notch drops down to say so. |
| Music | Shows what's playing in any app or browser, with its cover, the time, and previous, play/pause and next. |
| Batteries | Shows how full this Mac and each connected Bluetooth device is, if the device says. Opens for a few seconds when a device other than the Mac drops to 20%. |
| Speed test | Measures download, upload and delay, only when you start it. Names the server it used. A test takes up to 30 seconds and can use over 100 MB. |
| Focus timer | Counts down 5, 15, 25 or 50 minutes, then opens with a sound. Meanwhile it keeps distracting sites and apps away. |
| Settings | Start at login, album art lookup, what to block, your phone, and Quit. |

Open, it is Liquid Glass on macOS 26 and later, and black before that. Closed,
it stays exactly the size of the notch, apart from that countdown line. Screens without a notch get a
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

- **Calendar:** press "Show my events" on the calendar card and allow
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
- **Permissions after an update:** macOS ties them to the app's signature, so it
  may ask again after each build. Taand offers to make a free certificate that
  stops this, or run `scripts/certificate.sh` and build again. It is optional. It
  stays in your login keychain as "Taand Local Signing". A program that got hold
  of its key could pose as Taand. On a work Mac, check that it is allowed.
- Start the bundled app, not `swift run Taand`. Without the bundle, macOS has
  no reason text to show and will stop it when it asks for the calendar.

## Blocking while you focus

While the timer runs, Taand looks once a second at the app in front, and at the
open page if that is a browser.

- **Sites on the list** are moved to a blank page, and **apps** are hidden, not
  quit. The notch then offers to allow that one for 5 minutes or until the end.
- **YouTube videos and Shorts** are sorted by the language model built into macOS.
  Lessons, talks and documentaries play on. For the rest the notch asks, and no
  answer in 15 seconds means no. It needs macOS 26 and Apple Intelligence.
  Without them it asks about every video.
- **YouTube Music**, and YouTube's home page and search, are never blocked.

Change the list under the gear, in "Blocked while focusing". It covers Brave,
Chrome, Comet, Edge and Safari as they are. macOS asks once for each browser.
It is a nudge, not a lock: stopping the timer or quitting Taand ends it.

### Firefox

Firefox needs the small add-on in `firefox/`, and it only keeps add-ons that
Mozilla has signed. That is free, and the add-on can stay unlisted:

1. Zip it: `cd firefox && zip ../taand-firefox.zip * && cd ..`
2. Sign in at [addons.mozilla.org/developers](https://addons.mozilla.org/developers/),
   choose to submit a new add-on, then "On your own", and upload the zip.
3. Download the signed file, save it in this folder as `taand-firefox.xpi`, and
   run `scripts/bundle.sh`.
4. Open Taand and press the gear, then "Set up" next to "Block in Firefox too".

To try it before that, press the same "Set up" and follow the message. Such an
add-on is gone when Firefox quits.

### An Android phone

[MacroDroid](https://www.macrodroid.com) can block apps on the phone for as long
as the timer runs. These steps follow its documentation and haven't been tried
on a phone yet.

1. In MacroDroid, create a global integer variable named `taand_end`.
2. Add a macro with the trigger **Webhook (URL)** and the identifier `taand`.
   Copy its address. It needs no action that matters, such as a log entry.
3. Add a second macro. Trigger: **Application Launched**, with the apps to
   block. Action: **Launch Home Screen**. Constraint: the variable `taand_end`
   is greater than the current time in seconds since 1970. MacroDroid's magic
   text list, under the "..." button, has the current time.
4. In Taand, press the gear, then "Set up" next to "Block on my Android phone
   too", and paste the address. Keep it private: anyone who has it can start or
   stop the block.

Taand sends `taand_end`, and `taand_seconds` with the seconds left, when the
timer starts, and zeros when it stops. The phone knows the end, so the block ends
on time even if the Mac is asleep. It covers apps, not sites in the phone's
browser.

## Status

Builds and runs on macOS 27 with the Command Line Tools alone. The rules in
`TaandCore` have 108 checks: `swift run taand-check`.

## Privacy

It saves nothing you copy, park or browse to disk, and goes online for these
things only:

- **Speed tests**, when you start one. Ookla, Cloudflare or Apple runs the test
  and sees your IP address, as any website does. Ookla's own
  [privacy policy](https://www.speedtest.net/about/privacy) applies to its tool.
- **Album covers.** It sends a song's title and artist to Apple's iTunes search,
  and to MusicBrainz if Apple has no match, once a song while the panel is open.
  MusicBrainz covers come from the Internet Archive. It never does so for a plain browser tab,
  whose title may be any page or video. The gear has a switch to turn it off.
- **YouTube videos, while the focus timer runs.** It asks YouTube for the title and
  channel of a video you open, except in a private window of a Chromium browser
  or Firefox. Safari doesn't say which windows are private.
- **Your phone**, if you set it up. The timer's end goes through MacroDroid's and
  Google's servers.

Page addresses are checked on the Mac and then forgotten. The Firefox add-on
reports the open page to Taand only while the timer runs.

Copies that password managers mark as private are skipped before they are read.
That relies on the app marking them: a password copied from a plain note is kept
like other text.

## How it's put together

- `Sources/TaandCore` holds every rule that doesn't need a Mac, so it can be
  checked anywhere. Start reading here.
- `Sources/Taand/Watchers.swift` has the small classes that watch the
  clipboard, music, batteries and calendar and run speed tests. They write to
  `AppModel`, which the views read from.
- `Sources/Taand/FocusGuard.swift` does the blocking, and `Firefox.swift` talks
  to the add-on through a second copy of Taand that Firefox starts.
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
