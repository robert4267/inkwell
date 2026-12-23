# Progress

Status: Slice 1 is green (build 10, 71 tests). Waiting for the Apple Pencil test on the iPad.
Latest green build: https://github.com/robert4267/inkwell/actions/runs/51455169225

Not covered by tests, needs the iPad: pen feel and latency, palm rejection, squeeze, double tap, barrel roll, hover, frame rate.
Known limits: nothing is saved yet (Slice 5), no pinch zoom (Slice 2), dense pages can look slightly soft just above 100% or 200% (add 1.5x and 3x tiles in Slice 2).

- [x] Slice 0: setup, contracts, CI, empty app
- [ ] Slice 1: ink engine
- [ ] Slice 2: zoom, templates, zoom window
- [ ] Slice 3: editor and rich tools
- [ ] Slice 4: PDF and scanner
- [ ] Slice 5: library and storage
- [ ] Slice 6A: handwriting search
- [ ] Slice 6B: synced audio
- [ ] Deferred: whiteboard, text documents, study sets
