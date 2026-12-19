<p align="center"><img src="design/logo.svg" width="120" alt="LocationLoop logo"></p>

# LocationLoop

An iPhone app that replaces the location your own device reports, on the phone itself: no
jailbreak, no computer after setup. Two modes:

- **Manual** holds a location you set.
- **Autopilot** follows a daily routine you describe (home, work, cafés), moving along real
  streets at walking or motorbike speed.

<p align="center"><img src="docs/screenshot.png" width="300" alt="LocationLoop main screen with the sample routine around Kim Mã, Hanoi"></p>

Early version, run on one iPhone so far. Details are in [docs/SPEC.md](docs/SPEC.md).

## Disclaimer

Apple will not approve this app, so it is not on the App Store or TestFlight. **To run it
you need your own paid Apple Developer account** and you sign the app yourself; a free
Apple ID is not enough. Use it only on a device you own, at your own risk and within the
law. No warranty.

## Install

Needs a Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen), and an
iPhone on iOS 17.4 or newer with Developer Mode on, connected by USB.

```sh
git clone https://github.com/ptrinh/LocationLoop-iOS.git && cd LocationLoop-iOS
tools/fetch-vendor.sh
# The bundle identifier must be your own:
sed -i '' 's/uk\.trinh\.locationloop/com.example.locationloop/g' project.yml tools/make-pairing.sh
echo 'DEVELOPMENT_TEAM = YOURTEAMID' > Config/Local.xcconfig
xcodegen generate && open LocationLoop.xcodeproj
```

1. In Xcode, sign in with your developer account, choose your iPhone and press Run.
2. With the iPhone unlocked, run `tools/make-pairing.sh` and tap **Trust**. It copies a
   pairing file into the app; the file holds a private key, keep it off cloud storage.
   Run it again after an iOS update.
3. In the app, join Wi-Fi, choose **Manual** or **Autopilot**, and tap **Start**. Allow the
   VPN configuration, location access and notifications.
4. Tap **Stop** to get your real location back.

The [Releases](https://github.com/ptrinh/LocationLoop-iOS/releases) page has an unsigned
`.ipa` for people who sign apps with their own tools. It does not install as it is.

## Limits

- If the app is killed or another VPN takes over, the location may go back to the real
  one or stay on the simulated one. Open the app to fix either.
- Only the location changes. IP address, Wi-Fi, steps and your other devices do not.
- Wi-Fi is needed to connect; cellular is fine afterwards.
- Battery use is not measured yet.

## Credits and licence

Based on [LocSim](https://github.com/Rockykln/locsim) by rockykln, with the tunnel from
[StosVPN](https://github.com/SideStore/StosVPN) and the device protocol from
[idevice](https://github.com/jkcoxson/idevice). Notices are in [NOTICE.md](NOTICE.md).

MIT, see [LICENSE](LICENSE). Not affiliated with Apple.
