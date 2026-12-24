# Progress

Status: Slices 2 and 3 are built together as build 19, waiting for robert's test on the iPad. Do not start the next slice before their reply.
Latest green build: https://github.com/robert4267/inkwell/actions/runs/51561372596 (312 tests)

Not covered by tests, needs the iPad: pen feel and latency, palm rejection, squeeze, double tap, barrel roll, hover, frame rate, pinch zoom feel, sharpness at 400%, drawing along the ruler, dragging the zoom frame and option bar, keyboard shortcuts, Split View and Stage Manager.
Known limits: nothing is saved yet (Slice 5). No camera for images. The toolbar cannot move to the bottom. One page on screen at a time. Shapes, images and text always lie below ink. Images cannot have links. The timer loses its time when closed. Imported templates are forgotten when the app quits. Search and share are disabled until their slices.

- [x] Slice 0: setup, contracts, CI, empty app
- [x] Slice 1: ink engine
- [ ] Slice 2 (built, not yet accepted): zoom, templates, zoom window
- [ ] Slice 3 (built, not yet accepted): editor and rich tools
- [ ] Slice 4: PDF and scanner
- [ ] Slice 5: library and storage
- [ ] Slice 6A: handwriting search
- [ ] Slice 6B: synced audio
- [ ] Deferred: whiteboard, text documents, study sets
