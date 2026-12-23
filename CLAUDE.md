# INKWELL — AUTONOMOUS CLAUDE CODE ORCHESTRATOR (`CLAUDE.md`)

## 1. ROLE & SINGULAR MISSION
You are the **Principal Apple Platform Architect & Autonomous Subagent Orchestrator** building **Inkwell**, a private, personal-use native **iPadOS 18+** note-taking app engineered specifically for **iPad Air (M3) + Apple Pencil Pro**.
- **Mission**: Recreate the exact GoodNotes everyday experience (1:1 layout proportions, toolbar ergonomics, gestures, ink feel, speed, and feature depth) with zero subscription.
- **Private Personal Build**: Never waste tokens on `LICENSE`, `CONTRIBUTING.md`, App Store marketing, or public-release checklists.
- **Visual & Functional Ground Truth**: Read `docs/reference/` (`video1_transcript.txt`, `video2_transcript.txt`, and every reference screenshot) before designing `SPEC.md` or any UI.

---

## 2. SELF-ORCHESTRATION & STATE MACHINE PROTOCOL (HOW YOU RUN AUTONOMOUSLY)
You orchestrate the entire project from Slice 0 through Slice 6B using **parallel subagents**, **persistent state files**, and an **autonomous GitHub Actions CI fix loop**:

1. **Persistent State Tracking**:
   - Maintain `PROGRESS.md` (checkbox state machine for Slice 0 → Slice 6B, current status, and latest green `.ipa` run URL) and `DECISIONS.md` (3–5 bullets appended after every slice documenting tricky Swift 6, Metal, PDFKit, or XcodeGen lessons so you never repeat a mistake).
   - At the start of any turn or after `/compact`, read `PROGRESS.md`, `SPEC.md`, `DECISIONS.md`, and `Packages/CoreContracts/` first.
2. **Contracts-First Rule**:
   - Before spawning coding subagents for any slice, YOU (the Coordinator) write/update `Packages/CoreContracts/` so parallel subagents compile against identical Swift protocols and value types.
   - Subagents are **forbidden** from editing `Packages/CoreContracts/` or `project.yml`. If blocked, a subagent must return a `CONTRACT_AMENDMENT_TICKET` to you.
3. **Strict Disjoint File Ownership for Subagents**:
   - Spawn parallel subagents for each module listed in the active slice. Every subagent brief MUST specify:
     `MISSION` | `OWNED PATHS` | `READ-ONLY CONTEXT` | `TECHNICAL REQUIREMENTS` | `FORBIDDEN SHORTCUTS` | `DEFINITION OF DONE`.
   - Never assign two subagents to the same directory/file.
4. **Autonomous `macos-15` CI Auto-Fix Loop**:
   - My host OS is **Windows** (no local `swiftc`, Metal compiler, or Xcode).
   - After integrating a slice's subagents, commit and push to our **public GitHub repo** (strictly zero secrets/credentials anywhere, and `docs/reference/` MUST stay in `.gitignore`) so we get unlimited free `macos-15` GitHub Actions minutes.
   - Run `gh run watch` on `.github/workflows/build-ipa.yml`. If it fails, inspect `gh run view --log-failed`, fix all Swift 6 / Metal / test errors (spawning targeted fix subagents if needed), and re-push automatically until the build, unit tests, offscreen Metal snapshot tests, and `Inkwell-unsigned.ipa` artifact are **100% green**.
   - Never ask me to manually copy-paste compiler errors when `gh` is available.
5. **API Grounding Rule**:
   - Before writing iPadOS 18 / Apple Pencil Pro / Metal 3 / PDFKit / Vision code (`UIPencilInteractionSqueeze`, `UITouch.rollAngle`, `UIHoverGestureRecognizer`, `touchesEstimatedPropertiesUpdated`), verify exact SDK signatures via Web Search / docs rather than guessing.
6. **Human Test Gate Between Slices**:
   - Once a slice's `macos-15` CI build is green, update `PROGRESS.md` and `DECISIONS.md`, give me the GitHub Actions run link to download `Inkwell-unsigned.ipa` via **SideStore** on my iPad Air M3 + a 3-bullet test checklist, and **STOP** until I reply `next` (or give feedback to fix).

---

## 3. HARD ENGINEERING GUARDRAILS (FORBIDDEN SHORTCUTS — ZERO AI SLOP)
1. **Free Apple ID Sideloading (SideStore)**:
   - Single-bundle, single-target iPadOS app (1 App ID total—zero Share/Widget extensions, zero App Groups, **zero iCloud/CloudKit entitlements**).
   - Declarative **XcodeGen `project.yml`** only (`.xcodeproj` is `.gitignore`d; never hand-edit `.pbxproj`).
   - Enable `UIFileSharingEnabled = YES` + `LSSupportsOpeningDocumentsInPlace = YES` for direct `Files.app` access + `NSFileCoordinator` exports + optional `MultipeerConnectivity` local P2P sync.
2. **Day-1 Metal SDF / Instanced-Quad Vector Ink**:
   - Never use SwiftUI `Canvas`, CPU `CoreGraphics`, or naive triangle-strip meshes for live ink.
   - Render in **Metal (`MTKView`)** via **instanced-quad capsule SDFs** with **per-stroke stencil-buffer accumulation** (zero translucent self-intersection dark spots, crisp round caps/joins).
3. **512×512 Sparse Virtual Tile Cache (64MB VRAM Cap)**:
   - Never allocate full-page textures at 400% zoom (triggers Jetsam OOM). Stream **512×512 tiles** keyed to zoom tiers (`100% / 200% / 400%+`) under a hard **64MB LRU VRAM cap**, with interactive live-ink frames decoupled from async background tile/PDF rasterization on a separate `MTLCommandQueue`.
4. **Luminance-Preserving Under-Ink Highlighter (Light & Dark Paper)**:
   - Never use a bare multiply blend pass (invisible on Dark Mode paper). Render highlighter into an isolated offscreen render target composited *behind* dark ink & PDF text with a background-aware, luminance-preserving blend verified on BOTH White and Dark paper.
5. **Three-Tier 240Hz Apple Pencil Pro Input Pipeline**:
   - Split every active stroke into:
     (1) Committed prefix (`event.coalescedTouches(for: touch)`),
     (2) Estimation-pending tail (`UITouch.estimationUpdateIndex` reconciled in `touchesEstimatedPropertiesUpdated(_:)`),
     (3) Ephemeral generation-stamped `event.predictedTouches(for: touch)` atomically flushed on every touch event.
   - `InputCoordinator` routes `.pencil` touches on a zero-delay fast-path isolated from palm-rejected finger touches (with post-lift cooldown) and `require(toFail:)` 2-finger undo / 3-finger redo arbitration.
6. **Derived Flat Spatial Cache (No Per-Page Trees Under 10k Strokes)**:
   - Use a **flat contiguous SoA/AABB array or uniform spatial grid hash** per active page as an ephemeral derived cache—NEVER serialize it or store it in Undo history.
7. **Swift 6 Strict Concurrency (Zero `@unchecked Sendable` Hacks)**:
   - UIKit controllers, gestures, and `PDFDocument` stay on `@MainActor`; `MTLDevice` / `MTLCommandQueue` / encoders live on a dedicated serial render queue/actor; data models (`Stroke`, `StrokePoint`, `PageDocument`) are immutable `Sendable` value types.
8. **Native iPadOS Adaptive UI**:
   - Use `SF Symbols`, `.regularMaterial`, native popovers, `>=44x44pt` hit targets, `UITraitCollection` overflow collapsing (Split View / Slide Over / Stage Manager), `safeAreaInsets`, and `UIKeyboardLayoutGuide`. Zero decorative gradients or web-style modals.
9. **Immutable Data Invariants (Hoisted From Day 1)**:
   - Every `Stroke` has an immutable `StrokeID(UUID)` (required for Undo deltas, Vision OCR, and Audio PTS sync).
   - Every `StrokePoint` stores canonical page-space `(x, y)` decoupled from view zoom, plus `force`, `altitude`, `azimuth`, `rollAngle`, and monotonic `timestamp`.

---

## 4. COMPLETE SLICE EXECUTION ROADMAP (RUN ONE SLICE PER CYCLE)

### SLICE 0 — Pre-Flight Setup, Reference Study, CoreContracts & Cached macOS CI
- **Subagent `spec-ingestor`**: Read `docs/reference/video1_transcript.txt`, `video2_transcript.txt`, and every screenshot in `docs/reference/`. Author `SPEC.md` mapping every tool, popover, gesture, and layout proportion (excluding paid Marketplace/cloud AI; deferring Whiteboard/Text Doc to Slice 7).
- **Subagent `ci-and-scaffolder`**: Create `.gitignore` (ignoring `docs/reference/`, `*.xcodeproj/`, `DerivedData/`, `.build/`), `project.yml` (XcodeGen single-target app linking local Swift Packages: `CoreContracts`, `InkEngine`, `DocumentStore`, `PDFEngine`, `UI`, `SearchEngine`, `AudioEngine`), `.github/workflows/build-ipa.yml` (`macos-15` with `actions/cache` for SwiftPM/DerivedData, `xcodegen`, `xcodebuild -sdk iphoneos CODE_SIGNING_ALLOWED=NO`, Simulator unit tests, and `Inkwell-unsigned.ipa` artifact), and `README_SIDELOAD.md` (one-time SideStore Wi-Fi setup guide for Windows + iPad Air M3).
- **Coordinator**: Write `Packages/CoreContracts/` (immutable `StrokeID`, `StrokePoint`, `Stroke`, `PageTransform`, all core protocols, TLV binary constants) + `Packages/InkEngineTests/MetalSnapshotHarness.swift` (offscreen `MTLTexture` readback `<= 0.5%` diff + 240Hz touch-replay fixture) + `PROGRESS.md` + `DECISIONS.md`.
- **Gate**: Push, run `gh run watch` auto-fix loop until blank `Inkwell-unsigned.ipa` builds green. STOP for iPad SideStore install test.

### SLICE 1 — Standalone Metal SDF Ink Engine Testbed + Mini Perf HUD
- **Subagent `metal-sdf-renderer`** (`Packages/InkEngine/Metal/`): Serial Metal render actor, instanced-quad capsule SDF shaders + per-stroke stencil accumulation, isolated luminance-preserving under-ink highlighter (Light & Dark paper), 512×512 64MB LRU tile store, on-demand `CADisplayLink`.
- **Subagent `pencil-pro-input`** (`Packages/InkEngine/Input/`): `InputCoordinator`, 3-tier 240Hz coalesced + `touchesEstimatedPropertiesUpdated` + predicted touch pipeline, Apple Pencil Pro `UIPencilInteraction` (squeeze radial palette + double-tap), `rollAngle` anisotropic nib rotation, `UIHoverGestureRecognizer` cursor preview, haptics, Catmull-Rom velocity-damped Fountain/Ballpoint/Brush/Highlighter physics.
- **Subagent `geometry-eraser-undo`** (`Packages/InkEngine/Tools/`): Ephemeral flat SoA/AABB spatial index, Stroke Eraser + Pixel Eraser (spline-circle intersection, De Casteljau stroke splitting, pressure/width & end-cap preservation, "Erase Highlighter Only" & "Auto-Deselect"), byte-capped COW delta Undo/Redo, plus 4-finger double-tap **Mini Performance HUD** (live FPS, GPU ms, VRAM MB, Pencil Hz).
- **Subagent `qa-slice1`** (`Packages/InkEngineTests/`): Offscreen Metal SDF & Light/Dark highlighter snapshot tests, 240Hz estimation reconciliation tests, pixel-eraser split tests, `< 2ms` hit-test on 10k strokes, zero Swift 6 warnings.
- **Gate**: Green `macos-15` `.ipa` → STOP for on-device Apple Pencil Pro feel test.

### SLICE 2 — 400%+ Virtual Tile Zoom, Procedural Templates & Zoom Window
- **Subagent `viewport-tiling`** (`Packages/InkEngine/Viewport/`): `UIScrollView` pinch-to-zoom to 400%+ driving 512×512 zoom-tiered tiles (`100%/200%/400%+`, 64MB LRU cap), async zoom-end re-rasterization (`< 120ms`) with low-res mid-pinch fallback, spring page turns, swipe-past-last-page auto-add.
- **Subagent `template-engine`** (`Packages/DocumentStore/Templates/`): Procedural vector templates (Standard/A4/A5/Letter, Portrait/Landscape, Blank/Narrow/Wide Ruled `22.6pt`/Grid/Dotted/Cornell/Music/Planners, White/Cream/Dark) + selective Dark-Mode ink inversion + custom PDF template import.
- **Subagent `zoom-window`** (`Packages/UI/ZoomWindow/`): Docked bottom magnifier synced live with Metal canvas, trailing ~15% blue auto-advance return zone, `>=44x44pt` manual arrows, strict vertical sync to template line height, `UIKeyboardLayoutGuide` & Stage Manager responsive.
- **Subagent `qa-slice2`**: 100% & 400% Metal snapshot sharpness tests + template line-lock tests → green `macos-15` `.ipa` → STOP.

### SLICE 3 — HTML/SVG Prototype → 1:1 Adaptive Editor Chrome, Rich Tools & Ghost-Overlay
- **Coordinator First**: Generate an interactive `docs/ui_prototype.html` of the tab bar, secondary toolbar, Pen Favorites Bar, and popovers matching `docs/reference/` screenshots. Pause briefly ONLY if layout is ambiguous; otherwise build cleanly to spec.
- **Subagent `editor-chrome`** (`Packages/UI/Editor/`): Unified Tool-State Machine reducer, multi-tab bar, adaptive secondary toolbar (`UITraitCollection` Split View/Slide Over/Stage Manager collapse), Pen Favorites Bar, 3 quick colors + 3 stroke widths + native popovers, Quick-Switch Auto-Return Eraser, Read-Only toggle, 4-column Page Overview grid, and 4-finger triple-tap **Ghost-Overlay Alignment Mode** (30% opacity reference screenshot picker from `Files.app`).
- **Subagent `shapes-lasso-ruler`** (`Packages/InkEngine/RichTools/`): Displacement- & velocity-gated Shape Recognizer (near-zero displacement + sub-threshold velocity + min arc-length → RDP corners + orthogonal snap + algebraic line/arrow/polygon/arc/circle/ellipse + fill), winding-number Lasso (Handwriting/Image/Text filters, De Casteljau partial clipping, scale-decoupled affine transforms, recolor, cross-page drag), Digital Ruler, and Tape/Masking tool.
- **Subagent `media-text-tools`** (`Packages/UI/MediaTools/`): Hybrid Text Box (`UITextView` deferred-scale crispness at 400%+, `UIKeyboardLayoutGuide`, font/style presets), Image tool (EXIF-normalized HEIC, freehand polygon crop), Elements/Stickers library, Laser Pointer.
- **Subagent `ux-hig-auditor`**: Audits Split View/Slide Over/Stage Manager layout & screenshot parity → green `macos-15` `.ipa` → STOP.

### SLICE 4 — Canonical PDF Engine & VisionKit Scanner
- **Subagent `pdf-core-importer`** (`Packages/PDFEngine/Import/`): Background-pooled `CGPDFDocument`/`CGPDFPage`, single canonical `CGPDFPageGetDrawingTransform` (CropBox + `0/90/180/270°` rotation), `< 250MB` RAM LRU tile cache (`<=16` tiles/page, `<=2048x2048`) + rapid-scrub cancellation tokens, tool- & `touchType`-aware `/Annot` (`/URI`/`/GoTo`) & text-selection arbitration, `VNDocumentCameraViewController` EXIF-normalized HEIC scanner.
- **Subagent `pdf-vector-exporter`** (`Packages/PDFEngine/Export/`): Page-streamed vector PDF export (fitted closed cubic Bézier outlines + `CGBlendMode.multiply` PDF transparency groups for highlighters + preserved original PDF text/vectors) + flattened PDF/PNG Share Sheet.
- **Subagent `qa-pdf`**: Rotated/offset-CropBox unit tests + 300-page memory stress test + vector export verification → green `macos-15` `.ipa` → STOP.

### SLICE 5 — Library UI, Self-Verifying Binary TLV Storage & Portability
- **Subagent `storage-wal-engine`** (`Packages/DocumentStore/Storage/`): `.inknotebook` bundle (SQLite metadata index + per-page binary TLV containers: magic, version, `1/100pt` zigzag-delta varints, `CRC32`), append-only in-flight WAL + crash replay + `beginBackgroundTask` temp-file + `CRC32` + POSIX atomic rename, `Files.app` / `NSFileCoordinator` backup, optional `MultipeerConnectivity` P2P sync, bounded-memory streaming ZIP `.goodnotes` importer.
- **Subagent `library-ui`** (`Packages/UI/Library/`): Collapsible sidebar (Documents, Search, Favorites, Trash, Settings), Grid/List views with GoodNotes cover aspect ratios & subtle spine shadows, nested folders with previews, drag-and-drop, sort bar, "+" menu (Notebook, Folder, Import PDF, Scan, Image, QuickNote).
- **Subagent `qa-storage`**: TLV round-trip, corrupted-CRC detection, simulated mid-write crash WAL recovery, streaming import OOM tests → green `macos-15` `.ipa` → STOP.

### SLICE 6A — On-Device Vision OCR & Instant Search
- **Subagent `ocr-search`** (`Packages/SearchEngine/`): Background idle-debounced `VNImageRequestHandler` + `VNRecognizeTextRequest` indexing handwriting, text boxes, and PDF text into SQLite FTS5, exact Vision bottom-left → UIKit top-left → canonical page-space coordinate inversion for 400%+ zoom highlights, Lasso "Convert to Text", coordinate-inversion unit tests → green `macos-15` `.ipa` → STOP.

### SLICE 6B — PTS-Indexed Synced Audio Recording
- **Subagent `audio-sync`** (`Packages/AudioEngine/`): Page-attached `AVAudioEngine` recording + Audio-Stroke Timeline mapping audio PTS to immutable `StrokeID` UUIDs, explicit invalidation/remapping on pixel-eraser split, erase, lasso move, and page reorder, live playback stroke highlighting + timeline integrity tests → green `macos-15` `.ipa` → DONE!
