# Setup
1. Install Xcode from the App Store, open it once, accept the license.
2. `brew install xcodegen`
3. `cd DrowsyGuard && xcodegen` then `open DrowsyGuard.xcodeproj`
4. Set `bundleIdPrefix` in project.yml to something unique (e.g. com.yourname).
5. In Xcode, both targets > Signing & Capabilities > Team = your Apple ID. Run on your iPhone (Developer Mode on).
6. On the phone: Control Center > edit > Add a Control > "Stay alert".
