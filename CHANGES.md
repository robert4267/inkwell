# Changes since build 42

Found by trying every button on iPadOS 27 and by reading the code of every part. Everything here is covered by tests unless it is marked "only on the iPad".

## Crashes and things that did nothing
- View all pages: one likely cause of the crash is removed. The crash itself never happened in the simulator, so only the iPad can show whether it is gone.
- If the app crashes, it now leaves a report in the Files app under Inkwell, "Problem reports" (only on the iPad).
- Copied handwriting was pasted as a picture.
- A keyboard opened beside the More menu.
- The zoom window could open with a large empty area below it.

## Import and export
- PDFs open as notebooks that can be written on, also from other apps, with a password, and in the middle of an open notebook.
- Several files at once, and stopping halfway leaves nothing behind.
- Share a page or a notebook as PDF or as pictures.
- GoodNotes files: the import was reworked, but never tried with a real file.

## Pictures and stickers
- A picture always lands on the page it was meant for.
- Dragging a page onto the paper no longer writes strange text.
- The same sticker twice no longer covers itself.
- Pictures and text can be copied to other apps and shared.

## Scribble, lasso and eraser
- Scribbling erases text boxes, shapes and pictures as well as ink.
- Resting on the line of a loop selects what is inside.
- Undo still works after turning a page.

## Typing
- Checkboxes can be ticked in the text.
- Text that is too long for a page is refused instead of cut off.
- Pasted text goes to the caret.

## Pages
- Several pages can be moved, turned, copied and duplicated together.

## Saving
- Typing is kept when its window closes.
- A damaged list of pages is rebuilt, and pages missing from it are found again.
- No backup is started when the iPad is nearly full.

## Writing
- Ink beside the page is not kept.
- A resting hand does nothing beside the Pencil, also in the zoom window.

## Library
- Filters, a passcode question after a minute away, and a message when the iPad cannot ask for the passcode.
- Dropped files arrive together, and slow opening is shown.

## Not built yet
Scanning, search in notes, audio, scrolling through pages without turning them, handwriting to text, layers, sorting by type, and filling a shape while drawing it.
