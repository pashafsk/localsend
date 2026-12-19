# Offgrid: Apple App Store submission kit

Everything to paste into **App Store Connect**. Fields are listed in the order App Store Connect asks for them.

**Publisher:** Nudgeworks · **Bundle ID:** `com.nudgeworks.offgrid` · **Version:** 1.0.0 · **SKU:** `offgrid-ios-1`

---

## App Information

| Field | Value |
|---|---|
| Name (max 30) | `Offgrid: Chat Without Internet` |
| Subtitle (max 30) | `Private local Wi-Fi messaging` |
| Primary category | Social Networking |
| Secondary category | Utilities |
| Content rights | Does not contain, show or access third-party content |
| Copyright | `2026 Nudgeworks` |

## Pricing and Availability
Free. All countries (or start with your home market).

## Version information

**Promotional text (max 170):**
```
Chat, share photos and make groups with people nearby. No internet, SIM card, phone number or account needed. Just the same Wi-Fi, a hotspot or a router.
```

**Description:**
```
Offgrid lets people near each other chat without the internet.

Connect phones to the same Wi-Fi, a phone hotspot or a travel router, and you can message, share photos and make group chats. No mobile data, no SIM card, no phone number and no account. Messages travel directly between your devices and never go to a server.

MADE FOR
• Families: a simple, private chat for the whole household, including kids' devices with no phone plan.
• Camping, hiking and road trips: one phone runs a hotspot and everyone at camp can talk.
• Hotels, shops and restaurants: staff devices without service plans can still message each other.
• Job sites, warehouses and factories: team chat inside the building, with nothing going to the cloud.

FEATURES
• One-to-one and group chats
• Photos, read receipts and delete for everyone
• End-to-end encryption with safety numbers to verify contacts
• Profiles with name, photo and an "About" line
• "Start a network" guide with a Wi-Fi QR code
• Send files of any size to nearby devices

PRIVATE BY DESIGN
Offgrid has no servers and collects no data. Your messages, photos and profile stay on your devices and your local network.

GOOD TO KNOW ON IPHONE
iPhone delivers Offgrid messages while the app is open. Messages sent while it's closed arrive as soon as you open Offgrid.

Offgrid is based on the open-source LocalSend project (Apache License 2.0).
```

**Keywords (max 100, comma-separated, no spaces):**
```
offline,no internet,wifi,hotspot,local,chat,messenger,camping,family,walkie,team,encrypted,lan
```

**Support URL:** `https://github.com/pashafsk/localsend/blob/family-chat/docs/offgrid/support.md`
**Marketing URL (optional):** leave empty for now
**Privacy Policy URL:** `https://github.com/pashafsk/localsend/blob/family-chat/docs/offgrid/privacy-policy.md`

**What's new in this version:** `First release of Offgrid.`

## Screenshots
Upload from `docs/offgrid/screenshots/` (see the README there):
- **iPhone 6.9" display:** `app-store/iphone-6.9in/` (1320×2868). App Store Connect scales these down for smaller iPhones.
- **iPad 13" display:** `app-store/ipad-13in/` (2064×2752). Required because the app also runs on iPad.

Suggested order: Chats → Conversation → Group → Verify → Start a network → Profile.

## App Privacy ("nutrition label")
- Do you or your third-party partners collect data from this app? **No**. The result is **"Data Not Collected"**.
- Tracking: **No**.

Why this is accurate: Offgrid has no servers, analytics, ads or accounts. Messages, photos and profiles go device to device on the local network, end-to-end encrypted.

## Age rating questionnaire
Answer honestly. The relevant items:
- **User-generated content / messaging between users:** Yes (users can chat with people on the same network)
- **Unrestricted web access:** No
- Everything else (violence, gambling, mature themes and so on): **None**
Apple sets the rating from these answers.

## Export compliance (encryption)
Offgrid uses standard, published encryption (X25519, HKDF-SHA256, AES-256-GCM) for end-to-end encrypted messaging. In App Store Connect:
- "Does your app use encryption?" **Yes**
- Apple then asks whether it qualifies for an exemption. Encryption in mass-market consumer messaging apps that use standard algorithms is commonly treated as exempt under U.S. export rules (Category 5, Part 2), but **check Apple's questions and the BIS guidance yourself, or ask an adviser**. This is not legal advice.
- After you've confirmed the answer, set `ITSAppUsesNonExemptEncryption` in `app/ios/Runner/Info.plist` to match, so future uploads don't ask again.

## App Review notes (paste into "Notes")
```
Offgrid is a local-network messenger. It does not use the internet or any server, and needs no login.

HOW TO TEST (two devices needed):
1. Install Offgrid on two devices (iPhone, iPad, or one iPhone and one Android phone) and connect both to the SAME Wi-Fi network.
2. Open Offgrid on both and allow "Local Network" access when asked.
3. Enter any name on the welcome screen and tap Continue.
4. On one device, tap the + button. The other device appears under "People on this network". Tap it and send a message.
5. If the networks block discovery, open the ⋮ menu > Connection help on one device, read its IP address, and type it on the other device under "Connect by IP address".

NOTES
- Local Network permission is used only to find and message other Offgrid devices on the same network.
- On iPhone, messages are delivered while the app is open; messages sent while it was closed arrive when it is opened (this is stated in the app and the description).
- Messages are end-to-end encrypted (X25519 + AES-256-GCM). No data is collected.
- A demo video is attached showing two devices chatting.
```
Attach a 30–60 second screen recording of two devices chatting. It helps reviewers a lot.

## Before submitting, check
- [ ] Apple Developer Program membership active (Nudgeworks)
- [ ] App created in App Store Connect with bundle ID `com.nudgeworks.offgrid`
- [ ] Build uploaded through TestFlight (see `ios-testflight-setup.md`) and tested on a real iPhone
- [ ] Multicast networking entitlement requested from Apple (see `ios-testflight-setup.md`)
- [ ] Screenshots, privacy URL, support URL, review notes and demo video added
