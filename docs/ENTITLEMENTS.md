# Entitlements and capabilities

All values are generated from `ios/IronGuardApp/project.yml`. `$(IG_BUNDLE_PREFIX)` comes from your `Signing.xcconfig`.

## Main app (`$(IG_BUNDLE_PREFIX).ironguard`)

| Entitlement | Value | Why | Approval needed |
|---|---|---|---|
| `com.apple.developer.family-controls` | `true` | Screen Time authorization (`.individual`), ManagedSettings shields, DeviceActivity | Development: available to paid teams. **Distribution (TestFlight or App Store): request it from Apple** ([form](https://developer.apple.com/contact/request/family-controls-distribution)). Developers report that the approval covers the whole team but that extensions may need checking ([forum](https://developer.apple.com/forums/thread/828085)). |
| `com.apple.developer.networking.networkextension` | `dns-settings`, `url-filter-provider` | Encrypted DNS (`NEDNSSettingsManager`) and URL filter (`NEURLFilterManager`) | Paid team. The URL filter's **OHTTP relay** needs Apple onboarding before production ([Apple deployment guide](https://support.apple.com/guide/deployment/dep1129ff8d2/web)). |
| `com.apple.security.application-groups` | `group.$(IG_BUNDLE_PREFIX).ironguard` | Shared, non-secret files with the extensions | none |
| iCloud: `icloud-container-identifiers`, `ubiquity-container-identifiers`, `icloud-services` = CloudDocuments | `iCloud.$(IG_BUNDLE_PREFIX).ironguard` | Automatic encrypted backup to the app's iCloud Drive container | none |
| `com.apple.developer.ubiquity-kvstore-identifier` | team + bundle | Lock anchor in iCloud key-value storage, so a reinstall restores the original deadline | none |
| `keychain-access-groups` | `$(AppIdentifierPrefix)$(IG_BUNDLE_PREFIX).ironguard.shared` | Recovery code, lock anchors, device key reference | none |

Info.plist usage strings: photo library (goal pictures) and Face ID (journal and recovery code). Background modes: `fetch` and `processing`. BG task ids: `.health`, `.policy` and `.backup`. Live Activities are on. The app exports the `.igbackup` document type.

## Extensions

| Target | Bundle id suffix | Entitlements | Extension point |
|---|---|---|---|
| URLFilterControl | `.ironguard.urlfilter` | App Group, NE `url-filter-provider` | `com.apple.networkextension.url-filter-control`. **Check this against Xcode's template** (see IPHONE_INSTALL § 3). |
| ShieldConfiguration | `.ironguard.shieldconfig` | App Group, Family Controls | `com.apple.ManagedSettingsUI.shield-configuration-service` |
| ShieldAction | `.ironguard.shieldaction` | App Group, Family Controls | `com.apple.ManagedSettings.shield-action-service` |
| ActivityMonitor | `.ironguard.monitor` | App Group, Family Controls | `com.apple.deviceactivity.monitor-extension` |
| SafariBlocker | `.ironguard.safari` | App Group | `com.apple.Safari.content-blocker` |
| IronGuardWidgets | `.ironguard.widgets` | App Group | `com.apple.widgetkit-extension` |

## Deliberately not used

- MDM, supervision, configuration-profile management of the device. Only the user's optional DNS profile, which they install themselves.
- Packet tunnel or VPN, TLS interception, custom root certificates.
- Private APIs and private entitlements.
- `com.apple.developer.family-controls` with `.child` authorization. IronGuard is for adults restricting themselves, and guardian mode is a consent-based server feature, not Family Sharing control.

## PIR configuration (URL filter)

`NEURLFilterManager.setConfiguration(pirServerURL:pirPrivacyPassIssuerURL:pirAuthenticationToken:controlProviderBundleIdentifier:)` reads its values from the Info keys `IGPIRServerURL`, `IGPIRIssuerURL` and `IGPIRToken` (set through `IG_PIR_*` in xcconfig). If they are empty, the layer reports "server not deployed". Apple's Info.plist-based `NSPIRConfiguration` is noted in `project.yml` for later OS versions but not used.
