# Privacy policy

LocationLoop, published by SenPrints Pte Ltd. Last changed: 1 January 2027.

**LocationLoop collects no data.** There is no account, no analytics, no advertising and no
server of ours. Everything below stays on your iPhone unless you export it yourself.

## What the app uses, and where it stays

- **Location.** The app reads the location iOS reports, to show it on the map and to notice
  when iOS has reset the simulated location. It is compared and drawn, never stored, never
  logged and never sent anywhere. The last real location shown on the map is kept in memory
  only and is gone when the app closes.
- **Places and schedules.** The routine you describe is stored on the device. It leaves the
  device only when you export it as a file.
- **Pairing file.** It holds a private key for your iPhone. It is stored on the device,
  excluded from backups and never logged or sent.
- **Log and measurements.** The log in Setup holds no coordinates. `energy.csv`, written only
  while Debug is on, holds processor time, wakeups, energy and the battery level, and no
  locations. Both stay on the device unless you share them.

## Connections the app makes

- **The local VPN configuration** routes one private address (10.7.0.1) back to your own
  iPhone, so the app can reach the phone's developer services. No Internet traffic passes
  through it and nothing you do online is seen, stored or sent.
- **Apple Maps** (MapKit) draws the map, searches for places and computes street routes
  between the places of your routine. Those requests go to Apple under Apple's privacy
  policy and contain the places you search for or route between.
- **GitHub.** When your iPhone has no Developer Disk Image mounted, the app downloads one
  from `raw.githubusercontent.com` (repository doronz88/DeveloperDiskImage, a fixed version
  checked by SHA-256). GitHub sees your IP address, as any website does.
- **Your local network.** The app looks for the pairing service of your own iPhone by
  Bonjour. It can see that other devices on the network offer the same service, but it
  connects only to your own iPhone and keeps no names or addresses of the others.

## Children

The app is not directed at children and collects nothing from anyone.

## Changes and contact

Changes to this policy appear on this page. Questions: open an issue at
https://github.com/ptrinh/LocationLoop-iOS/issues
