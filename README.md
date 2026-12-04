# Mango 🥭

A menu bar app for brightness, volume, picture settings and audio routing
across a MacBook's built-in display and an external monitor.

Written because BenQ's Display Pilot 2 drives the monitor over the same public
DDC/CI protocol, but wraps it in a slow Qt/WebEngine UI and ignores the laptop
panel entirely. Mango needs no software from the monitor's maker and works
with any monitor that supports DDC/CI.

## Features

**Displays**

- **Two brightness sliders** — the external monitor and the built-in panel,
  controlled independently.
- **Function keys** — `F1`/`F2` drive the monitor, `⌥F1`/`⌥F2` the built-in
  panel. With no monitor attached, both drive the built-in panel.
- **Picture controls on BenQ monitors** — picture mode, Low Blue Light, color
  temperature, B.I.+ and AI Contrast, using the same DDC/CI registers as
  Display Pilot 2. Each control appears only when the current picture mode
  supports it. On other brands this card stays hidden.
- **USB-C, DisplayPort and HDMI** — monitors on a Mac's built-in HDMI port are
  found automatically (see [How it works](#how-it-works)).

**Sound**

- **Volume** for whichever output is active, including monitors whose volume
  lives in hardware rather than in CoreAudio.
- **Trackpad volume** — rest one finger on the right edge of the trackpad for
  a moment until it clicks, then slide up or down to change the volume of
  whatever is playing: speakers, Bluetooth headphones, or the monitor. The
  cursor stays put while you do it.
- **Audio output and input switching** from the same panel.

**The app**

- **Mood icon** — the menu bar mango ripens from green to coral with
  brightness, perks up with volume, wilts when muted and blushes while Low
  Blue Light is on. Switch it off in Options for a plain monochrome mango.
- **First-launch setup** — walks through the Accessibility permission, then
  runs a live brightness test on your monitor and explains how to turn on
  DDC/CI if it doesn't respond. Rerun it any time from Options.
- **Options window** — version, update check against GitHub releases (with an
  Update badge in the panel when one is out), and a copyable summary of what
  Mango sees of your monitor for bug reports.
- **Feature switches** — *Monitor control* (brightness sliders and `F1`/`F2`)
  and *Volume control* (trackpad edge, volume slider, volume keys) can each be
  turned off from the panel; a disabled feature hands its keys back to macOS.
- **A compact HUD** under the menu bar replaces the macOS one, and stays out
  of the way while the panel is open.

## Install

Requires an **Apple Silicon Mac** (M1 or later) on macOS 14+. Intel Macs are not
supported — the display control path does not exist there.

Download the latest `Mango-*.dmg` from [Releases](../../releases), then:

1. Drag **Mango.app** to **Applications**.
2. Open it. Mango is signed and notarized by Apple, so macOS only asks once
   whether to open an app downloaded from the internet — click **Open**.
3. Follow the setup window. It asks for Accessibility permission — what lets
   the brightness and volume keys work — and checks that your monitor responds.

Mango lives in the menu bar, not the Dock. Look for the mango at the top
right; click it for the controls, and **Options** for updates and details.

**Updating:** quit Mango, drag the new version over the old one, and reopen
it. Notarized builds keep the Accessibility permission across updates. Coming
from an older, unnotarized build, the setup window asks for it once more. If it
still shows as off, remove Mango from the Accessibility list with **−** and add
it back with **+**.

## Troubleshooting

**The monitor's brightness doesn't change.**

1. Turn on **DDC/CI** in the monitor's own on-screen menu (often under
   *General*, *System* or *Other settings*). Many monitors ship with it off,
   and nothing on the Mac can switch it on.
2. On BenQ monitors, HDR and cinema picture modes drive the backlight
   themselves and ignore brightness commands. Switch to **Standard** from the
   panel.
3. Connect the monitor directly. Some docks, hubs and cheap adapters, and
   DisplayLink adapters in particular, don't carry DDC/CI.
4. Run the brightness test from **Options → Run Setup Again**, and use
   **Options → Copy** to share what Mango sees when reporting an issue.

**The brightness or volume keys do nothing.** Check **System Settings →
Privacy & Security → Accessibility**. If Mango shows as enabled but the keys
still don't work, the grant belongs to an older build: remove it with **−**
and add it back with **+**.

## Build from source

Requires Xcode command line tools. No Xcode project, no dependencies.

    ./build.sh                    # build and sign Mango.app in the repo
    ./package.sh 1.2.1            # build Mango-1.2.1.dmg for distribution
    ./scripts/render-icons.sh     # regenerate all icon assets

To run a local build, quit Mango and copy it into place with `ditto` (which
keeps the code signature intact, unlike `cp -R`):

    ditto Mango.app /Applications/Mango.app

`build.sh` signs with an Apple Development certificate for local use, so the
code hash stays identical across rebuilds and macOS keeps honouring the
Accessibility grant. An ad-hoc signature changes hash every build and silently
invalidates it — System Settings keeps showing the app enabled while the keys
stop working.

`--dist` (which `package.sh` passes) never uses that certificate. It signs
with Developer ID when one is installed (see below), otherwise ad-hoc. That is
deliberate: a Development certificate carries a team identity that only
validates on Macs provisioned for that developer account, so a
Development-signed build is killed at launch on anyone else's machine — it
appears to open, then vanishes with no menu bar icon. Ad-hoc has no identity to
validate and runs anywhere once the user approves it.

### Notarized releases

If a **Developer ID Application** certificate (paid Apple Developer Program)
is in the keychain, `--dist` signs with it and the hardened runtime instead,
and `package.sh` notarizes and staples both the app and the DMG, so the
"malware" warning goes away. One-time setup, with an
[app-specific password](https://account.apple.com):

    xcrun notarytool store-credentials mango-notary \
      --apple-id <apple id> --team-id <team id> --password <app-specific password>

Then `./package.sh 1.2.2` as usual. Set `NOTARY_PROFILE` to use a different
profile name.

The app icon and the menu bar mango are drawn in code
(`App/Sources/MangoArt.swift`), so the two always match.
`render-icons.sh` renders the icon set and `.icns` from that same drawing.

## How it works

| Control | Built-in display | External monitor |
| --- | --- | --- |
| Brightness | `DisplayServices` | DDC/CI VCP `0x10` |
| Volume | CoreAudio | CoreAudio, or DDC VCP `0x62` |
| Picture (BenQ) | — | DDC VCP `0xDC`, `0x14`, `0x19`, `0x81`, `0xF3` |

DDC/CI is spoken directly over I2C through `IOAVService`, the same public path
any DDC utility uses. The bus is slow — roughly 100 ms per read and 75 ms per
write — so all traffic runs on a background queue with cached values, and
writes coalesce to the newest pending value. Dragging a slider tracks the
finger rather than replaying a backlog.

Monitors on USB-C and DisplayPort answer on I2C address `0x37`. A Mac's
built-in HDMI port sits behind a Kinetic MCDP29xx DisplayPort-to-HDMI bridge
that forwards DDC/CI on `0xB7` instead. Mango retries an unanswered read on the
other address and keeps whichever responds.

Volume takes one of two paths depending on the active output device. Most
devices expose a CoreAudio volume; DisplayPort and HDMI monitors do not,
because their volume lives in the monitor's own hardware and is reachable only
over DDC.

## Monitor compatibility

Developed against a **BenQ EW2790U** over USB-C. Brightness and volume use
standard MCCS codes and should work on any monitor that answers DDC/CI.

Picture controls use BenQ's own registers, recovered from Display Pilot 2 and
verified on the EW2790U, so Mango enables them only when the monitor's EDID
reports BenQ (manufacturer `BNQ`). Other brands may use the same register
numbers for unrelated functions.

Two BenQ behaviours worth knowing:

- **Picture mode decides what else works.** VCP `0xDC` selects the picture
  mode, and each mode keeps its own color temperature, gamma and brightness.
  Color temperature (VCP `0x14`) is writable only in Standard, User and
  M-book; other modes accept the write and ignore it.
- **HDR and cinema modes lock brightness.** The firmware drives the backlight
  itself: brightness writes are accepted and read back correctly, but the
  panel ignores them. Mango detects this and offers to switch to Standard.

## Command line

`mon` is a small CLI sharing the same DDC engine:

    mon                  # status for both displays
    mon b|eb <0-100>     # built-in / external brightness
    mon v <0-100>        # external volume
    mon c <0-100>        # external contrast
    mon dim | bright     # both displays at once

Build it with:

    swiftc -O -o mon src/DDC.swift src/Builtin.swift src/main.swift

## Requirements

- Apple Silicon Mac (the DDC path uses `IOAVService`)
- macOS 14 or later
- A monitor with DDC/CI, connected by USB-C, DisplayPort or HDMI

## Licence

MIT
