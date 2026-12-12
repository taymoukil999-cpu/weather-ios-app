# Weather for iOS

A SwiftUI weather app for iOS 15 and later. It shows current conditions, an
hourly forecast, and a 7-day forecast using the free Open-Meteo API. Location
is optional; you can search for a city instead.

## Sileo repository

This project publishes a rootless jailbreak `.deb` app package and a Sileo
repository. On a jailbroken iOS 15 or 16 device, add this source in Sileo:

```text
https://taymoukil999-cpu.github.io/weather-ios-app/
```

Push a version tag such as `v1.0.0` to build the package, publish it as a
GitHub Release asset, and deploy the repository metadata to GitHub Pages:

```sh
git tag v1.0.0
git push origin v1.0.0
```

The first tagged build may require GitHub Pages to be enabled with **GitHub
Actions** as its deployment source in the repository's Pages settings.

The Sileo package is for **rootless** jailbreaks such as Dopamine or Serotonin;
it installs the app under `/var/jb/Applications` and registers it with
`uicache`. Sileo requires a jailbroken device and installs `.deb` packages,
not ordinary `.ipa` files.

## Build locally on macOS

Install Xcode and XcodeGen, then run:

```sh
brew install xcodegen dpkg ldid
xcodegen generate
xcodebuild -project Weather.xcodeproj -scheme Weather \
  -configuration Release -sdk iphoneos \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO
```

Weather and geocoding data are provided by Open-Meteo without an API key.
