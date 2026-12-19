<p align="center"><img src="design/logo.svg" width="120" alt="LocationLoop logo"></p>

# LocationLoop

An iPhone app that replaces the location your own device reports with that of a simulated
person living a plausible day in a real neighbourhood: at home at night, out to work or a
café along real streets, back home in the evening. Every app that reads the system
location sees it.

It runs on the phone itself, with Developer Mode on, and needs no jailbreak and no
computer after setup. It is a personal tool for your own device, signed with your own
developer account; it is not on the App Store (see the [disclaimer](#disclaimer)).

**Status: early.** The routine engine is tested and the app has run on one iPhone. How
long it holds the location with the screen locked, and how much battery it uses, are not
measured yet. See [docs/SPEC.md](docs/SPEC.md).

## Disclaimer

Apple will not approve this app: it changes the location the system reports, which the App
Store rules do not allow. It will never be on the App Store or TestFlight, and there is no
ready-to-install download.

**To run it you need your own paid Apple Developer account** (Apple Developer Program,
99 USD a year). You sign the app with it yourself. A free Apple ID is not enough, because
the app's tunnel extension needs the Network Extensions capability, which only paid teams
get.

Use it only on a device you own. You are responsible for how you use it and for following
the law and the terms of the services you use it with. The software comes with no warranty
(see [LICENSE](LICENSE)); when it stops, your real location is visible again.

## How it works

- You name a few places (home, work, cafés, a gym, a park) and a rough schedule.
- Two modes: **Autopilot** follows the schedule; **Manual** holds a location you set.
- Each day is planned from that with seeded randomness: departure times shift, some
  outings are skipped, one of several cafés is chosen. The position is a pure function of
  the time, so after a restart the person is where they would have been anyway.
- Trips follow streets from Apple Maps at walking or motorbike speed, slow down in
  corners and stop now and then. While staying, the position drifts within a distance
  you set (0–50 m).
- The app holds iOS's own developer location-simulation channel open through a local
  loopback tunnel. While staying it sends a position every 60 s, on the way every 4–8 s.

## Limits you should know

- When the connection drops (app killed, another VPN selected, restart), **the real
  location is visible** until it is back. The app notifies you; it cannot prevent it.
- Only the location is simulated. Steps, IP address, Wi-Fi, time zone and your other
  devices are not.
- Wi-Fi must be joined to connect (any network); cellular is fine afterwards.
- After an iOS update the pairing file must be created again, and a new major iOS may
  need a newer Developer Disk Image before the app works.
- Battery use is unmeasured so far.

## Install

You need: a Mac with Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`), a paid Apple Developer account, and an iPhone on iOS 17.4 or
newer connected by USB.

### 1. Prepare the iPhone

Turn on Developer Mode: Settings ▸ Privacy & Security ▸ Developer Mode, then restart when
asked. The switch appears once the iPhone has been connected to a Mac with Xcode.

### 2. Get the source and choose your own bundle identifier

```sh
git clone https://github.com/ptrinh/LocationLoop-iOS.git
cd LocationLoop-iOS
tools/fetch-vendor.sh        # downloads IDevice.xcframework, checked against a pinned SHA-256
```

The identifier `uk.trinh.locationloop` belongs to the author's team, so yours must differ.
Replace it with one of your own, for example `com.example.locationloop`, in both places:

```sh
sed -i '' 's/uk\.trinh\.locationloop/com.example.locationloop/g' project.yml tools/make-pairing.sh
```

### 3. Sign and install

```sh
echo 'DEVELOPMENT_TEAM = YOURTEAMID' > Config/Local.xcconfig   # your 10-character team id
xcodegen generate
open LocationLoop.xcodeproj
```

In Xcode, add your Apple account under Settings ▸ Accounts, pick your iPhone as the run
destination and press Run. Xcode registers the two app identifiers (the app and its tunnel
extension) in your team, creates the provisioning profiles and installs the app.

### 4. Create the pairing file

With the iPhone connected by USB and unlocked:

```sh
tools/make-pairing.sh
```

Tap **Trust** on the iPhone and enter the passcode if asked. The script creates a pairing
file and copies it into the app. The file holds a private key for your device; do not put
it in cloud storage. After an iOS update, run the script again.

### 5. Start

1. Open LocationLoop and join any Wi-Fi network.
2. Choose a mode at the top of the panel:
   - **Manual**: tap **Set location** and pick one of your places or a point on the map.
   - **Autopilot**: add your places and a schedule first; the app then fetches the
     streets between them (needs Internet).
3. Tap **Start**. Allow the VPN configuration, location access (it keeps the loop alive in
   the background) and notifications.
4. Tap **Stop** to get your real location back. If the app was ended while the loop was on,
   open it again; it clears the simulated location by itself, or use **Setup ▸ Restore the
   real location**.

To look around first, **Setup ▸ Load the sample routine** gives a made-up day around Kim
Mã, Hanoi, with approximate coordinates.

### The unsigned .ipa on the Releases page

Each [release](https://github.com/ptrinh/LocationLoop-iOS/releases) has an unsigned `.ipa`.
It does not install as it is: it has no signature and no entitlements. It is there for
people who sign apps with their own tools. Sign the app and its tunnel extension with a
paid team and give both the entitlement `com.apple.developer.networking.networkextension`
= `[packet-tunnel-provider]`. The pairing script copies the file into the app by bundle
identifier, so set the same identifier in `tools/make-pairing.sh`. Building from source as
above is simpler.

## Tests

```sh
swift test --package-path Packages/LoopCore
```

The core has no dependency on UIKit or the device library. Among other things the tests
walk three days second by second and fail on any jump in position.

## Layout

| Path | What |
| --- | --- |
| `Packages/LoopCore` | Routine model, day planner, motion and noise, tunnel helpers, tests |
| `LocationLoop` | App: session, device layer, route fetching, screens |
| `LocationLoopTunnel` | Packet tunnel extension (loopback only) |
| `Examples/routine.sample.json` | Sample routine, also bundled in the app |
| `design` | Logo (`logo.svg`) and the icon renderer (`make-icon.swift`) |
| `tools` | `fetch-vendor.sh`, `make-pairing.sh` |
| `docs/SPEC.md` | Specification |

Your own routine and routes stay in the app's storage on the device and are covered by
`.gitignore` should you export them into the working copy.

## Credits and licence

LocationLoop is based on [LocSim](https://github.com/Rockykln/locsim) by rockykln and uses
code from it for the device connection, the tunnel extension (itself based on
[StosVPN](https://github.com/SideStore/StosVPN) by the SideStore Team) and the pairing
script. The device protocol is [idevice](https://github.com/jkcoxson/idevice) by Jackson
Coxson. Full notices are in [NOTICE.md](NOTICE.md).

MIT, see [LICENSE](LICENSE). Not affiliated with Apple. Use it only on devices you own.
