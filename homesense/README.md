# HomeSense

Home button gestures for **iPhone 7 / 7 Plus / 8 / 8 Plus / SE** on **iOS 15.x** (rootless jailbreak).

HomeSense hooks SpringBoard's `SBHomeHardwareButton` and its gesture-recognizer
configuration, so gestures can be remapped without replacing the whole button
handler. Because the recognizers are opt-in, the button keeps its stock
behaviour until you actually change something in Settings.

## Features

- **Single press, double press, long press** — remap to Home, Lock, App Switcher,
  Screenshot, Control Center, Notification Center, Reachability, Siri, launch an
  app by bundle ID, or "do nothing".
- **Tap-and-hold** — press twice and keep holding; defaults to **Screenshot**.
- **Rest-finger pulse** — a light Taptic tap when your finger touches the Touch ID
  ring (the capacitive sensor, no click). Off by default.
- **Haptics** — configurable feedback on every action.
- Everything is configured in **Settings → HomeSense** (PreferenceLoader).

## Requirements

- iPhone 7/8/SE class device with a real home button (arm64).
- iOS 15.0 – 15.8.x.
- Rootless jailbreak (palera1n / Taurine / Dopamine) with ElleKit or Substrate.
- `preferenceloader` for the settings pane.

## Install (Sileo)

Add the repo and install the package:

```
https://bord133122.github.io/my-jailbreak-repo/
```

Package: `com.bord133122.homesense`

## Build

```bash
export THEOS=~/theos
make package FINALPACKAGE=1
```

The resulting `.deb` is in `packages/`.

### Build note for this machine

The bundled Theos clang is 10.0, which cannot parse the iOS 15 SDK headers
(`_Nullable_result`, `NS_FORMAT_ARGUMENT` on `NSAttributedString`). The package
was built with the system toolchain instead:

```bash
make package FINALPACKAGE=1 \
  TARGET_CC=/usr/bin/clang \
  TARGET_CXX=/usr/bin/clang++ \
  TARGET_LD=/usr/bin/clang++ \
  LDFLAGS=-fuse-ld=lld
```

`ARCHS = arm64` is set on purpose: A10 does not use arm64e.

## How it works

| File | Purpose |
| --- | --- |
| `Tweak.x` | SpringBoard hooks, gesture recognizers, actions, prefs loading |
| `prefs/` | Preference bundle (`PSListController` + `Root.plist`) |
| `layout/` | PreferenceLoader entry |
| `HomeSense.plist` | MobileSubstrate filter (`com.apple.springboard`) |

Gestures are recognised by `SBHomeHardwareButtonGestureRecognizerConfiguration`:
HomeSense creates replacement `UIHBClickGestureRecognizer` /
`UILongPressGestureRecognizer` instances, attaches them to the main display's
system gesture manager and writes them back into the configuration. The
"rest finger" gesture is a long-press recognizer with `minimumPressDuration = 0`,
which fires as soon as the capacitive ring reports contact.

All private selectors are resolved through runtime checks; if iOS 15.8 renamed
something, the tweak stays inert instead of crashing SpringBoard.

## Limitations

- True **swipes** across the home button are not exposed by iOS — the ring only
  reports contact, not direction. "Rest finger" and press timings are what we get.
- Replacing **single press** or **long press** changes core button behaviour.
  Both are opt-in ("System default"), and a respring is needed when you change
  which gestures are replaced. If you ever lock yourself out, boot with
  `tweakdisable` / use AssistiveTouch.
- Tested by building and static inspection only; no physical 15.8 device was
  available during development. Treat 0.1.0 as beta.
- No `libhooker`-specific code: the package links `libsubstrate` and works with
  ElleKit's compatibility layer.

## Uninstall

Remove the package in Sileo, then respring. Preferences are stored in
`com.bord133122.homesense.plist` and can be deleted manually.

## Credits

Idea and packaging: BORD133122. The gesture-recognizer approach follows the
long-established technique used by earlier home-button tweaks (notably
DVirtualHome); the implementation here is written from scratch for iOS 15
rootless.
