# Progress

Status: build 24 is ready for robert's test on the iPad. It holds Slices 2 and 3, the motion round, 63 more papers and eight additions. Do not start the next slice before their reply.
Latest green build: https://github.com/robert4267/inkwell/actions/runs/51596540707 (359 tests)

Not covered by tests, needs the iPad: pen feel and latency, palm rejection, squeeze, double tap, barrel roll, hover, frame rate, pinch zoom feel, sharpness at 400%, drawing along the ruler, dragging the zoom frame and option bar, keyboard shortcuts, Split View and Stage Manager.
Known limits: nothing is saved yet (Slice 5). The toolbar cannot move to the bottom. One page on screen at a time. Shapes, images and text always lie below ink. Images cannot have links. The timer loses its time when closed. Imported templates are forgotten when the app quits. Search and share are disabled until their slices.

Build 24, after robert's comments on build 19: smoother motion everywhere, 63 more papers, remembered tools, and the small additions in `SPEC.md` ("Added after the GoodNotes comparison"). Only the iPad can tell how the motion feels. Also to check there: writing right after docking the page panel, rotation, catching a page turn with a finger, undo while typing lists, dragging quick colours, the camera.

- [x] Slice 0: setup, contracts, CI, empty app
- [x] Slice 1: ink engine
- [ ] Slice 2 (built, not yet accepted): zoom, templates, zoom window
- [ ] Slice 3 (built, not yet accepted): editor and rich tools
- [ ] Slice 4: PDF and scanner
- [ ] Slice 5: library and storage
- [ ] Slice 6A: handwriting search
- [ ] Slice 6B: synced audio
- [ ] Deferred: whiteboard, text documents, study sets
