# phonemic

Use an Android phone's microphone as an audio input on a Mac.

Audio only. No video is captured, no window opens, and no app is installed on the phone.
Everything stays on the USB cable between the phone and the Mac: no cloud, no account,
no telemetry.

```
phonemic on                  start the stream and check that real audio arrives
phonemic status              on or off, with the current level
phonemic off                 stop everything it started
phonemic off --debug-off     also switch USB debugging off on the phone
phonemic autostart on|off    turn the mic on by itself whenever the phone is plugged in
```

## What you need

- A Mac and an Android 12 or newer phone, joined by a USB data cable.
- [scrcpy](https://github.com/Genymobile/scrcpy), adb and ffmpeg:

  ```
  brew install scrcpy ffmpeg
  brew install --cask android-platform-tools
  ```

- One loopback audio device: a virtual device that hands whatever is played into it
  back out as an input. phonemic uses "Camo Microphone" by default, the device the Camo
  webcam app installs; the Camo app itself does not need to be open. BlackHole 2ch
  and VB-Cable are dedicated alternatives. To use a different one:

  ```
  export PHONEMIC_DEVICE="BlackHole 2ch"
  ```

  The device must be one macOS allows as a default input. macOS only lists those in its
  own pickers (Sound settings, Dictation). "Microsoft Teams Audio" loops audio back
  correctly but is not allowed as a default input, so macOS never lists it; only apps
  that show every audio device can select it.

## Phone setup, once

1. Settings > About phone > Software information > tap "Build number" seven times.
2. Settings > Developer options > USB debugging: on.
3. Plug the phone into the Mac, unlock it, and allow the computer when asked.

On Samsung phones USB debugging may be greyed out while Auto Blocker is on
(Settings > Security and privacy > Auto Blocker).

## Use

Put `phonemic` somewhere on your `PATH`, then:

```
phonemic on
```

In the app that needs a microphone, choose the loopback device ("Camo Microphone" unless
you changed it). For macOS Dictation that is System Settings > Keyboard > Dictation >
Microphone source.

The phone can be locked, screen off and face down. `on` does not wake it.

The first `on` may make macOS ask whether your terminal may use the microphone. Say yes:
`on` listens to the loopback device for two seconds to prove that sound is arriving.

`PHONEMIC_SOURCE=mic phonemic on` uses the phone's general microphone tuning instead of
the default, which is tuned for speech recognition.

## Start by itself

```
phonemic autostart on
```

installs a per-user launchd agent (`~/Library/LaunchAgents/phonemic.watch.plist`). Every
10 seconds it looks for a USB device offering Android debugging and runs `phonemic on`
when one appears, so plugging the phone in is enough.

- It uses the loopback device and audio source that were set when you ran
  `phonemic autostart on` (`PHONEMIC_DEVICE`, `PHONEMIC_SOURCE`); a launchd agent does
  not see what you export in a terminal. Run `phonemic autostart on` again after
  changing either.
- After `phonemic off` the mic stays off until the phone is unplugged and plugged in
  again, or you run `phonemic on`. Unplugged means that one of the 10-second checks
  found no phone. A restart of the Mac may count as that, if the first check after you
  log in comes before the phone is back on USB (not tested, see below).
- If a start fails it waits for the next plug-in instead of retrying. The reason is in
  `watch.log` in the state folder (see "How it works" and, after an update, "Updating").
- It relies on USB debugging staying on, which leaves that door open (see below).
  `phonemic off --debug-off` still closes it; autostart then waits until you switch
  debugging back on at the phone.
- `phonemic autostart off` removes the agent.

## How it works

```
phone mic -> scrcpy (over USB) -> named pipe -> ffmpeg -> loopback device -> your apps
```

- scrcpy runs with `--no-video --no-window --no-playback --no-control`. It records raw
  audio into a named pipe and plays nothing itself. `--no-control` matters: without it
  scrcpy would also copy the phone's clipboard to the Mac's whenever it changes.
- ffmpeg plays that pipe into the loopback device, chosen by name. The system default
  input and output are never read or changed, so there is nothing to restore.
- ffmpeg itself can only be given the device's position in the list of outputs, so `on`
  looks that position up just before it starts ffmpeg and checks it again before it
  reports success. If audio devices were added or removed in between, it stops everything
  and asks you to run `on` again.
- `on` succeeds only if the level at the loopback device's input is above digital
  silence (-91 dB). Otherwise it stops everything again and says why.
- `off` stops scrcpy and ffmpeg, removes the pipe, and stops the adb server if phonemic
  was the one that started it.
- `on`, `off` and the autostart check take turns, through a lock held with macOS's
  `lockf`. `off` first leaves a stop marker, so a start that is still under way stops
  itself, and then waits for its turn to clean up. If it gets no turn within 10 seconds
  it stops whatever is recorded as running; the marker still keeps a stuck start from
  going live later. `on` waits up to 30 seconds for its turn and then gives up. On a Mac
  without `lockf` the commands run without the lock, with the same stop marker.
- The record of the running session, the markers, the lock and the logs live in the state
  folder, `~/Library/Application Support/phonemic`. Only your account can read it, and
  macOS does not empty it as it empties temp folders, at every restart and after a few
  idle days. So `status` and `off` find a session however long it has been running, and
  the marker that a manual `off` leaves for autostart is not swept away. A process id
  from that record is trusted only if it belongs to a scrcpy or ffmpeg that was started
  on phonemic's own pipe.

## What USB debugging exposes

scrcpy needs USB debugging. While it is on, any program running under your account on a
computer the phone has authorized can control the phone without a further prompt: see
the screen, type, read the clipboard, record the microphone and camera, install apps,
read photos and downloads. While the adb server is running, which it is whenever the mic
is on, the same goes for programs under every other account on that Mac: the server
listens on a loopback port that any local account can connect to. A computer the phone
has not authorized gets nothing until you unlock the phone and accept its key.

To close that door when you are not using the mic:

- `phonemic off --debug-off` switches USB debugging off from the Mac. It can only be
  switched back on from the phone itself. If the phone cannot be reached, or the option
  is mistyped, the mic is still stopped and the command ends with an error that says
  debugging is still on.
- Or switch it off by hand under Developer options. "Revoke USB debugging
  authorizations" there makes the phone forget every computer.

## Network

There is no Wi-Fi mode: it would make the phone listen for debug connections on your
network. On the Mac only loopback is used. adb listens on 127.0.0.1:5037 while the mic
is on, and scrcpy on 127.0.0.1:27183 while it connects. Nothing is reachable from
another machine.

Loopback is shared by everything on the Mac, though, and neither port checks who
connects. Any program on the Mac, under any account, can use adb's port to control the
phone (see above). One that connects to scrcpy's port in the moment before the phone
does is taken for the phone and can feed in sound of its own.

## Updating

Versions before 2026-12-08 kept their state in the per-user temp folder, which macOS
empties. After an update from one of them, with the new script in the old one's place,
nothing needs doing:

- The first command, or the next autostart check, stops a session that such a version
  started. With autostart on, the next check starts it again; otherwise run
  `phonemic on`. A session whose record macOS had already cleaned away is stopped too,
  but an adb server it started keeps running: `adb kill-server` stops that.
- An autostart that was held back by a manual `off` stays held back.
- The launch agent goes on writing `watch.log` into the temp folder, where it was told to
  when it was set up. `phonemic autostart on` moves that log to the state folder. Like
  every `autostart on`, it takes `PHONEMIC_DEVICE` and `PHONEMIC_SOURCE` from the shell
  you type it in and ends a hold, so with the phone plugged in the mic starts.

## Tests

```
./test.sh
```

runs a copy of the script against stand-ins for adb, scrcpy, ffmpeg and launchd in a
throwaway folder, and checks what the sections above promise, most of all that `off`
means off whatever else is going on. It needs no phone and takes a minute or two. The
copy cannot start the real adb, scrcpy or ffmpeg, and cannot touch your launch agent or
your state folder. `./test.sh slow` adds the cases that sit out the 10- and 30-second
waits.

## Dependencies

Tested with exactly these. A flag marks American origin.

| Package | Version | Origin | Check |
|---|---|---|---|
| scrcpy | 5.0.1 | Genymobile, France | Homebrew bottle `arm64_tahoe` sha256 `2be4dcfa74bed0423ad50e09f0ce1d355a353e0d5797272b7392550729af6246` |
| scrcpy-server (ships inside scrcpy) | 5.0.1 | Genymobile, France | sha256 `764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536` |
| adb (android-platform-tools) | 37.0.0 | Google, USA ⚑ | |
| ffmpeg | 9.0.2 | international volunteer project | |
| SDL3, libusb (used by scrcpy) | 3.4.18, 1.0.30 | SDL: US-led ⚑; libusb: international | |
| Loopback device | Camo audio driver 2.5.0 | Reincubate, UK | |

To check what you have:

```
scrcpy --version
shasum -a 256 "$(brew --prefix scrcpy)/share/scrcpy/scrcpy-server"
```

`brew pin scrcpy` keeps Homebrew from moving scrcpy to a version this was not tested
with. phonemic warns when the installed version differs.

## Tested, and not

Tested on one Apple-silicon Mac (macOS 26) with one Android 17 phone:

- `on`, `off`, `status`, and `on` when already on.
- The mic keeps streaming with the phone locked, face down, and both, for five minutes.
- A session started while the phone was already locked; the screen stayed off.
- `off` leaves no process, pipe or listening socket behind, and the phone reports the
  microphone released.
- Failures: unknown audio device, scrcpy refusing to start, the stream dying mid-session.
- The Mac's default input and output were the same before and after.
- "Camo Microphone" as the loopback device with the Camo app closed.
- macOS Dictation taking speech from the phone through that device.
- Autostart: started by launchd, turned the mic back on after the phone was unplugged
  and plugged in again, and left it off after a manual `off`.
- `./test.sh`, with stand-ins instead of a phone: see "Tests".

Not tested:

- Sessions longer than a few minutes. Nothing corrects for drift between the phone's
  clock and the Mac's, so over hours the delay may grow or small gaps may appear.
  `phonemic off` then `on` resets it.
- Delay from phone to Mac. It was not measured.
- `off --debug-off` end to end. Only the permission to change the setting was checked.
- Autostart across a logout or a restart of the Mac, and with it whether a manual `off`
  still holds afterwards when the phone stayed plugged in. `test.sh` only imitates what a
  restart does to the temp folder and to the processes.
- Other phones, Android versions and Macs. Of loopback devices, only "Camo Microphone"
  and "Microsoft Teams Audio" were tried.

## Known limits

- With "Camo Microphone" as the loopback device, the Camo app streaming at the same time
  feeds the same device, so the two mix. Uninstalling Camo removes the device.
- Android may keep showing its microphone indicator after `off` although the mic has been
  released ([scrcpy issue 5980](https://github.com/Genymobile/scrcpy/issues/5980)).
- Logs from the last session are kept in the state folder. `watch.log`, the autostart
  log, is never trimmed; it grows by a line or two each time the phone is plugged in.

## Licence

MIT. See `LICENSE`.
