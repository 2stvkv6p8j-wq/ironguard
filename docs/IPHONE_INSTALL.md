# Installing IronGuard on your iPhone

This guide takes you from the source code to IronGuard running on your own iPhone 17. You need a Mac. Xcode does not run on Windows.

> GitHub Actions compiles this project unsigned with Xcode 26.6 on every push, so it should build as it is. What hasn't been tested is signing with your team and running on a real iPhone (see TEST_REPORT.md).

## 1. What you need

| Item | Why | Cost |
|---|---|---|
| A Mac with **Xcode 26 or later** (Xcode 27 recommended) | Building iOS apps | free |
| **Apple Developer Program** membership | Free "Personal Team" accounts **cannot** use the Network Extension or Family Controls capabilities, and their profiles expire after 7 days ([Apple: compare memberships](https://developer.apple.com/support/compare-memberships), [Apple DTS on Personal Team limits](https://developer.apple.com/forums/thread/746373)) | €99 per year (paid by you directly to Apple, and only if you decide to) |
| iPhone on **iOS 26 or later** with Developer Mode on | `NEURLFilterManager` requires iOS 26 | |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | Generates the `.xcodeproj` from `project.yml` | free (`brew install xcodegen`) |

IronGuard never asks for your Apple Account password, signing keys or Screen Time passcode. You sign in to Xcode yourself.

## 2. Configure signing (only public values)

```sh
cd ios/IronGuardApp
cp Config/Signing.example.xcconfig Config/Signing.xcconfig     # git-ignored
```

Edit `Config/Signing.xcconfig`:

- `DEVELOPMENT_TEAM`: your 10-character Team ID. Find it in Xcode under Settings › Accounts, or on developer.apple.com › Membership.
- `IG_BUNDLE_PREFIX`: a reverse-DNS prefix you own, for example `lv.yourname`.
- `IG_API_BASE_URL`: your control-plane URL from DEPLOYMENT.md. Write `https:/$()/api.example.org`, because xcconfig treats `//` as a comment. Leave it empty to explore the app offline; the LOCK button then explains that locks need the server.
- `IG_POLICY_KEY_*` and `IG_SERVER_KEY_*`: the **public** keys printed during deployment.
- `IG_PIR_*`: your PIR service, once deployed. Until then the URL-filter layer shows "not deployed".

## 3. Generate and open the project

```sh
xcodegen generate
open IronGuard.xcodeproj
```

In Xcode, select the **IronGuard** scheme and your iPhone. Then open each target's **Signing & Capabilities** tab and make sure that Automatic signing has created the App Group (`group.<prefix>.ironguard`), the iCloud container, the Keychain group, and the Family Controls and Network Extension capabilities.

**Check the URL-filter extension.** It is an ExtensionKit extension (`EXExtensionPointIdentifier` `com.apple.networkextension.url-filter-control`). In a scratch project, use File › New › Target › *URL Filter Control Provider* once and compare the generated Info.plist with ours.

## 4. Build and run

Press **Run** (⌘R). On first launch, onboarding takes you through seven short steps:

1. Ferro says hello.
2. *Honest walls*: what IronGuard can and cannot guarantee.
3. *Your count*: choose when your gambling-free time starts.
4. Screen Time permission. iOS shows its own prompt, and you approve it on the phone. IronGuard never sees your passcode.
5. *Network walls*: how encrypted DNS and the URL filter work.
6. Your recovery code. Write it down or save it to a password manager; you can't continue until you confirm you saved it.
7. Done.

Choosing gambling apps (Apple's private picker), enabling DNS and enabling the Safari blocker happen later, when you first press **LOCK**. iOS asks you to approve each one in Settings:

- DNS: **Settings › General › VPN & Device Management › DNS**
- Safari blocker: **Settings › Apps › Safari › Extensions**

## 5. First checks

- Open **Protect › Protection Lab** and run the tests. They use synthetic `ironguard-test` domains only, so they don't need a real gambling site.
- Open **Settings › Continuity**. It shows the profile expiry date, the last backup, and whether iCloud backup is on.

## 6. Every year (or every 7 days without a paid account)

Development profiles expire. IronGuard warns you 14, 7, 3 and 1 days and 6 hours before expiry. To renew, open the project in Xcode and press Run again. Your data and lock deadline are kept. For what happens to protection if you miss the date, see PROTECTION_CONTINUITY.md. The renewal tutorial is in **Settings › Continuity › How to renew**.

## 7. Distributing to others

TestFlight and the App Store need Apple's approval of the **Family Controls (Distribution)** entitlement ([request form](https://developer.apple.com/contact/request/family-controls-distribution)), as described in ENTITLEMENTS.md. Developers report waits of weeks ([forum](https://developer.apple.com/forums/thread/809190)).
