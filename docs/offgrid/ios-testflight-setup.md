# Offgrid on iPhone: from Apple account to TestFlight

You don't need a Mac. GitHub's Mac build machines sign and upload the app, using an App Store Connect API key.

## 1. Apple Developer Program ($99/year)
Enroll at https://developer.apple.com/programs/enroll/
- **As Nudgeworks (organization):** needs a free D-U-N-S number first. "Nudgeworks" is shown as the seller.
- **As an individual:** faster, but your own name is shown as the seller.

## 2. Create the app record
App Store Connect → **Apps → ＋ → New App**
- Platform: iOS · Name: `Offgrid: Chat Without Internet` · Language: English
- **Bundle ID:** `com.nudgeworks.offgrid`. If it isn't in the list yet, register it at developer.apple.com → Certificates, IDs & Profiles → Identifiers → ＋ (App IDs). Also register `com.nudgeworks.offgrid.ShareExtension`, and the App Group `group.com.nudgeworks.offgrid`.
- SKU: `offgrid-ios-1`

## 3. Create an App Store Connect API key
App Store Connect → **Users and Access → Integrations → App Store Connect API → ＋**
- Name: `GitHub Offgrid` · Access: **App Manager**
- Download the **.p8** file (Apple only lets you download it once). Note the **Key ID** and the **Issuer ID** shown at the top of the page.
- Your **Team ID** is at developer.apple.com → Account → Membership details.

## 4. Add 4 GitHub secrets
https://github.com/pashafsk/localsend/settings/secrets/actions/new

| Name | Value |
|---|---|
| `APPLE_TEAM_ID` | Team ID (10 characters) |
| `ASC_KEY_ID` | Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8_BASE64` | the .p8 file as text. PowerShell: `[Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path .\AuthKey_XXXX.p8))) \| Set-Clipboard` |

## 5. Upload to TestFlight
GitHub → **Actions → "Offgrid iOS → TestFlight" → Run workflow**. Because this workflow lives on the `family-chat` branch, the "Run workflow" button may not appear; if not, ask Claude to start it.
About 20–30 minutes later, the build shows up in App Store Connect → **TestFlight**. Add yourself as an internal tester and install with the TestFlight app on your iPhone.

This workflow was written before the Apple account existed, so its first run may need a small fix. Send Claude the error if it fails.

## 6. Ask Apple for the multicast permission (recommended)
iPhones need Apple's approval to send the local-network broadcast that Offgrid uses to find nearby devices.
Request it at https://developer.apple.com/contact/request/networking-multicast. Describe it as: *"Offgrid is a local-network messenger. It sends small UDP broadcast/multicast announcements on the local Wi-Fi so devices running Offgrid can find each other without the internet."*
Until it's approved, iPhones still find others by scanning the network directly and by "Connect by IP address".

## 7. Submit for review
Follow `app-store-listing.md`: text, screenshots, privacy, review notes and demo video.

## Limits on iPhone, so nobody is surprised
- iPhones **receive while Offgrid is open**. Messages sent while it was closed arrive when it's opened. The app says this on iPhone, and the store description says it too.
- An iPhone **can't host a hotspot without a cellular plan**. Use an Android phone or a router as the network.
- Later, for business customers: Apple's **Local Push Connectivity** (also requested from Apple) allows background messages on specific Wi-Fi networks without the internet.
