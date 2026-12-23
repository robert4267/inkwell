# Installing Inkwell on the iPad

You need the iPad, a USB cable, this Windows PC and an Apple ID. The cable is only for the first setup.

SideStore support for iPadOS 27.3.1 is not confirmed yet. Slice 0 is the test of that.

## One-time setup
1. On the PC, install iTunes from Apple, then iloader from https://iloader.app (its official site).
2. Connect the iPad, unlock it and tap Trust.
3. In iloader, sign in with your Apple ID and install SideStore (stable). It also places the pairing file.
   SideStore 0.6.4 and older cannot sign in, so use a newer version.
4. On the iPad, open Settings > General > VPN & Device Management and trust your Apple ID.
5. Turn on Settings > Privacy & Security > Developer Mode, then restart.
6. Install LocalDevVPN from the App Store and switch it on.
7. Open SideStore, sign in with the same Apple ID, go to My Apps and tap the "7 DAYS" counter to finish the setup.

Official guide, if anything looks different: https://docs.sidestore.io/docs/installation/install

## Installing a build
1. Open the GitHub Actions run link in Safari, signed in to GitHub.
2. Download the `Inkwell-unsigned` artifact and tap the zip in Files to unpack it.
3. With LocalDevVPN on, open SideStore > My Apps > + and choose `Inkwell-unsigned.ipa`.

Install new builds over the old one. Deleting the app deletes its notes.

## Every 7 days
A free Apple ID signature lasts 7 days. Before then, turn on LocalDevVPN and tap Refresh All in SideStore.
If it expires, the app will not open, but your notes stay on the iPad. Refresh it to continue.
