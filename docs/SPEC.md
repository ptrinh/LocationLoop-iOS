# LocationLoop — specification

Version 0.1 (draft), 2026-12-19

## 1. Purpose

LocationLoop runs on an iPhone with Developer Mode on and replaces the location the
system reports with that of a simulated person who lives a plausible day inside a real
neighbourhood: at home at night, out to work or a café, short trips on real streets, back
home in the evening. Every app that reads Core Location sees the simulated position.

It is a personal tool for the owner's own device. It is sideloaded with a developer
certificate and is not meant for the App Store.

### Goals, in priority order

1. **No visible jump to the real location** while the loop runs, including with the
   screen locked and on cellular.
2. **Low battery cost.** The loop should be cheap enough to leave on all day.
3. **Believable movement**: real streets, human speeds, dwell times, day-to-day variation.
4. **Recoverable**: after the app was killed or the phone restarted, the simulated person
   is where they would have been anyway, not back at a start point.

### Non-goals

- Spoofing anything but Core Location: motion and step data, IP address, Wi-Fi and
  cell information, and time zone are untouched.
- Other devices on the same Apple Account. They keep reporting their own location.
- Hiding the tool from the device owner or from iOS. The VPN icon stays visible, and so does
  the blue location pill unless the owner grants "Always" location access.
- Windows, Android, Mac or server-side variants.

## 2. Constraints from iOS

These were established from existing open-source tools (see §11) and shape the design.

| Fact | Consequence |
| --- | --- |
| Since iOS 17 a simulated location lasts only while the DVT location-simulation channel is open. iOS restores the real location when it closes. | A process on the phone must hold the channel open for as long as the loop runs. |
| An external host over Wi-Fi loses the tunnel about 100 s after the phone locks (deep sleep). | The channel is held by the app on the phone itself, not by a Mac or server. |
| An app can reach the phone's own developer services only if its traffic arrives from another address. | A local packet tunnel reflects packets sent to `10.7.0.1` back to the device. |
| The pairing service is exposed only while Wi-Fi is associated. | Wi-Fi (any network, no Internet needed) is required to connect; an established tunnel survives a switch to cellular. |
| The location service accepts latitude and longitude only. | Speed and heading are implied by successive points. |
| iOS can drop the simulation on its own, e.g. when another device of the same Apple Account shares its location. | A watchdog compares a coarse system fix with the simulated position and resends at once. |
| A Developer Disk Image (DDI) must be mounted, and it changes with major iOS versions. | The app mounts it on connect; after an iOS update the loop can be unavailable until a matching image exists. |
| The pairing file is invalidated by an iOS update or a reset. | Pairing is redone from a computer after each update. |
| Network Extensions need a paid Apple Developer membership. | Building requires a paid team. |

Minimum iOS: 17.4 as a build setting. The prebuilt idevice library is compiled for iOS
26.5, so versions below that are untested. Development and testing target: iOS 27.2.

## 3. Architecture

```
┌────────────────────────── iPhone ──────────────────────────┐
│  LocationLoop (app)                                          │
│   ├─ UI (SwiftUI)                                            │
│   ├─ LoopSession        scheduler, reconnect, watchdog       │
│   │    ├─ Persona       position = f(time, routine)  ◄─ LoopCore
│   │    ├─ DeviceLink    RPPairing tunnel + DVT channel  ◄─ idevice
│   │    ├─ LoopbackTunnel  starts/stops the extension         │
│   │    └─ KeepAlive     coarse background location           │
│   └─ RoutePlanner       MapKit directions → RouteBook        │
│                                                              │
│  LocationLoopTunnel (packet tunnel extension)                │
│   └─ reflects 10.7.0.0 → 10.7.0.1 TCP back to the device     │
│                                                              │
│  remotepairingd / DVT location simulation (iOS)              │
└──────────────────────────────────────────────────────────────┘
```

- **LoopCore** — Swift package without UIKit, Core Location or the device library. It
  holds the routine model, the day planner, the motion model and the tunnel helpers. It
  builds and runs its tests on macOS and Linux.
- **App target** — session, device layer, MapKit route planning, UI.
- **Tunnel extension** — routes only the peer address `10.7.0.1/32`; talks to no server;
  stops by itself 120 s after the app's heartbeat stops.
- **idevice** (Rust, MIT) — prebuilt `IDevice.xcframework`, pinned by version and
  SHA-256, fetched by `tools/fetch-vendor.sh`.

The device layer and the tunnel extension are derived from LocSim (MIT); see `NOTICE.md`.

## 4. Routine model

A routine is one JSON document. The user's own routine stays on the device and is never
part of the repository; the repository ships a sample only.

```jsonc
{
  "version": 1,
  "seed": 8472615,                    // changes every random choice when changed
  "timeZone": "Asia/Ho_Chi_Minh",
  "home": "home",                     // place id; every day starts and ends here
  "vehicle": "motorbike",             // motorbike | car | walk
  "walkUpToMeters": 500,              // shorter trips are walked
  "bedtimeMinute": 1350,              // 22:30, latest return home
  "bedtimeJitterMinutes": 30,
  "places": [
    { "id": "home", "name": "Home", "kind": "home",
      "latitude": 21.0312, "longitude": 105.8190, "radiusMeters": 12 }
  ],
  "weekday": [
    { "startMinute": 495, "jitterMinutes": 12, "candidates": ["work"], "skipChance": 0.03 }
  ],
  "weekend": [ ... ]
}
```

- **Place** — a named point with a `kind` (home, work, cafe, food, gym, shop, park,
  other) and a radius. The radius bounds how far the position wanders while staying.
- **Block** — "around `startMinute`, go to one of `candidates`". `jitterMinutes` shifts
  the departure, `skipChance` drops the block on some days, and with several candidates
  one is chosen per day.
- **Day rule** — a day begins at home at 00:00 and ends at home. If the last block does
  not lead home, a return trip is added around bedtime. Each day is therefore
  self-contained.

### Validation

A routine is rejected with a message when: `home` names no place; a block names an
unknown place or has no candidates; a coordinate is out of range; `startMinute` is
outside 0–1439; blocks are not in ascending order; or any place lies more than 30 km from
home (a likely typo that would produce an implausible trip).

## 5. Motion model

### 5.1 Determinism

`Persona.fix(at: Date) -> Fix` is a pure function of the routine, the route book and the
time. All randomness comes from a SplitMix64 generator seeded with
`(routine.seed, day number, purpose, index)`. Consequences:

- After a restart the position continues as if nothing happened.
- A day can be previewed in advance and replayed in tests.
- Two launches never disagree about where the person is.

### 5.2 Day plan

For a given local day the planner produces alternating segments:

- `stay(place, from, to)`
- `travel(trip, depart, arrive)`

For each block that is not skipped: choose the destination; depart at
`startMinute ± jitter`, but not before a minimum stay of 5 minutes at the current place;
build the trip; arrive after the trip's duration. A block is dropped when there would
not be time left to stay five minutes and still get home before the day ends.

**The vehicle stays where it was parked.** A day starts with the vehicle at home. After
walking away from it, the person walks short trips as usual, but a trip beyond walking
distance first leads back to the vehicle (a walk, one and a half to three minutes there,
then the ride). A motorbike never appears where it was not left.

### 5.3 Trips

- **Path** — the cached road route between the two places (§6), with the place
  coordinates as first and last point. Without a cached route the path is a straight
  line and the UI says routes are missing.
- **Mode** — walking when the straight-line distance is at most `walkUpToMeters`,
  otherwise the routine's vehicle.
- **Speed** — a per-trip cruise speed drawn from the mode's range:

  | Mode | Cruise speed | Notes |
  | --- | --- | --- |
  | walk | 1.1–1.45 m/s | |
  | motorbike | 5.0–8.0 m/s (18–29 km/h) | city traffic |
  | car | 4.0–7.0 m/s (14–25 km/h) | city traffic |

- **Turns** — within 12 m of a vertex that turns more than 45° the speed is halved.
- **Stops** — vehicles stop at seeded points, on average one per 350 m, for 6–50 s
  (traffic lights, crossings). Walkers stop one per 500 m for 4–25 s.

A trip is compiled once into a list of legs (length, speed) and pauses, so position at
any time is a lookup and the duration is exact.

### 5.4 Noise

Real receivers never report a fixed point. Noise is a smooth function of time (value
noise with smoothstep interpolation between seeded knots), so it never jumps.

| State | Component | Amplitude | Period |
| --- | --- | --- | --- |
| staying | spot inside the place | up to 60 % of the radius | new spot every 10–40 min (fixed per place), 30 s glide |
| staying | receiver jitter | ±3 m | 40 s |
| staying | drift (setting, 0–50 m, default 30 m) | within the set distance of the spot | 240 s, fades over 60 s next to a journey |
| moving | lateral and along-track jitter | ±2.5 m | 8 s |

The drift imitates an indoor receiver and may leave the place's radius. It moves the reported
point only: the simulation channel takes latitude and longitude and nothing else, so the
accuracy circle Find My draws cannot be set. There is no drift on the road.

### 5.4a Manual mode

The main screen switches between **Autopilot** (the routine above) and **Manual**. In manual
mode the owner sets the location, from the list of places or by choosing a point on the map,
and the loop holds it with the staying jitter and drift until another is chosen. Choosing a
new location while the loop runs moves the position there at once: a jump, which the owner
asked for. The mode and the chosen spot are kept across launches.

### 5.5 Output

```swift
struct Fix {
    var coordinate: Coordinate
    var isMoving: Bool
    var speed: Double                 // m/s, 0 while staying
    var placeID: String?              // while staying
    var destinationID: String?        // while moving
    var untilChange: TimeInterval     // seconds to the next segment boundary
}
```

## 6. Routes

Road geometry comes from MapKit directions on the device (`MKDirections`, walking or
automobile transport type). Motorbike trips use automobile routing.

- Routes are requested once for every ordered pair of places the blocks can produce and
  stored in the **route book** (`routes.json`, Application Support): a walking route for
  pairs up to twice the walking distance apart, a driving route for pairs beyond it. The
  sample routine (8 places) needs 82 routes, about two minutes to fetch.
- A stored route carries the coordinates it was made for; moving a place makes its
  routes count as missing.
- Requests are spaced to respect MapKit's rate limit and need Internet. After that the
  loop works offline.
- A stored route is simplified (points closer than 3 m merged) to keep the file small.

## 7. Session

### 7.1 States

`idle → connecting → running ⇄ reconnecting → idle | failed`

### 7.2 Connect sequence

1. Load the pairing file (Application Support, excluded from backup, readable after
   first unlock).
2. Start the local tunnel, or use another app's loopback VPN that already routes the
   peer address.
3. Open the RPPairing tunnel to `10.7.0.1`: last known port, then the default 49152,
   then ports found by Bonjour (`_remotepairing._tcp`).
4. Check the DDI; when missing, check Developer Mode, download the image (pinned commit,
   SHA-256 verified) and mount it.
5. Open the DVT location-simulation channel.

### 7.3 Send loop

```
loop:
    fix = persona.fix(at: now)
    send(fix.coordinate)             # reopens channel or tunnel when needed
    beat the tunnel extension
    sleep(min(interval(fix), fix.untilChange), with tolerance)
```

| State | Interval | Timer tolerance |
| --- | --- | --- |
| staying | 120 s (setting: 20–300 s) | one third |
| walking | 8 s | 2 s |
| vehicle | 4 s | 1 s |
| reconnecting | 3 s doubling to 60 s | one third |

A wide tolerance lets iOS coalesce the wakeup with others. The loop wakes early at a
segment boundary so a departure is never late by a whole staying interval.

### 7.4 Staying alive in the background

- `UIBackgroundModes: location` with a `CLLocationManager` at
  `kCLLocationAccuracyThreeKilometers`, `distanceFilter` 200 m,
  `pausesLocationUpdatesAutomatically = false`. This keeps the process running without
  playing audio. Because the system reports the simulated location, the manager is
  nearly silent while the simulation holds.
- The app asks to upgrade location access to "Always" and sets
  `showsBackgroundLocationIndicator = false`: iOS then shows no blue pill in the status bar.
  With "While Using" the pill cannot be hidden.
- No silent-audio keep-alive.

### 7.5 Watchdog

A fix farther than 200 m (beyond its own accuracy) from the last sent position means iOS
dropped the simulation. The session resends immediately, at most once every 3 s. While a
vehicle trip is in progress the threshold is 400 m to allow for the gap between sends.

### 7.6 Failure handling

| Event | Reaction |
| --- | --- |
| Send fails | Reopen the channel; if that fails, the whole tunnel; then resend. |
| Tunnel extension stops (other VPN selected, configuration removed) | State `reconnecting`; notify the user; do not take over another VPN without a tap. |
| Repeated failure | Back off to 60 s and keep trying; a local notification says the real location is visible. |
| App relaunched by the user | Resume the loop automatically if it was running when the app ended. |
| Pairing refused | State `failed` with instructions to create a new pairing file. |

There is no way to block the real location while disconnected. The app can only shorten
the gap and tell the user.

### Notifications when the loop ends

- **Connection lost** (the app is alive): after three failed attempts, or at once when the
  VPN is turned off, replaced by another VPN or its configuration is removed. Taken back
  when the loop reconnects.
- **App gone** (ended, crashed or suspended): the app cannot report its own end, so while
  the loop runs it keeps a local notification scheduled about 2.5 minutes after its next
  planned wakeup and moves it on at every wakeup. Stop removes it. When the app is gone the
  notification comes due by itself.

## 8. Battery budget

No figures were published by comparable tools, so these are targets to verify by
measurement (§10), not claims.

- Staying (most of the day): one send per 120 s, one coalesced timer, no GPS, no audio.
- The screen clock (dot, "sent ... ago") stops while the app is not in front.
- The waves of the location dot stop too. Their 30-per-second clock does not stop by
  itself in the background: measured on an iPhone 13 mini with the screen locked, it woke
  the app about 60 times a second (2 % of one core) against about 5 (0.1 %) without it.
- Moving: one send per 4–8 s for the length of the trip, typically under an hour a day.
- Target: under 3 % of battery per 24 h attributed to LocationLoop in Settings ▸ Battery
  on the test device.

Open experiment: hold the DVT channel inside the tunnel extension so the app need not
stay alive at all. Not part of version 0.1.

## 9. User interface

One screen with a map and three sheets.

- **Map** — places, today's planned path, the simulated position, a status pill
  (Idle, Connecting, At *place*, On the way to *place*, Reconnecting). While the loop
  is not sending, a small green dot marks where it would be. While the loop
  runs, a small red dot marks the last real location the app saw, with its time. iOS gives
  every app the simulated location then, so the dot does not follow the phone.
- **Start / Stop** — Stop clears the simulation and restores the real location.
- **Today** — the day plan as a timeline: stays and trips with times.
- **Places** — add by long-press on the map or by search; edit name, kind and radius.
- **Schedule** — blocks for weekdays and weekends; start time, jitter, candidates, skip
  chance; vehicle and bedtime.
- **Setup** — pairing file import and status, DDI status, route book status, send
  interval, log, import/export of the routine as JSON through the Files app. A **Debug**
  switch measures the battery cost: while the loop runs, about every 5 minutes it writes what
  the app and its tunnel used (processor time, wakeups, energy) and the battery level to
  `energy.csv` in the app's folder in Files. It can also keep the screen on.

## 10. Verification

Status on 2026-12-19: unit tests pass (21); the app builds for simulator and device; the
screens and the MapKit route fetch were checked in the simulator with the sample routine.
Nothing has run on a real iPhone yet, so connecting, holding the location and battery
use are unverified.

| Level | What | Where |
| --- | --- | --- |
| Unit | Planner, trips, noise, determinism, validation, packet reflection | `swift test` in `Packages/LoopCore` (macOS, Linux, CI) |
| Build | App and extension compile for device | CI / local |
| Device | Connect, hold with screen locked for 24 h, Wi-Fi → cellular handover, kill and relaunch, another VPN taking over | manual, on the owner's iPhone |
| Battery | 24 h with the loop on vs. off | manual |

Unit-test invariants:

- The same time and routine always give the same fix.
- Consecutive fixes one second apart are never farther apart than the fastest speed plus
  noise allows (no teleporting), across segment and day boundaries.
- Every day starts and ends within the home radius.
- While staying, the position stays within the place radius plus jitter.
- Trip duration equals the sum of its legs and pauses.

## 11. Prior art and licences

| Project | Licence | Used for |
| --- | --- | --- |
| [LocSim](https://github.com/Rockykln/locsim) | MIT | Device layer, tunnel extension, keep-alive, pairing script (adapted) |
| [StosVPN](https://github.com/SideStore/StosVPN) | MIT with attribution clause | Basis of the tunnel extension (via LocSim) |
| [idevice](https://github.com/jkcoxson/idevice) | MIT | RPPairing tunnel, DDI mount, DVT location simulation |
| [DeveloperDiskImage](https://github.com/doronz88/DeveloperDiskImage) | Apple software | Downloaded at runtime, not shipped |

LocationLoop itself is MIT.

## 12. Privacy and repository hygiene

- No server, no analytics, no account.
- The pairing file holds a private key for the device: stored outside Documents,
  excluded from backup, never logged.
- `.gitignore` covers pairing files, the user's routine, the route book, signing
  settings and the vendor mirror.
- The log never contains coordinates of the real location. The last real location shown on
  the map is kept in memory only.
- `energy.csv`, written only while Debug is on, holds no locations.

## 13. Out of scope for 0.1, candidates for later

- Pairing on the device itself (possible from iOS 27).
- Importing a Developer Disk Image from Xcode instead of the download.
- Holding the channel in the extension (§8).
- Live Activity and widgets.
- Several routines and switching between them by date.
