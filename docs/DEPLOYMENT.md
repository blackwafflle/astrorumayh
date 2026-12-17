# TestFlight & App Store

These are the steps. Nothing here has been carried out yet: no build has been signed, uploaded or
submitted.

## 0. Prerequisites

- An Apple Developer Program membership (organization account recommended for a navigation app)
  and a Mac with current Xcode.
- A unique bundle ID, for example `com.yourcompany.astrorumayh`, registered in Certificates,
  Identifiers & Profiles.
- Production endpoints. The community servers are for development only; see
  [`API_CONFIGURATION.md`](API_CONFIGURATION.md). Release builds log a fault and Settings shows a
  warning if they still point at them.
- The **CarPlay navigation entitlement**, if CarPlay is to ship in that build. See
  [`CARPLAY_ENTITLEMENT.md`](CARPLAY_ENTITLEMENT.md). Apple may take a long time to decide, and
  it may say no.

## 1. Configure signing

```sh
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig
# set RM_DEVELOPMENT_TEAM, RM_BUNDLE_ID and the RM_* production hosts/keys
xcodegen generate
```

`Config/Release.xcconfig` sets `RM_APP_ENVIRONMENT = production`, which turns simulated GPS off
in code no matter what the other settings say.

**Before the CarPlay entitlement is granted**, the provisioning profile cannot include
`com.apple.developer.carplay-maps`. For interim TestFlight builds, either:

- remove the key from `App/Resources/AstroRumayh.entitlements` on a release branch, or
- add a configuration whose `CODE_SIGN_ENTITLEMENTS` points at a copy without the key.

The CarPlay scene stays in the binary but iOS will not offer it to the car. Testers should be told
that CarPlay is not available in that build.

## 2. Version & build numbers

`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` are set in `project.yml`. Increase
`CURRENT_PROJECT_VERSION` for every upload. Run `xcodegen generate` again after editing.

## 3. Archive and upload

1. In Xcode, choose **Any iOS Device (arm64)** and the **AstroRumayh** scheme (Release).
2. Product → Archive → Distribute App → **App Store Connect** → Upload. Automatic signing is
   simplest. With manual signing, use an App Store profile that matches the entitlements.
3. Command-line alternative:
   ```sh
   xcodebuild -project AstroRumayh.xcodeproj -scheme AstroRumayh -configuration Release \
     -destination 'generic/platform=iOS' -archivePath build/AstroRumayh.xcarchive archive
   xcodebuild -exportArchive -archivePath build/AstroRumayh.xcarchive \
     -exportOptionsPlist ExportOptions.plist -exportPath build/export   # method: app-store-connect
   xcrun altool --upload-app ...   # or use Transporter.app
   ```

## 4. TestFlight

- **Internal testing** (team members): available as soon as processing finishes. No review needed.
- **External testing**: the first build of each version needs Beta App Review. Provide:
  - What to Test, in English and Arabic: route preview, start guidance, reroute, arrival,
    multi-stop, Arabic UI, night mode, and CarPlay if the build has it.
  - A note that the app needs real driving. Testers must only operate it when it is safe and legal
    to do so, and a passenger should handle the phone.
  - Contact details for the review team.
- Ask testers to report device model, iOS version, head unit or CarPlay vehicle, the route
  (start, destination, time) and a screen recording when it is safe to make one.

## 5. App Store checklist

**Metadata**
- [ ] App name and subtitle are original. Make no reference to Rockstar, GTA, "Grand Theft Auto",
      Vice City or Leonida, in keywords either (guideline 5.2.1 and trademark).
- [ ] Screenshots come from the real app (iPhone 6.9" and 6.5", plus CarPlay if shown) and use
      real OSM data. No game imagery.
- [ ] Description makes no claims about live traffic, speed cameras or speed limits. The app
      doesn't provide them.
- [ ] Category: Navigation. Age rating questionnaire completed.
- [ ] Arabic (ar) and English (en) localizations of name, subtitle, description and keywords.
- [ ] Support URL and Privacy Policy URL are live.
- [ ] Attribution: "Map data © OpenStreetMap contributors" in the app and in the description or
      credits. Add credits for the tile, routing and search providers as their terms require.

**Privacy**
- [ ] The App Privacy questionnaire matches `App/Resources/PrivacyInfo.xcprivacy`:
  - Precise location is used for app functionality and is not linked to identity or used for
    tracking.
  - The location is sent to the routing provider, and search sends a coarsened location.
  - Saved places and history stay on-device. History is off by default.
- [ ] If production providers keep request logs, say so in the privacy policy and give retention.
- [ ] No third-party analytics or advertising SDKs. Add none without updating both of the above.

**Permissions and background**
- [ ] `NSLocationWhenInUseUsageDescription` is present in en and ar.
- [ ] The `location` background mode is justified in review notes: the app uses it only during
      active guidance, and the blue indicator is visible.
- [ ] The `audio` background mode covers voice prompts during guidance, with other audio ducked.

**CarPlay** (only if entitled)
- [ ] The entitlement is in the profile, and the CarPlay scene has been exercised in the CarPlay
      Simulator and in at least one real vehicle or head unit.
- [ ] The guidelines are met: no games or distracting content in the car, templates used as
      intended, and the map layer has no keyboard or text entry.
- [ ] Review notes say how to reach the CarPlay UI (I/O → External Displays → CarPlay in the
      Simulator).

**Build**
- [ ] Release config, production endpoints, no Settings warning.
- [ ] Simulated GPS toggle not visible.
- [ ] Tested on the oldest supported iOS (17) and on the current one.
- [ ] Crash-free in TestFlight for at least one external round.

## 6. Review notes template

> AstroRumayh is a turn-by-turn navigation app using OpenStreetMap data. To test it without
> driving, open any destination (for example "Kingdom Centre") and tap Directions to see the route
> preview. Guidance needs real movement. Location is used only while the app is in use and during
> active guidance. The app is independent and contains no third-party game assets. The visual
> style is original.
