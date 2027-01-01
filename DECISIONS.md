# Decisions and lessons

## Slice 0
- CI uses `macos-15` with Xcode 16.4 (iOS 18.5 SDK). Apps built with it keep the classic control look, which matches the reference videos better than the newer glass style. Move to a newer image when GitHub retires this one.
- Tests and the device build are separate parallel jobs, so each run finishes sooner.
- There is no Swift compiler on the Windows host. CI is the only proof that code compiles.
- Commits use a GitHub no-reply address because the repository is public. `docs/reference/` stays untracked.
- Persisted raw values and page-file tags are frozen by a test.

## Slice 1
- No Metal type is Sendable in the iOS 18.5 SDK, and CAMetalLayer's conformance is marked unavailable. Every Metal object lives inside the render actor.
- The CI simulator GPU is apple2 only: framebuffer fetch fails to compile there. The renderer avoids it so tests run the same path as the iPad.
- Overlaps within a stroke use max-blended coverage in an atlas instead of a stencil buffer. A stencil decides per whole pixel and would lose antialiasing.
- Closures passed to Metal completion handlers must be marked `@Sendable`. Metal's headers do not say so, so Swift 6 ties the closure to the actor and traps when Metal calls it on its own thread. It compiles without a warning.
- `defer` inside a closure that uses `$0` does not compile. Name the parameter.
- A test run that dies before starting is an app launch crash. The stack is in the `test-results` artifact as a compressed crash report.
- Every build uploads `previews`: sample pages drawn with the real pens, and a screenshot of the running app. Look at them before asking for an install.
- A fresh runner can report no simulators for a while. The workflow boots one with retries before testing.
- The layer keeps three drawables. With two, the iPad drew at about 30 fps. With three it reaches 60 (measured on the iPad). The performance display also shows when Low Power Mode is on.

## Slices 2 and 3
- Hierarchical label colours on a material can turn invisible through vibrancy. The editor uses `ChromeColor.ink` and `.quiet` instead.
- Text views need `layoutManager.usesFontLeading = false` to wrap and sit like the text drawn on the page. Typing on ruled paper sets `TextStyle.lineHeight`.
- A layout must not derive its size from the proposed height alone. SwiftUI proposes the result again, which shrank the zoom window twice. The available height is passed in.
- Ink on a sticky note moves into the note when it collapses and back when it opens, so nothing is left on the page.
- The test job fails on any compiler warning. Debug builds take a screenshot per `-demo` state. Look at each one, because several layout faults passed all tests.

## Motion round and additions (after build 19)
- All SwiftUI motion uses the curves in `Motion.swift`, and Reduce Motion is handled there. Views that follow the camera never animate implicitly.
- The canvas is never resized frame by frame. When the page panel docks, the canvas slides and is resized once while the panel covers the edge.
- One transform per display refresh while the page moves. Scroll callbacks used to start a frame each, which filled the drawable queue.
- `CALayer.contentsGravity` names the top as maximum Y. Use the view's `contentMode` instead.
- Tool settings are saved as one JSON value and read field by field, so a new setting never resets the others. Decoders of anything already saved need defaults for new keys (`TextBox.spans` would have emptied the sticker library).
- List markers are plain text. Hanging indents are measured from the marker, the same way for drawing and for the text view.

## Slice 5 (library and saving)
- Files are the truth. The SQLite index is rebuilt from them whenever it is missing or old. Every stroke goes to a small log per page at once, and the page file is replaced as a whole now and then (temporary file, sync, check, rename).
- A log names the revision of the page file it belongs to, so an old log is never played onto a newer page.
- Reading a page is what finds out that its file is damaged. Check `document.unreadable` after `content(of:)`, not before, or a blank page can overwrite the damaged file.
- The library lies in Application Support, where the Files app cannot delete it. Only backups are visible. The lock hides notebooks inside the app and encrypts nothing.
- `.goodnotes` import follows descriptions by other projects and has never seen a file of robert's. Pen widths, moved strokes, turned pages and cropped pictures are the uncertain parts.
- Left out: MultipeerConnectivity (optional in the brief, backups cover it) and saving in the background longer than iPadOS allows.
- Buttons in a navigation bar with a dark background keep the accent tint. Set the tint, `toolbarColorScheme` alone does not change it.

## Button tests (after build 31)
- `taps.yml` cancels a running run of the same branch. Use one branch per run.
- Covered screens stay in the accessibility tree, so one label can match several buttons. Choose by place on screen, not by order.
- `isHittable` can be wrong after turning the iPad. Press for real and check what the app did.
- A Button inside some popovers took no taps. `onTapGesture` with accessibility traits, or `contentShape` on the label, fixed it.
- Changing the appearance during a UI test had no effect, neither from the test nor with `simctl`.

## Round after build 42 (real iPadOS 27)
- Tests passed on iPadOS 18 in Debug while the iPad was broken. `taps.yml` now runs a Release-like build on iPadOS 27.
- SwiftUI on iPadOS 27 may call closures of `ForEach`, `onGeometryChange` and `transaction` off the main thread. They are `@Sendable`, and the views made in them have a `nonisolated init`.
- Nothing that measures its place in the window may sit inside a view that slides in. The zoom window counted its own way up as covered space.
- `UIPasteboard.changeCount` can move on without a new copy. A private type on the pasteboard marks Inkwell's own copies.
- A view that is first responder for key commands brings up the on-screen keyboard beside menus. `PageKeyView` takes the focus only while `GCKeyboard` reports a real one.
- On iPadOS 27 the pinch of XCUITest starts with the fingers 6 points apart. Use a large scale, or the page does not zoom.
- The failure picture of a UI test is taken at its end, not at the failed line.
- Slow test Macs make drags and queries time out. Repeat a failed test alone before looking for a bug.
