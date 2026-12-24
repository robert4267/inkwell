# Inkwell spec

A private, personal note-taking app for iPad Air (M3) and Apple Pencil Pro. Layout and workflow
follow GoodNotes 2026 as shown in the two reference videos. All artwork, templates and stickers are our own.

`[Sn]` is the slice that delivers the item. Detailed observations live in the untracked `docs/reference/video_notes.md`.

## Decisions from robert (2026-12-23)
- The videos are the visual reference. No separate screenshots will be supplied.
- Pen feel is the top priority: as smooth as possible, like paper, comparable to GoodNotes.
- Highlighter sits behind ink and PDF text.
- Include the extra features seen in the videos (marked + below).
- Skip AI, live collaboration, sharing links and the marketplace.
- Whiteboard, Text Doc and Study Set wait until the main app works.
- Backups go to iPad storage through the Files app. No iCloud sync.
- Notes can be exported and imported. PDF is the dependable route. Editable `.goodnotes` import is best effort, because the format is undocumented.
- Target device runs iPadOS 27.3.1. Minimum version stays iPadOS 18.

## Pen feel targets [S1]
- Every coalesced sample is used; force and angle corrections are applied when they arrive.
- Predicted samples are drawn but never saved.
- No visible seams, gaps or dark overlaps, at any zoom.
- Ink encoding never waits for tile or PDF work.
- Final tuning comes from robert's on-device feedback. Videos cannot establish feel.

## Library [S5]
- Hideable left sidebar: Documents, Search, Favorites, Trash, Settings.
- Header with title, filter, blue "+ New" button, grid/list toggle and sort (date, last edited, name, type).
- Grid: cover, name with chevron menu, date, red favourite star. List: thumbnail, name, date, chevron, star.
- Folders nest and have a colour and icon.
- New menu: Notebook, Import, Quick Record+, QuickNote, Scan Documents, Image, Take Photo, Folder.
- Item menu: rename, duplicate, move, open in new window, export, lock+, move to trash. Multi-select.
- New Notebook sheet: cover and paper preview, name, cover toggle, size, colour, templates.

- Clickable preview: `docs/ui_library.html`. Build order (robert, 2026-12-24): library and saving come before PDF.
- The library lives in Application Support, out of sight of the Files app, so nothing there can be deleted by accident. Backups are visible.
- Trash keeps everything until it is emptied. Deleted pages stay with their notebook and can be recovered.
- Lock asks for Touch ID, Face ID or the passcode. It hides a notebook inside the app and does not encrypt files.
- Backup: one file with everything, on demand; a daily one that keeps the last five; also copied to a folder picked once in Files, which survives deleting the app. Restoring adds, it never replaces.
- `.goodnotes` import is best effort and lists what it could not read.

## Editor chrome [S3]
- Row 1, dark blue: home and document tabs with title chevron and close.
- Row 2, blue. Left: page panel, search, read-only. Centre: lasso, pen, eraser, text, elements, shapes, image, sticky note+, laser, accessories. Right: add page, share, more.
- The active tool is a white rounded tile with a dark icon.
- A floating pill under the toolbar holds the active tool's options. Undo and redo sit in their own pill.
- Pen pill: fountain/ball/brush, pencil, highlighter, tape, freehand shape, then 3 thickness presets, then colour dots with "+".
- Toolbar customisation+: hide, reorder, move to bottom.
- Page panel: Pages, Outline+ and Audio tabs, with bookmarks+ filter; docked or floating.
- Split view keeps a separate tool per window.

## Tools
- Fountain, ball and brush pens [S1]: tip sharpness, pressure sensitivity, tip flatness, stabilisation, react to pen rotation, adjust thickness by speed. 0.1 to 2 mm. Solid, dashed, dotted+.
- Pencil [S1]: textured, darkens with pressure, tilt shading.
- Highlighter [S1]: under ink on light and dark paper, straight-line option [S3].
- Eraser [S1]: precision, standard, stroke; three sizes; highlighter only; tape only [S3]; auto-deselect; clear page.
- Pencil Pro [S1]: double tap toggles eraser, squeeze opens a radial palette, hover preview, barrel roll.
- Touch [S1]: two-finger tap undoes, three-finger tap redoes.
- Draw and hold [S3]: snaps to line, arrow, polygon, circle, ellipse; optional fill and snapping to other shapes.
- Scribble to erase+ and circle to lasso+ [S3].
- Lasso [S3]: freehand or rectangle, type filters, move, resize, rotate, recolour, cut, copy, duplicate, delete, front/back, add to elements. Convert to text [S6A].
- Tape [S3]: tap to hide or reveal, colours and patterns.
- Shapes [S3]: rectangle, circle, triangle, diamond, straight and curved connectors that snap+, text inside+.
- Text [S3]: styled boxes, full-width page typing+, links to pages and sites+.
- Images [S3]: resize, rotate, rectangle and freehand crop. Elements: own sticker collections.
- Sticky notes+ [S3]: typed or handwritten, ink moves with the note, collapsible.
- Laser [S3]: dot and fading line. Ruler [S3]: rotate, set angle, cm or inch. Timer+ [S3].
- Zoom window [S2]: docked magnifier with an auto-advance zone.
- Colour popover [S3]: presets, custom wheel and hex, history, eyedropper.

## Pages and templates [S2]
- Sizes: Standard, A3 to A7, Letter, Tabloid, custom; portrait and landscape.
- Paper: blank, dotted, squared, ruled narrow, ruled wide, Cornell, music, planners; white, cream, dark, custom colours.
- Vertical or horizontal scrolling. Pulling past the last page adds one. Zoom to 400% and beyond.

## Added after the GoodNotes comparison (robert, 2026-12-24: "add all 10")
- Next build: hold a finger on the page to paste; page number that fades after a turn; thickness in the squeeze palette; reveal, hide or remove all tape; camera in the image tool; lists and mixed styles inside a text box; switch for auto-advance in the zoom window; reorder quick colours.
- With saving [S5]: rotate pages, select several, copy or move them to another notebook; recover a deleted page.
- Still owed from S3: toolbar at the bottom, fill and snapping for draw and hold, tape patterns, dragging a selection to another page.
- At the end, if wanted: layers, editing handwriting after writing.

## Later slices
- PDF [S4]: import, annotate, links, text selection, scanner, vector and flattened export, print.
- Storage [S5]: crash-safe files, Files app access, backup and restore.
- Search [S6A]: handwriting, typed and PDF text, on device.
- Audio [S6B]: recording, playback that highlights strokes, tap a stroke to jump to its audio, on-device transcript+.
