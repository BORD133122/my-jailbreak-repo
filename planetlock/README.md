# PlanetLock

A miniature solar system on the iOS lock screen — built for **iPhone 7 Plus, iOS 15.x, palera1n rootless**.

| Element | What it shows |
| --- | --- |
| Central planet | Battery level: fill ring around the planet and the percentage inside it. Colour turns green → amber → red, and cyan while charging (with a small bolt). |
| Satellites | One glowing satellite per lock screen notification (up to 7), each with a comet trail on its own orbit. |
| Orbits | Three dashed rings with bright arcs sliding along them. |
| Starfield | 120 seeded stars that twinkle, with depth-based parallax. |
| Gyroscope | Tilting the phone shifts the stars and tilts the orbit plane. |

The view is fully non-interactive (`userInteractionEnabled = NO`), so taps and swipes go straight to the lock screen. Animation stops when the lock screen is dismissed.

## Build

Requirements: [Theos](https://theos.dev) with the iOS 15.6 SDK, `make`, `ldid`.

```sh
export THEOS=~/theos
make package FINALPACKAGE=1
```

The tweak is built as a **rootless** package (`THEOS_PACKAGE_SCHEME = rootless`), so it installs into `/var/jb`.

## Install

Copy the `.deb` to the device and install with Sileo / `dpkg -i`, or just install it from the repo:

```sh
sileo://source/https://bord133122.github.io/my-jailbreak-repo/
```

Respring is required (`killall -9 SpringBoard`).

## Preferences

No settings bundle — values live in `com.bord133122.planetlock` and can be changed with `defaults` or Filza, then post the change notification:

```sh
defaults write com.bord133122.planetlock Enabled -bool YES
defaults write com.bord133122.planetlock Scale -float 1.2          # 0.4 – 1.8
defaults write com.bord133122.planetlock VerticalPosition -float 0.46  # 0.12 – 0.9
defaults write com.bord133122.planetlock ShowStars -bool YES

killall -HUP SpringBoard   # or post com.bord133122.planetlock/prefsChanged
```

The tweak also listens for `com.bord133122.planetlock/prefsChanged` and reloads without a respring.

## Notes

* Notification counting uses private SpringBoard classes, discovered by name at runtime: `SBLockScreenNotificationListController` is located under the lock screen controller, then its request list is read (with a view-count fallback). If nothing is found the planet simply has no satellites.
* Battery monitoring is enabled on `UIDevice` inside SpringBoard.
* Tested target: iPhone 7 Plus (arm64), iOS 15.8, palera1n rootless.
