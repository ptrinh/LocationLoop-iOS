<p align="center"><img src="design/logo.svg" width="120" alt="LocationLoop logo"></p>

# LocationLoop

An iPhone app that replaces the location your own device reports with that of a simulated
person living a plausible day in a real neighbourhood: at home at night, out to work or a
café along real streets, back home in the evening. Every app that reads the system
location sees it.

It runs on the phone itself, with Developer Mode on, and needs no jailbreak and no
computer after setup. It is a personal tool for your own device, sideloaded with a
developer certificate; it is not on the App Store.

**Status: early.** The routine engine is tested and the app builds and runs in the
simulator. It has not been run on a real iPhone yet. See [docs/SPEC.md](docs/SPEC.md).

## How it works

- You name a few places (home, work, cafés, a gym, a park) and a rough schedule.
- Each day is planned from that with seeded randomness: departure times shift, some
  outings are skipped, one of several cafés is chosen. The position is a pure function of
  the time, so after a restart the person is where they would have been anyway.
- Trips follow streets from Apple Maps at walking or motorbike speed, slow down in
  corners and stop now and then. While staying, the position drifts a few meters.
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

## Build

Requirements: Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen), a paid Apple
Developer membership (Network Extensions need one).

```sh
tools/fetch-vendor.sh                                   # IDevice.xcframework, checksum-pinned
echo 'DEVELOPMENT_TEAM = YOURTEAMID' > Config/Local.xcconfig
xcodegen generate
open LocationLoop.xcodeproj                             # run on your iPhone
```

If you change the bundle identifier, change it in `project.yml` and in
`tools/make-pairing.sh` too.

## Set up the iPhone

1. Turn on Developer Mode (Settings ▸ Privacy & Security) and install the app.
2. Connect the iPhone by USB, unlock it and run `tools/make-pairing.sh`. It creates a
   pairing file and copies it into the app. The file holds a private key for your
   device; do not put it in cloud storage.
3. In the app: add your places, set the schedule, then **Setup ▸ Fetch missing routes**.
4. Join Wi-Fi and tap **Start**. Allow the VPN configuration, location access (keeps the
   loop alive in the background) and notifications.

To look around first, **Setup ▸ Load the sample routine** gives a made-up day around Kim
Mã, Hanoi, with approximate coordinates.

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
