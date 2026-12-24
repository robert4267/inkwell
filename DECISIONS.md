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
