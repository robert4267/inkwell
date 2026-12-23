# Installing Inkwell on the iPad

You need the iPad, a USB cable, this Windows PC and an Apple ID.

The free signature lasts 7 days, so repeat "Installing a build" for every new build and at least once a week.

## One-time setup
1. On the PC, install iTunes and iloader. In PowerShell:
   `winget install Apple.iTunes`, `winget install Apple.AppleMobileDeviceSupport`, `winget install nabdev.iloader`.
   The second one is the driver that talks to the iPad; the winget iTunes package leaves it out.
2. Connect the iPad, unlock it and tap Trust.
3. In iloader, sign in with your Apple ID.

## Installing a build
1. Download `Inkwell-unsigned` from the GitHub Actions run and unzip it.
2. Connect and unlock the iPad. In iloader, import `Inkwell-unsigned.ipa`.
3. First time only, on the iPad: Settings > General > VPN & Device Management, trust your Apple ID.
   Then turn on Settings > Privacy & Security > Developer Mode and restart. Both settings appear only after an app is installed.

Install new builds over the old one. Deleting the app deletes its notes.
If the 7 days run out, the app will not open, but your notes stay on the iPad. Install again to continue.

## Without the cable
SideStore can refresh apps on the iPad itself, but it needs the LocalDevVPN app, which was missing from the
App Store when checked on 2026-12-23. Until it returns, use the cable.
https://docs.sidestore.io
