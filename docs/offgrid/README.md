# Offgrid: store submission folder

Everything needed to publish Offgrid (by Nudgeworks) on Google Play and the Apple App Store.

| File | What it's for |
|---|---|
| [play-store-listing.md](play-store-listing.md) | Google Play text, Data safety, content rating, foreground-service declaration |
| [app-store-listing.md](app-store-listing.md) | App Store Connect text, keywords, privacy label, age rating, export compliance, **review notes** |
| [ios-testflight-setup.md](ios-testflight-setup.md) | Apple account → API key → GitHub secrets → TestFlight, step by step |
| [privacy-policy.md](privacy-policy.md) | Privacy policy (use its GitHub link as the Privacy Policy URL in both stores) |
| [support.md](support.md) | Support page (use its GitHub link as the Support URL) |
| [screenshots/](screenshots/) | Store screenshots at the exact required sizes |
| `offgrid-icon-512.png`, `offgrid-feature-graphic-1024x500.png` | Google Play graphics |

**Links to paste into the stores**
- Privacy Policy URL: https://github.com/pashafsk/localsend/blob/family-chat/docs/offgrid/privacy-policy.md
- Support URL: https://github.com/pashafsk/localsend/blob/family-chat/docs/offgrid/support.md

**Builds**
- Android: GitHub Actions → "Release Offgrid (Play Store AAB)" makes the signed `.aab` on every push to `family-chat`.
- iPhone: "Offgrid iOS → TestFlight" (needs the Apple secrets; see the iOS guide).
