# Xcode setup

1. Install a version of Xcode with the iOS SDK. Use Xcode 27.2 and its iOS simulator runtime to reproduce the current workflow. See [Apple’s requirements](https://developer.apple.com/support/xcode/).
2. Open `MathCLI.xcodeproj`. Choose **MathCLI** and a simulator. Use Run to launch or Test to run the unit and interface suites. The existing project already contains its Swift sources, resources and schemes.
3. Select **iPhone Duo** to exercise the outside screen. Use [Device Hub](https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub) to change poses. Try a tablet window at several sizes.
4. For local purchase testing, select the **MathCLI** scheme and check **Run → Options → StoreKit Configuration**. The fixture is `MathCLI/Resources/MathCLI.storekit`. Do not enable the fixture in a sandbox distribution scheme.
5. For a physical device, select the appropriate development team and provisioning for the real bundle ID. Device signing is independent of the unsigned CI build.

If the command line selects the standalone tools, set `DEVELOPER_DIR` to the installed Xcode app’s `Contents/Developer` directory for the shell session. Check `xcodebuild -version` and `xcrun simctl list devices available`.

[Commands and tests](DEVELOPMENT_WORKFLOW.md) · [Architecture](PROJECT_SUMMARY.md) · [Release checklist](IMPLEMENTATION_ROADMAP.md)
