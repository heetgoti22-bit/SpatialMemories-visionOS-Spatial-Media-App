# TestFlight

These steps need your Apple Developer account.

1. In Xcode, select the SpatialMemories target > Signing & Capabilities and choose your team.
2. Create the app in App Store Connect with the bundle ID `com.heetgoti.SpatialMemories`.
3. Choose Any visionOS Device, then Product > Archive > Distribute App > TestFlight.
4. Raise the build number (`CURRENT_PROJECT_VERSION`) for every upload.
5. External testers need a Beta App Review and a privacy policy URL. [PRIVACY.md](../PRIVACY.md) can be that page.
6. Log each problem as a GitHub issue with the build that fixed it.
