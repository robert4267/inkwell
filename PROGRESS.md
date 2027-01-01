# Progress

Status: build 52 is ready for robert's test on the iPad. It repairs what was broken in build 42 on iPadOS 27 (see `CHANGES.md`) and adds PDF import and sharing. Build 24 is the checkpoint: tag `build-24`, never move or delete it. Do not start the next slice before their reply.
Latest green build: https://github.com/robert4267/inkwell/actions/runs/53128544385

Not covered by tests, needs the iPad: pen feel and latency, palm rejection, squeeze, double tap, barrel roll, hover, frame rate, pinch zoom feel, sharpness at 400%, drawing along the ruler, dragging the zoom frame and option bar, keyboard shortcuts, Split View and Stage Manager.
Slice 5, only the iPad can show: the lock prompt, the folder and file pickers, the daily backup when leaving the app, dragging into folders, camera, a real GoodNotes file.
Known limits: The toolbar cannot move to the bottom. One page on screen at a time. Shapes, images and text always lie below ink. Images cannot have links. Imported templates are forgotten when the app quits. Scanning, search in notes and audio are not built.

Button tests (`Taps/`, workflow `taps.yml`): 22 groups press the running app on iPadOS 27.2. On build 52: 234 passed, 10 failed, 8 of those passed when repeated. Left: `testAddFromThePanel` (the test tool stops answering after long presses, the app is idle) and `testFourFingerDisplays` (misses the cross of Apple's file picker). Not proven: the crash of "view all pages" that robert saw never happened in the simulator.

Build 24, after robert's comments on build 19: smoother motion everywhere, 63 more papers, remembered tools, and the small additions in `SPEC.md` ("Added after the GoodNotes comparison"). Only the iPad can tell how the motion feels. Also to check there: writing right after docking the page panel, rotation, catching a page turn with a finger, undo while typing lists, dragging quick colours, the camera.

- [x] Slice 0: setup, contracts, CI, empty app
- [x] Slice 1: ink engine
- [ ] Slice 2 (built, not yet accepted): zoom, templates, zoom window
- [ ] Slice 3 (built, not yet accepted): editor and rich tools
- [ ] Slice 4 (PDF import and export built, scanner missing): PDF and scanner
- [ ] Slice 5 (built, not yet accepted): library and storage
- [ ] Slice 6A: handwriting search
- [ ] Slice 6B: synced audio
- [ ] Deferred: whiteboard, text documents, study sets
