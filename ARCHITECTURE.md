# Ferryx Architecture

Maintainer-facing map of the codebase. Keep it aligned with real code when
changing package boundaries, dependency flow, startup, routing or the
bridge. The code remains the source of truth; if this document and the
implementation diverge, fix both in the same change.

For app usage, start with [README.md](README.md).
Toolchains, builds, checks and releases are in the
[working conventions](CLAUDE.md).

## Reading map

| Concern | Start here |
|---|---|
| Dependency boundaries and UI conventions | [Style](#style) |
| Native filesystem and operations | [Rust workspace](#rust-workspace-rust) |
| Archive readers and installed CLI programs | [Archives](#archives), [system archive engines](#system-archive-engines) |
| Generated API and Dart mapping | [Bridge](#bridge-packagesferryx_backend), [Dart packages](#dart-packages) |
| Screen composition and ownership | [Feature wiring](#feature-wiring) |
| Viewer placement and reader integration | [Neighboring preview](#neighboring-preview), [document preview](#document-preview) |
| File panels, input and commands | [Panels](#the-panels), [keyboard](#keyboard-model), [Vim](#vim-mode) |
| PTY lifecycle and terminal placement | [Integrated terminal](#the-integrated-terminal) |
| Undo, comparison, synchronization and file tools | [Operations stream](#operations-stream-undo-compare-and-sync-checksums-duplicates) |
| Servers, credentials and transfers | [Network locations](#network-locations) |
| Startup, verification and remaining work | [Start-up](#start-up), [tests](#tests), [known gaps](#known-gaps) |

## Style

Ferryx follows the multi-package Flutter architecture of Mnema (feature
packages, specialised infrastructure packages, a thin composition root)
and its Flutter ⇄ Rust split: a Rust workspace owns the file system and
every operation on it, Flutter owns presentation, and change notifications
flow from Rust to Dart through one event stream.

Document Preview has one explicit read-only boundary: Pagecraft opens a
local path lent by `FileRepository.preparePreview`. Rust owns the lease,
remote/archive staging and cleanup; Pagecraft owns parsing, rendering and
its decoder handles. Feature code does not perform filesystem I/O or stage
copies itself.

```
lib/app  ─► features/* Screen or show… dialog entry points
             ─► feature Cubit
                 ─► repository/service contracts (Dart)
                     ─► ferryx_backend (generated bridge + mapping)
                         ─► rust/crates/ferryx_api ─► ferryx_vfs  (listings, watching, archives…)
                                                   ─► ferryx_ops  (copy, move, delete, compress, find…)
                                                   ─► ferryx_core (sorting, masks, batch rename)
                                                   ─► ferryx_term (the terminal's shell)

features/* never import sibling features.
```

### Native look on each desktop

On Flutter 3.50, design widgets and theme types come from the standalone
`material_ui` / `cupertino_ui` packages. Every app surface uses
`FerryxSupportedLocales.delegates`, which includes the standalone design
localizations. Markdown and HTML renderers still use SDK design types;
their subtrees use the official compatibility bridge to inherit the current
theme and locale. Keep these legacy types out of feature APIs.

On macOS, `AppTextField` uses `CupertinoTextField` for editing and desktop
selection. Its shared `InputDecorator` retains the measured macOS bezel,
focus halo, error presentation, search adornments and layout metrics.
`AppCheckbox` uses the macOS-style `CupertinoCheckbox`, with one shared
keyboard/semantics target covering its label; Space toggles it and Return
continues to the dialog. `AppSpinner` uses `CupertinoActivityIndicator` and
`AppScrollbar` uses `CupertinoScrollbar` for explicit and automatic scrollbars.
`AppIconButton` and the segments of `AppSegmentedControl` use
`CupertinoButton`, retaining the desktop hover/press fill, focus ring and
compact metrics. The segmented group owns one Tab stop and arrow-key
selection; each option remains a separate hint and accessibility target.
Its selected tile has dedicated background/foreground palette roles so the
current choice remains distinct in dark mode. The stock Cupertino segmented
controls have a taller minimum height, so the shared compact layout stays.
Other desktop styles keep their controls. Cupertino's mobile sliders,
switches, sheets and alerts do not replace the existing desktop versions.

One layout, Ferryx's Balanced light/dark palette and three sets of desktop
conventions. Control geometry, typography and interaction follow Apple's
Human Interface Guidelines on macOS (with macOS 26's own metrics,
`MacGeneration`), Fluent on Windows 11 and the GNOME HIG on Linux.
`AppPlatformStyle` is picked from the platform in the composition root
(`AppTheme.of(style, brightness, generation:)`), and everything a desktop
draws differently comes from the theme, never from `defaultTargetPlatform`
in feature code: type (`AppTypography`), colour (`AppPalette`, two shared
constant palettes, `AppColorsExt` roles), metrics (`AppMetrics`: control, row and
menu heights, radii, the top row, focus rings, insets) and the shared
controls (`AppNavItem`, `showAppMenu`, `AppDialog`, `AppToggle`,
`AppSegmentedControl`, `AppPopupButton`, `AppTabStrip`, `AppSplitter`,
`AppTopBarRow`, `FocusRing`, tooltips, overlay scrollbars). Hairlines snap
to device pixels (`AppBorder`, `AppDivider`, `PixelSnap`). The component
library is shared with Mnema and documented there in depth; Ferryx adds
file icons (`AppIcons`), the tag palette (`AppColorsExt.ink/wash` by
index) and Finder's tag colours (`AppTagColors`, `AppTagDots`).

The [visual study](docs/prototypes/protocol-style/README.md) records the
Protocol Explorer reference and the three prototypes. Variant B informs
the shared palette: cool surfaces, blue accents, soft selection and fine
dividers. This changes neither the native density nor list virtualization.

The desktop details the library keeps for every screen:

- Measured, not remembered: the macOS 15 values below were taken beside
  AppKit at one pixel per point (a scratch app with NSButton, NSTextField,
  NSPopUpButton, NSTableView, NSMenu, NSAlert and a sheet, and Finder
  itself); `test/macos_15_look_test.dart` in the component library holds
  them. macOS 26 keeps its own metrics where it differs.
- Tabs: on macOS 15 a panel's tabs are NSWindow's tab bar as Finder has
  it, measured beside a tabbed NSWindow with a unified toolbar in both
  appearances: equal tabs filling the bar edge to edge, 28 high on a
  line, 1 pt lines between them, + in a 28 cell after a stronger line;
  the inactive ones sit a shade below the bar above under an edge (a
  soft shade under it in light), the active one is the
  bar's own colour and opens into it, so the panel's header draws no
  line over the strip (`AppTabStrip.joinsBarAbove`). Its focus ring is
  inside the tab. An inactive tab paints its top edge above its hover fill.
  macOS 26 keeps rounded tabs on the bar. Both use the
  shared surface roles and normal platform colours for selected tabs,
  without an accent underline. The file area's `AppFocusFrame` outline
  identifies the panel receiving keys below its column headings.
- Bars at the bottom: the panel's footer stands as high as the hint line
  under it (27 and a line on macOS 15, as Finder's path and status bars):
  the item or the selection at the start, the count and the free space at
  the end, the name giving way first. A Vim key in a cap is typed text
  (`AppKeyCap.typed`), in the monospace face, so `l` is not a bar.
- Selection: soft `selectionAccent` with `onSelection` text and
  `onSelectionMuted` metadata where the keys are, `selectionMuted`
  (the unemphasized grey) everywhere else —
  another panel, or the whole window while it is not the active one
  (`AppWindowActivity` at the app root, read by `AppFocusArea.activeOf`).
  The active file cursor uses the stronger `cursorFill`, with `onCursor`
  text, `onCursorMuted` metadata and a 3 pt leading accent line; independently
  marked files have `accentSoft` and a check mark. Neither the text weight
  nor row geometry changes as the cursor moves. `accent` / `onAccent` remain the
  pair for filled buttons, badges and checked controls. Contrast tests
  cover normal and secondary selection text in both appearances.
- Rows: a table's (a panel's files, the results and comparisons in
  dialogs) take `metrics.tableRowInset` and `radius.tableRow` — on macOS
  15 the highlight spans the row, square, as in Finder's list view; a
  sidebar's, a picker's or a menu's take `rowInset` and `radius.row`,
  inset and rounded (an NSTableView's inset style, the source list).
  Elsewhere and on macOS 26 the two are the same. Rows sit on the content
  colour (`colors.surface`: white or dark navy), distinct from the chrome;
  a table inside a dialog is framed by a hairline (`radius.tableFrame`,
  square on macOS 15). Rows are `metrics.listRowHeight` tall. A sidebar
  (the settings' pages) pads its rows and its search field by
  `metrics.navRowMargin` from both edges — a source list's 10 on macOS
  15, its icon 16 in — so the rounded selection never meets the window's
  edge; its search field is `AppSearchField(sidebar: true)`, which macOS
  draws as a quiet grey fill with a fine edge, not a white bezel.
- Input: all forms use `AppTextField`, with `AppFormField` for labels,
  optional trailing actions and help text. Ordinary and monospace inputs
  share body size, line height, placeholder metrics and native control
  geometry; `monospace` changes only the face. Enabled, disabled, read-only,
  error and focus states come from shared theme roles. Literal input disables
  smart quotes/dashes and autocorrection; Return keeps focus unless an owner
  explicitly hands it on. Controllers, selection and completion stay with
  the owning feature. `AppSearchField` composes the same input with native
  search geometry and clearing; `inline` and `embedded` appearances fit
  in-place rename, Vim and the names editor to their surrounding rows.
  Dialog, network and settings field adapters delegate to these components.
- Edges: a fill stops inside its edge (`insetFill`, `appEdgedBox`), as
  AppKit draws a bezel or a window: laid under a translucent edge it
  shows through the rounded corners' half-covered pixels and the edge
  seems to break there. A `Material` clips its children to its shape, the
  edge with them, so a button has no background builder (its focus ring
  is its shape's: `FocusRing.ringedShape`) and a dialog clips only its
  content (`ClipInsideEdge`). A border fills through `getOuterPath` for a
  `Material` and through `paintInterior` for a `ShapeDecoration` and a
  text field's decorator, so an edged border overrides both. A macOS
  window, sheet, alert or menu has a window's edge
  (`AppWindowBorder.macos`): a dark line, in the dark a black one with a
  light one inside. A surface lands on whole pixels, or its snapped edge
  and its fill and clip part at a side: a `Dialog` centres its Material
  where a `PixelSnap` cannot reach, so the Material's child is a
  `CentredOnPixels` (a pixel wider or taller where the room around it is
  odd); a surface placed by an `Align` takes a `PixelSnap` round it.
- Bezels: on macOS 15 a push button, a pop-up and a text field end in a
  darker lower edge (`AppBezelBorder`, `AppOutlineInputBorder.shade`);
  text fields use the control's rounding (`radius.field`, 6 pt on macOS 15),
  matching search fields, with their text 4 from the edge; macOS 26 keeps
  8 pt fields and capsule search fields. A pop-up's chevrons sit in the accent's
  cap (`metrics.popupCap`), grey in a background window. In the dark a
  button is a plate with no light rim and the default button the deeper
  selection blue.
- Focus: a text field keeps its bezel and takes the accent halo outside it
  on any focus (`AppOutlineInputBorder.halo`); buttons, pop-ups, boxes and
  switches draw `FocusRing` in keyboard mode only (a ⌘ or ⌃ chord does not
  switch that mode on).
  `AppFocusArea` tracks the innermost area receiving keys. `AppFocusFrame`
  paints its 2 pt inset accent outline in the foreground through
  `AppRoundedRectangleBorder`, without adding padding or a hit target.
  A panel disables its area's default outline and places a frame around
  the file list, ending above the read-error strip and footer. A paint-only
  top inset excludes the List/Brief column headings using their shared `panelRowHeight`;
  thumbnails use no inset. The frame is square, below the path and tabs.
  Keeping the focus area around the whole panel preserves toolbar, tab,
  rename and command-line focus; a nested terminal retains its own frame.
  Moving focus or changing the frame's bounds keeps content mounted.
  Menus retain the last active area; an inactive window clears its outline.
  Other areas round corners only where they meet a native window edge.
  `WindowChrome` publishes the generation's
  `radius.window` through `WindowDecorScope`, and resets it to zero in native
  full screen. Changing the outline shape does not clip or reparent content.
- Dialogs: `AppDialog` runs the default (last) action on Return whatever
  has the focus, keeps Return for a focused field's submit, leaves on Esc
  and ⌘., holds the focus itself when nothing asked for it, never makes a
  `destructive` action the default, and wraps its buttons (each at least
  68 wide, 12 apart, 20 from the edge). A macOS sheet sits in the middle
  of the window, as on macOS 15, and darkens it (`metrics.sheetDim`: 19 %,
  28 % in the dark); an alert is NSAlert's: the app's icon (`AppIdentity`,
  given at the app root) 20 from the top, its buttons 28 high, 12 apart
  and 18 in, side by side while both labels fit, the other buttons grey
  plates without a bezel. `showAppDialog` opens one with the theme's
  barrier and no dismissal by a click beside it. Options a dialog's button applies are
  `AppCheckbox`es (Space flips, the label is part of the target, a mixed
  state for several items); a switch (`AppToggle`) is for a setting that
  acts at once. A label with a control is an `AppControlRow` (the control
  is never squeezed or dropped); `AppLabelRow` is for a label with
  secondary text. A body taller than a low window leaves room for is an
  `AppDialogScrollBody`: held to what the window leaves past the
  dialog's inset, title and buttons (`appDialogBodyMaxHeight`), it
  scrolls, and clips above and below only, so the focus ring of a field
  along its sides stays whole.
- Menus: a check column only while an item is checked or mixed on macOS
  (NSMenu since macOS 14: labels 11 in, 20 with the column), while one is
  an option elsewhere; the icon column whenever an item shows one, so
  labels line up; items' symbols (`AppMenuAction.icon`) only where the
  platform's menus carry them (`metrics.menuIcons`: not on macOS 15), a
  `leading` that says something (a tag's colour) always; key equivalents
  are set in the menu's own size in the secondary colour; a pointer
  leaving the menu takes the highlight with it. A search field clears
  with its button or Esc.
- Text: a file name or a path that does not fit loses its middle
  (`AppMiddleEllipsis`), never its extension; file names keep the system
  face, while sizes, dates and permissions use `context.mono`. Column
  measurements use the same text style as their cells. Figures in
  columns and footers are tabular; secondary text is `textMuted` (AA on every
  surface), `textFaint` is for placeholders and disabled text only.

### Window chrome

`WindowFrame` (`lib/app/window_frame.dart`) decides at start-up who draws
the title bar: on macOS the system bar is hidden and the runner centres the
traffic lights in the app's top row (`macos/Runner/MainFlutterWindow.swift`);
on GNOME the app draws the header bar's buttons; elsewhere the system bar
stays. `WindowDecor` carries the insets to the screens: the left panel's
header keeps the traffic lights' room, the right panel's the trailing
buttons'. The window is shown only after the preferences are read
(`showWindow`), at its remembered frame fitted to the screens, and
`WindowStateSaver` writes moves and resizes back.

The runner reapplies the traffic-light layout after `appearance` changes:
`window_manager.setBrightness` makes AppKit restore its shorter title bar
while keeping the custom button offsets. `RunnerTests` checks the actual
AppKit button and ancestor bounds after theme, title and size changes
(`make test-macos`);
Flutter widget previews cannot cover these system controls.

## Rust workspace (`rust/`)

| Crate | Responsibility |
|-------|----------------|
| `ferryx_core` | Pure logic: the `Entry` of a panel row, natural / case-insensitive / case-sensitive collation (`collation`), sorting by field with folders first and extensionless folders (`sorting`), file masks and regular expressions (`mask`), and the batch-rename language (`batch_rename`: placeholders, substrings, dates, counters, case commands, then search and replace and a case change). No I/O. |
| `ferryx_vfs` | The file system: a folder's rows with their metadata (size, times, the macOS added time, mode, owner and group names, BSD flags, hidden; read in bulk with `getattrlistbulk` on macOS), one entry, byte ranges of a file (`native`); archives as read-only folders (`archive`: zip, tar with any compression, 7z, rar, iso, single compressed files; see Archives below); a folder watched for changes reported once per burst with the names that changed (`watch`, `notify`); the volumes (`volumes`, `sysinfo`) and the free space; the standard folders, opening with the desktop or an application, revealing in the file manager, the trash, ejecting (`system`); permissions, flags, owners and times read and written (`attrs`); symbolic and hard links (`links`). Every error is a `VfsError` with a kind the interface words. |
| `ferryx_ops` | Operations on threads with progress, pause, cancellation and questions: copy and move (a rename on the same volume, else a copy and a delete; folders merge; conflicts ask or follow the policy; attributes preserved; optional verification), duplicate (`name copy.ext`), extract out of an archive, delete and trash, compress to zip (deflate, kinds compressed already stored; optional AES-256), folder sizes, plus Find Files (`find`: name, size, contents searched as bytes on a few workers in overlapping windows — `memmem`, Aho-Corasick for words and ASCII ignoring case, a regular expression for Unicode case folding — streamed hits in the walk's order) and the application of a batch rename (`rename`: staged through temporary names when names swap). `Runner` holds every operation; `OpContext` is what an operation checks, reports and asks through. |
| `ferryx_term` | The integrated terminal's shell: a `Session` runs the user's shell as a login shell in a pseudo-terminal (`portable-pty`: openpty, ConPTY on Windows), sends its output in batches with flow control, probes whether it waits at its prompt (`tcgetpgrp`) and its folder (`proc_pidinfo`, `/proc/<pid>/cwd`), types `cd` when asked, and hangs up and reaps it on close. No emulation: that is the interface's. |
| `ferryx_api` | `flutter_rust_bridge` surface. Holds the open listings (`app.rs`: one per panel tab, with its rows in the order last sent and their number, what the watcher named since, the rows whose tags are still to be read, and its watcher), the archive indexes, the operations runner (whose listener forwards progress as events) and the searches; converts to plain DTOs (`api/types.rs`, `…View` types, enums without payloads so Dart sees enums, `i64` counts so Dart sees `int`); `volume_id` names a path's volume for a drop to tell a move from a copy. Its `Cargo.toml` uses literal fields because cargokit parses it without workspace inheritance. |

The Operations stream adds to `ferryx_ops` the undo journal (`journal`,
`undo`), folder comparison and synchronization (`sync`), checksums
(`checksum`, `hashing`) and duplicates (`duplicates`); to `ferryx_vfs` the
trash with receipts (`trash`); to `ferryx_api` the files `journal.rs`,
`sync.rs`, `checksum.rs`, `duplicates.rs` and `tasks.rs` (ids, cancel
flags and event batching of the dialogs' work). `Runner::start_job` runs a
module's own job as an operation, with how its changes go on record
(`Journaling`). See "Operations stream" below.

The Network stream adds to `ferryx_vfs` the module `remote` (servers over
SFTP, FTP/FTPS and WebDAV behind one trait, their connections, host keys,
the keychain), to `ferryx_ops` the module `transfer` (copy, move, delete
and folder sizes with a server on a side), to `ferryx_api` the file
`api/network.rs`, and the crate `ferryx_test_servers` (in-process SFTP,
FTP and WebDAV servers for the tests; never shipped). See "Network
locations" below.

Rules:

- A panel's listing lives in Rust while the panel shows it
  (`open_listing(listing_id, location, options)`): the rows are read once,
  sorted there, and resorted from the cache (`resort_listing`) without
  reading the disk again; a change of hidden items reads again. The
  folder is watched and `DirectoryChanged` names the listing; the panel
  then calls `refresh_listing`, keeping its cursor and selection by name.
- **Updates, not lists.** The core keeps a listing's rows in the order
  last sent, under a number (`ListingView.version`). `open_listing`
  sends every row; `refresh_listing` and `resort_listing` send an update
  of the rows numbered `base`: `order` gives each row's place as its
  index among those rows, or `-1 - i` for `entries[i]`, the rows new or
  changed (a resort sends none). `FileRepository` keeps each listing's
  last rows and builds the next from an update, so a kept row is the same
  `FileEntry` (its quick-search folding stays with it); an answer older
  than one taken is dropped as `cancelled`, an update of rows it has not
  got asks `listing_rows` for all. One read again or resort of a listing
  runs at a time in the core (`OpenListing.turn`).
- **What changed is read, not the folder.** The watcher names the items
  of each burst (`watch::Changes`: names, or everything when the folder
  itself changed, the system dropped events or more than 2 048 changed);
  a burst is reported after 250 ms of quiet or at most a second after it
  began, so a folder written without a pause still updates. The names are
  kept on the listing (`app::note_changes`) until `refresh_listing`, which
  stats only them and merges them into the order; nothing named (⌘R, a
  server) reads the whole folder and sends the rows that differ. A tab
  not shown is only marked (`PanelCubit._stale`) and read once it shows;
  changes during a read again ask for one more after it, not one each.
- A folder is read with `getattrlistbulk` on macOS (names and every
  attribute a row shows, hundreds of items a call, where a stat and a
  `getattrlist` per item cost five times as much), through the folder's
  handle elsewhere; a read stops when the panel moved on. The footer's
  volume is found by the folder's device among the volumes listed last
  (`volumes::volume_holding`), listed again only for a device not seen.
  Measured (`tests/listing_bench.rs`, release, 100 000 files): open
  0.85 → 0.33 s, a change of one file 0.85 → 0.03–0.06 s with one row
  sent, a whole read again 0.85 → 0.27 s with none sent, a resort
  0.18 → 0.05 s; through `FileRepository` (`core_listing_test`, decoding
  included) open 1.11 → 0.65 s, one change 1.12 → 0.08 s, resort
  0.57 → 0.08 s.
- Locations are native paths, `(archive, inner path)` or `(server key,
  path)`; a listing inside an archive comes from the archive's index and
  is not watched (the archive's folder is); one on a server is read over
  the network and not watched either (see Network locations).
- Operations never block the bridge: `start_operation` answers an id at
  once and every change comes as an `OperationProgress` event (throttled
  to one report per 100 ms while work goes on, at once on a change of
  state, a question, the first error and the end). An event's lists bring
  only what is new: the errors and folder sizes since the operation's
  previous event, its sources in the first and last event alone;
  `OperationsService` adds them up (`progressFromEvent`), while
  `operation_progress` and `list_operations` answer them whole.
  A question (`Conflict` with both sides, `Error` with retry/skip/stop)
  puts the operation in `Waiting` until `answer_operation`; an "…All"
  answer sticks for the rest of the operation within its conflict kind.
  Folder merges and file replacements remember separate answers, reused
  only when offered by the next question; "Merge All" never authorizes
  overwriting the files inside those folders.
- A move on one volume renames each item whole and counts it as one
  (nothing is walked); a copy, or a move across volumes, counts the bytes
  and items under the sources first. A file whose attributes are kept is
  cloned where the volume can (APFS: at once, every attribute with it),
  else copied with `fcopyfile` on macOS (holes, extended attributes and
  Finder tags, ACL, flags, then the times and creation date) or through
  one buffer per operation; a cancelled file's part is taken away.
  Verifying hashes the source (BLAKE3) while copying and reads the copy
  back past the page cache (`F_NOCACHE`; on Linux written out and dropped
  from it); a clone, sharing its source's blocks, is not read back.
  Before a copy or move can replace anything, source and destination are
  checked for identity (including hard links and path aliases) and a
  folder's destination is resolved to reject a copy inside itself.
  Across volumes each source file is removed only after its copy succeeds
  (and verifies, when enabled). Source folders are removed only when
  empty; skipped, failed or newly arrived children stay in place. A stop
  leaves completed moves on the journal and unfinished sources intact.
- Folder sizes are an operation (`CalcSizes`) whose events bring the
  sizes done since the last; the panel merges them into its rows by name.
  A pool of up to eight threads reads the trees (`getattrlistbulk` on
  macOS, a `lstat` per file elsewhere); the size is the files' logical
  size, a file of several hard links counted once per folder, and each
  folder's comes as soon as its tree is read.
- Find Files runs on a thread and sends hits in batches (`FindProgress`,
  at most every 80 ms or 200 hits) and `FindDone` at the end or on cancel.
- With "Use the Spotlight index" (offered where `capabilities().spotlight`
  says `mdfind` is there) `find::search` asks Spotlight first
  (`ferryx_ops::spotlight`): `mdfind -0 -onlyin <root>` with a query made of
  the mask's parts as file-name matches (`?` and `[…]` widened to `*`),
  each word of the contents as a word prefix and the size as a bound; the
  paths stream from a reader thread, so a cancel kills `mdfind` within a
  tenth of a second. Every hit is then checked here (`find::Matcher`): the
  exact mask or the regular expression, hidden items, folders and size as
  a walk would. Its contents are taken at the index's word when the
  search ignores case word by word, as the query does; they are read
  only for case or a whole phrase, and then only in files whose first
  8 KiB look like plain text (no NUL, UTF-8) — the text of a PDF, an
  Office or Pages document is not its bytes, and Spotlight read it
  there — and always for "not containing". When `mdfind`
  cannot run or fails without a hit, the folders are walked instead and
  `FindDone` says so (`find_spotlight_failed`, a notice in the dialog).
  Spotlight skips system folders, hidden folders and the folders excluded
  in System Settings — the option's note says so. (Live: `/Applications`'
  67 apps in 0.16 s.)

- A terminal session's output, state and end come on a stream of its own
  (`terminal_events`), not the app's event stream: they are high-volume
  and flow-controlled (see "The integrated terminal").

Tests: `cargo test --workspace`. `ferryx_api/tests/api_flow.rs` runs the
bridge end to end (listings, resorting, the watcher's event, archives,
operations with a question answered, folder sizes, batch rename, find);
the tests take turns on the process-wide state. `terminal_flow.rs` runs a
`/bin/sh` session through the bridge. `ferryx_ops/tests/copy_safety.rs`
covers self-copy and independent conflict answers; `extraction_safety.rs`
covers links in ZIP/TAR members and in existing destination folders.
The copy unit tests force the cross-volume branch on a single disk to
exercise skips, verification failures, concurrent arrivals, cancellation
and undo/redo without requiring an extra mount.

Local paths in file actions must round-trip through the Unicode bridge.
The native directory reader retains the original OS path to check this.
The API excludes unrepresentable paths and marks ordinary listings with
`omitted_names` for the panel footer. A watcher batch containing such a
name reads the folder again so the warning tracks changes. Flat and Find
views, duplicate groups and synchronization plans exclude these paths.

### Archives

`ferryx_vfs::archive` reads zip (jar, apk, ipa, whl), tar alone or with
gzip, bzip2, xz or zstd, 7z, rar, ISO 9660 images and a single file
compressed with gzip, bzip2, xz or zstd (an archive of one member named
without the compression's extension). `detect` reads a file's first bytes
before its name: a `.zip` that is a 7z opens as one, a `.gz` that holds a
tar is a tar, and ⌘↓ (`detect_archive`) opens an archive of any name;
`is_archive` (Return) asks the name only, so it costs no I/O per row.

- **One index per archive.** `ArchiveIndex` keeps the members sorted by
  path with each folder's children (a folder lists in the time its own
  rows take; a subtree, for a flat view or an extraction, is one
  contiguous run). It is read from the archive's directory where the
  format has one (zip central directory, 7z headers, rar headers, iso
  directory records) and in one pass over the stream otherwise (tar, a
  plain tar seeking past each member's data). `archive::shared` keeps the
  last eight indexes for the whole process, keyed by path and checked
  against the file's modification time and length, and reads a new one
  outside its lock so a large archive never holds up another listing.
  Measured (release, M-series Mac): a 50 000-member zip opens in 0.2 s, a
  50 000-member tar.gz in 0.07 s; a folder of a thousand members lists in
  0.06 ms, the whole tree flat in 7 ms.
- **Streaming reads.** `extract_members` hands members to a `MemberSink`
  (begin, write, end) in the archive's own order: a tar stream once
  whatever the number of members, a 7z block decoded once for all the
  members it holds (members of a solid block passed by are drained, never
  kept; when 128 MiB or more of it is read, its LZMA2 parts are decoded
  on up to four threads where 7-Zip wrote them so, each held unpacked
  until its turn: a 512 MB block of 7-Zip's normal level in 3.6 s
  instead of 12 s, at about 1 GB of memory instead of 40 MB), rar in
  member order, zip members and iso extents forward through the file. No
  member is held whole in memory; the viewer's ranges of a member over
  4 MiB come from a copy unpacked to an unnamed temporary file, and a
  smaller member whose reading decodes what lies before it (a compressed
  tar, a 7z or rar block, a compressed file) is kept decoded for the
  next window (the last two such).
- **Viewer cache ownership.** Concurrent reads of one large member share
  one decode; only the finished copy enters the LRU cache. Its key includes
  the archive's path, modification time and length, the member and password.
  The cache retains at most eight members within a soft 512 MiB budget;
  one oversized member may stay alone to avoid decoding it on every scroll.
  Active readers retain their file handles after eviction; their copies and
  concurrent decodes may temporarily exceed that budget. The OS removes each
  unnamed file when its last handle closes, including at process exit.
- **Passwords.** An encrypted member list (7z `-mhe`, rar `-hp`) answers
  `PasswordRequired` until `set_archive_password` gives one that opens it;
  encrypted members (zip AES and ZipCrypto, 7z AES, rar) are read with the
  password kept for the archive. A password is tried before it is kept
  (the member list, or the first 64 KiB of the smallest encrypted member),
  so a wrong one is the typed `WrongPassword`, never a crash or garbage.
  The interface asks in a dialog that stays until a password opens the
  archive (`showArchivePasswordDialog`): when a panel enters an archive
  whose list is encrypted (`PanelTabState.passwordLocation`, the panel's
  `onArchivePassword` hook), before a member is opened, viewed or copied
  out, and in Extract To's own password field.
- **Extract** (`ferryx_ops::extract`, `OpKind::Extract`): members out of
  an archive (F5 inside one, ⌥F9 there with a dialog), or whole archives
  on disk (Extract To, ⌥F9, `:extract [dir]`) each into the destination or
  into a folder named after it (`into_folders`, `archive_stem`: `site.tar.gz`
  → `site`). The dialog turns that option on when an archive holds more
  than one item at its root, as Archive Utility does, and the user can
  turn it either way. Conflicts follow the policy or ask, a member that
  fails asks to skip or stop (a stream cannot retry), a missing or wrong
  password passes that archive by with an error, folders are made even
  when empty, modes and times are kept, symbolic links are made as links,
  and member paths never climb out of the destination. `extract::Destination`
  opens the user-selected root once with `cap-std`; all member paths and
  archive-named subfolders are relative to that handle. A member's parent
  stays open through conflict resolution, creation and cleanup, so a
  symlink cannot redirect those writes outside the root. Files are created
  exclusively and metadata is applied through the open file, preventing
  a replacement link from redirecting a write or attribute change. Links
  remain links; their streamed targets are bounded to 64 KiB. Folder
  creation is cached, while member parents are opened anew under the root.
- **Crates.** All pure Rust except zstd and the zip crate's bzip2, which
  were in already: `sevenz-rust2` 0.20 (pinned in the workspace;
  AES, LZMA/LZMA2, BZip2, Deflate, PPMd, Zstd), `unrar-rs` (a Rust port of
  RARLAB's UnRAR, RAR 1.5–5, solid and encrypted archives; built with
  `crypto-rust` so no C toolchain is needed — the default AWS-LC backend
  wants CMake), `lzma-rust2` (xz, the one `sevenz-rust2` uses), `bzip2` 0.6
  (its default backend is the pure-Rust `libbz2-rs-sys`). `lzma-rust2`
  comes from `rust/vendor/lzma-rust2` through `[patch.crates-io]`: 0.16.5
  with a progress check in its LZMA and LZMA2 read loops, which spun
  forever on about one wrong 7z password in ten (`FERRYX.md` there; 0.23
  has the same loop), and a bound on its multithreaded LZMA2 reader: a
  part over 128 MiB unpacked (a stream written on one thread is one part)
  is decoded on the caller's thread as it is read, never gathered whole
  in memory. A password is also refused when the member read with it
  ends short, as a wrong key's garbage can (`check_password`). The official
  `unrar` crate compiles RARLAB's C++ sources: mature, but a C++ build
  through cargokit for every target; `unrar-rs` reads the same formats
  with none. Both carry the UnRAR licence: free to use for extraction,
  never to make a RAR compressor — Ferryx only extracts, and the licence
  text ships with the crate. ISO 9660 is read by Ferryx's own small
  reader (`archive/iso.rs`): primary and Joliet descriptors, Rock Ridge
  `NM`/`PX`/`SL`, files of several extents.

### System archive engines

`ferryx_ops::archivers` contains a fixed adapter catalog, executable discovery,
command construction, process supervision and staged archive jobs. The bridge
exposes `discover_archivers` and `start_external_archive` in `api/archives.rs`.
`OperationsService` maps the plain models and shares discovery futures for one
minute; refresh/manual-profile changes invalidate that cache. Detection checks
absolute PATH entries, Homebrew/MacPorts/system directories, Windows program
locations and known Keka 7-Zip helpers. It reads metadata without executing
programs. Manual entries specify a path and a compatible command-line adapter;
GUI applications without such an executable are not command-line adapters.

`ArchiveTool`, `ArchiverEngine` and `ArchiveType` are domain models.
`ArchiverPreferences` keeps manual profiles, disabled tool ids and the last
compression format and compression/extraction engine selections. The detected
catalog and passwords are not preferences. Settings and workspace receive the
discovery callback from the composition root; features do not import each
other or call native bindings. `compress_dialog.dart` and `extract_dialog.dart`
share `ArchiveEnginePicker`; only installed writers make additional formats
available. Format changes rewrite the archive suffix. Automatic uses built-in
ZIP/the built-in reader where available and an installed adapter otherwise.
Direct `:unpack dir` applies the remembered extraction preference too.

`ArchiverPreferences.options` maps executable ids (or `builtin`) to typed
`ArchiverOptions`: optional level, thread count, solid mode and a list of
additional arguments. Unset values retain the program's defaults. The settings
dialog validates through an injected `OperationsService` callback; Rust validates
again before starting an operation. Custom arguments are individual argv entries,
with an engine-specific allowlist in `archivers/options.rs`; shell quoting,
passwords, input/output selection, operation switches and executable hooks are
not user arguments. Read-only adapters apply their supported extraction options;
compression-only options are omitted on extraction. Built-in ZIP uses the same
options model and a dedicated bridge call for a configured level, retaining its
existing heuristic of storing already-compressed file types.

Discovery also includes zstd, gzip/pigz, bzip2/pbzip2, xz and LZ4. BSD tar has a
separate adapter for its compression-level and zstd-thread options. File-manager
TAR compression prefers dedicated stream compressors when available. One regular
file may instead use a plain compression stream; other selections use TAR.
`archivers/streams.rs` connects file handles or a Rust TAR producer/consumer to
the supervised child through scoped worker threads. It never spools a full TAR
or buffers an entire archive; TAR packing and unpacking check cancellation
between chunks. After TAR ends, the consumer drains the decoder so it can verify
checksums and finish without a broken pipe. Sources are read through handles and
are never renamed/deleted by a compressor. Publication still goes through the
ordinary conflict/Undo path only after successful child and pipe completion.

Adapter references: [zstd CLI](https://github.com/facebook/zstd/blob/dev/programs/zstd.1.md),
[XZ manual](https://tukaani.org/xz/man/xz.1.html),
[GNU gzip](https://www.gnu.org/software/gzip/manual/html_node/Invoking-gzip.html),
[pigz manual](https://www.zlib.net/pigz/pigz.pdf),
[LZ4 CLI](https://github.com/lz4/lz4/blob/dev/programs/lz4.1.md),
[BSD tar](https://github.com/libarchive/libarchive/blob/master/tar/bsdtar.1).

External jobs use `Runner::start_job` and the normal progress/event stream.
Commands are argument vectors without a shell, use literal relative source
operands, close stdin after any password and drain bounded output tails on
separate threads. The engine writes into a private temporary directory; the
core publishes the staged results through `copy::run`, preserving conflict
questions/policies and Undo records. Failed encoding never publishes a partial
archive; cancellation cleans staging. Unix process groups and Windows kill-on-
close jobs include helper processes in cancellation. On Unix pause suspends the
worker group; on Windows publication waits while paused. During opaque external
work the progress bar is indeterminate instead of claiming a byte percentage;
known copy progress resumes during publication, with reduced motion respected.

Passwords go to 7-Zip through stdin, never process arguments. Creating uses
bare `-p`; reading omits it so the password callback reads stdin (bare `-p` on
read specifies an empty password). ZIP creation with non-ASCII passwords
switches to the built-in ZIP engine with an inline explanation; 7z passwords
retain Unicode support. Other external adapters do not expose password entry.
Existing native member extraction, archive passwords and browsing remain
independent of the external catalog.

macOS defaults prefer Control-Command-C / Control-Command-E for compression
and extraction, retaining function-key aliases; other desktops retain F9 /
Alt-F9. Vim adds `zc` / `zx`, `:pack [format]`, `:compress`, `:zip`, `:unpack
[dir]` and `:archivers`, sharing the same dialogs and operation path.

## Bridge (`packages/ferryx_backend`)

Generated code lives in `lib/src/rust/` and is regenerated with
`fvm exec make codegen` from `flutter_rust_bridge.yaml`. Repositories import the
package with a prefix (`as rust`) and translate through `mapping.dart`;
feature packages never see generated types. `FerryxBackend.guard` turns
Rust errors into `FerryxException` (typed `FerryxErrorKind`, the core's
message and path, no localized text). Timestamps cross as Unix
milliseconds and become local `DateTime`s in the mapping.

`FerryxBackend.initialize` shares one initialization future and broadcast
event stream per Dart isolate. A failed bridge initialization disposes its
partial FRB state and allows another attempt; a successful bridge outlives
individual bootstrap attempts and their repository subscriptions.

`rust_builder/` (cargokit) compiles `ferryx_api` into the platform library
that `ferryx_backend` loads, as part of the Flutter build.

## Dart packages

| Package | Role |
|---------|------|
| `domain_models` | Pure Dart contracts: `FileEntry`, `Listing`, `Location`, `SortOptions`, `ListingOptions`, `Volume`, `StandardFolders`, `OperationRequest`/`OperationProgress`/`OperationQuestion`, `FindRequest`/`FindHit`/`FindUpdate`, `RenameOptions`/`RenameOutcome`, `FileAttributes`/`AttributeChanges`, `Favorite`, `PanelLayout`, `ExternalEditor`/`ExternalTool`, `FerryxException`, `ArchiveInfo`, `FlatStart`/`FlatBatch`, `FileTag`/`TagOutcome`, `Capabilities`. |
| `ferryx_backend` | The generated bridge, `FerryxBackend` (init, the event stream, `guard`) and `mapping.dart`. |
| `monitoring` | `Logger` and the console observer. |
| `shortcuts` | `AppCommand` (scopes: global, panel, viewer, lists, dialogs, terminal; `CommandSection` for the palette's groups), `Chord`, `ShortcutMap` (defaults per desktop, `forUser` with overrides), the `CommandHandlers` dispatch chain (`commandsAt` answers what a place handles), `ChordCodec`. |
| `preferences_service` | Installation preferences (theme, locale, text scale, shortcut overrides, window frame, the panels' state, layouts, sorting defaults, quick search, favorites, editors, tools, confirmations, copy defaults, viewer, the terminal's settings and place) + `PreferencesScope` and `PreferenceBuilder`; beside the blob, under keys of their own (`SideStorage`), `FolderFrecency` (the folders visited) and `RecentItems` (the commands run lately). |
| `file_repository` | `FileRepository`: listings (open, refresh, resort, close, peek), items (stat, byte ranges, extract to temp, make, rename, links, resolve), `PreviewFileLease` (a cancellable local path for document decoding), the system (volumes, standard folders, free space, open, open with, reveal, eject, applications), attributes; archives (what one holds, its password, detection by its bytes); flat listings (open with their stream of batches, the order of their rows); Finder tags (a listing's, edits) and the desktop's `capabilities`; `directoryChanges` names listings whose folders changed. |
| `operations_service` | `OperationsService` (start, pause, resume, cancel, answer, forget; `progress` stream and the latest report per operation; `run` waits for one), `FindService` (start, cancel, `updates`), `RenameService` (preview, apply), `TaskSession` (ownership of a streamed task before and after its start reply). |
| `platform_services` | What only some desktops offer, behind one injected `PlatformServices` (capabilities; Quick Look; the share picker; file drags out of the window): `ChannelPlatformServices` on macOS (the runner's `ferryx/platform` channel), `DesktopPlatformServices` elsewhere (drags only), `FakePlatformServices` for tests (`testing.dart`); `PlatformDropArea`, the window's one drop region (super_drag_and_drop). |
| `terminal_service` | `TerminalService.start` → a `TerminalSession` (its `updates`: `TerminalOutput`, `TerminalShellState`, `TerminalExited`; write, resize, ack, state, change directory, close) over `ferryx_api`'s terminal; the default shell's name. |
| `ferryx_localizations` | ARB-generated `FerryxLocalizations`, command and scope labels, formatting helpers (sizes, dates, durations, error titles, operation titles, answers, columns). |
| `component_library` | Tokens, the platform-adaptive theme and the desktop widgets (see Native look); for drags, `FileDragSource` (past `metrics.dragThreshold`), `FileDropTarget` (found by hit-testing) and `AppDropOutline`. |
| `features/panels` | The main window (`WorkspaceScreen`): two `PanelView`s with a `PanelCubit` each, the edge between them, neighboring/full-window preview (`WorkspacePreviewCubit`, the view injected as a `WorkspacePreview`), the integrated terminal's place (`TerminalDock`, the view injected as a `WorkspaceTerminal`), the operations cards, every file command (`workspace_actions.dart`), the row and panel menus, and the dialogs: copy / move / copy as / move as, new folder, delete, compress, select by mask, go to folder, links, favorites, the Go To pop-up and the quick lists, batch rename, file attributes, Extract To and an archive's password, the tag menu and a new tag, and the questions of operations; a tab's flat view (`FlatView`). |
| `features/viewer` | The built-in viewer (`ViewerScreen`): text, hex and preview over a `ViewerSource` (local, archive or remote), windows of large text/binary files, find and go to. `DocumentPreviewScreen` / `DocumentCubit` own Pagecraft sessions and a `DocumentFileSource`'s local file lease. |
| `features/find` | Find Files (`showFindDialog`, `FindCubit`): the form (with the Spotlight option where the desktop has it), the streaming results, go to a hit or view it. |
| `features/settings` | The settings window (`SettingsScreen`: General, Panels, Viewer, Terminal, Hotkeys, Editors, Tools, About) and the cheat sheet (`showCheatSheet`). |
| `features/palette` | The command palette (`showCommandPalette`, `PaletteCubit`, the `fuzzyMatch` scorer). |
| `features/terminal` | The integrated terminal: `TerminalSessionCubit` (the session, the xterm.dart emulator it writes into, `FolderSync`), `TerminalPane` (its bar, the emulator in the theme's colours, the end notice, the menu) and `TerminalKeys` (which keys are the window's). |
| `features/sync` | Synchronize Folders (`showSyncDialog`, `SyncCubit`): two trees compared in the core, a virtual table with an action per row, the synchronization as an operation. |
| `features/checksums` | Checksums (`showChecksumsDialog`, `ChecksumsCubit`): hashes of files or the check of a checksum file. |
| `features/duplicates` | Find Duplicates (`showDuplicatesDialog`, `DuplicatesCubit`): groups of identical files, marks, Move to Trash. |
| `network_service` | `NetworkService` over the core (`CoreNetworkService`): addresses read and keyed by Rust, connections made (cancellable) and closed, their state (`serverChanges`), the questions a connection asks and their answers, a saved password forgotten, a temporary folder per server; `FakeNetworkService` for tests (`testing.dart`). |
| `features/network` | Connect to Server (`showConnectDialog`, `ConnectCubit`: the address field, the saved and recent servers), the server editor, the host key, password, passphrase and prompts dialogs and the changed-key alarm, `NetworkPromptHost` (shows a connection's questions one at a time, closes the ones withdrawn), `ServerConnector` (a server connected to again with its saved way of logging in, an address typed). |

### Feature wiring

`routing.dart` → `Screen` → `Cubit` → `View`. Dependencies are injected at
`routing.dart`; the workspace is given a `WorkspaceNavigation` whose
callbacks open the viewer route, the find dialog, the settings route and
the cheat sheet, so the panels feature never imports those features.
An injected `WorkspacePreview` builder composes `ViewerScreen` inside the
workspace without a panels-to-viewer import. `WorkspacePreviewView` carries
the file location, focus scope, placement and close/focus/toggle callbacks.
The integrated terminal comes the same way: a `WorkspaceTerminal` (a factory
for its controller and a builder for its view) that `lib/app/terminal_link.dart`
fills from the terminal feature. The workspace reports its state (`WorkspaceSnapshot`: both panels' tabs, the
active side, the split) and the routing writes it to the preferences,
debounced, and names the active folder in the window title.

The two panels stand side by side, or one above the other
(`PanelArrangement`): by default by the window's shape, one above the
other in a window taller than it is wide (a monitor turned upright), so
the panels turn as the window is moved or resized; Settings → Panels or
⌥⌘P (and the panel's menu) fix one way, kept whatever the shape. The
left panel is the upper one. One `Flex` turns, so the panels keep their
state and the keys; the edge between them (`AppSplitter`) moves along the
same axis with the same share; the upper bar keeps clear of the window's
buttons at both ends, and the lower one is not the window's top row (no
inset, it does not move the window).

`AppSplitter` shows its value during pointer dragging, after a hover delay
and while focused; keyboard hints appear in keyboard mode. The panel edge
labels both shares (left/right or top/bottom), whose rounded percentages
sum to 100. Its optional reset button is reachable across the hover gap
and by Tab from the edge. Double-clicking the divider and the global
`equalizePanels` command share the same reset/persistence path; keyboard
0 remains a tentative reset until Return commits or Esc restores the
previous split. The layout excludes the divider's width before dividing
available room. The card uses `OverlayPortal.overlayChildLayoutBuilder`
to follow the moving edge and flip/clamp inside the overlay; no pointer
drag takes focus away from files or the terminal.

### Neighboring preview

Space outside Vim mode, `i` in Vim mode and the global Preview command
(⇧⌘Y on macOS) show preview in the opposite pane. F3 opens the full-window
viewer. Ordinary files start in Text with its windowed reads and search;
`startInPreview` selects Preview for recognized images. Markdown and reader
documents select Preview by default in either placement.
`WorkspacePreviewCubit` follows the originating panel's focused
file, using its full `Location`; directories, `..` and empty listings have
no preview file. Cursor changes are debounced for 150 ms, and changes to
selection or other state at the same location do not reopen the file.

The displaced panel stays mounted with focus and semantics excluded, so
closing preview restores its tabs, cursor, selection and scroll position.
The preview's explicit full-window button changes placement while keeping
the viewer subtree and document session alive. Tab switches between the
originating list and preview; from full-window preview it collapses to the
neighboring pane and focuses the list. Esc closes preview. Opening a
neighboring preview or finishing a slow document open does not take focus
from the list. While preview has focus, workspace file-operation commands
are excluded from its command chain. The native Quick Look window remains
a separate service on ⌘Y.

File panels, the viewer (including its empty state) and the workspace hint
strip share `AppStatusBar` geometry. Viewer metadata and exit hints occupy
one row, so the bottom content edges meet across the pane divider. The
height grows with the text scale on both sides; narrow viewers keep exit
hints before metadata instead of adding another row.

### Document preview

`textPreviewFormatOf` recognizes Markdown, HTML, RTF, AsciiDoc,
reStructuredText and CSV/TSV. These start in Preview. `ViewerCubit` reads
at most 512 KiB, separately from its windowed Text/Hex state; an oversized
file offers Text without reading the body. UTF-8 formats are decoded in
Dart; RTF retains bytes for legacy codepage decoding. `ConvertedDocumentSource`
is an optional source capability implemented by `FileRepositorySource`:
the repository maps `TextDocumentFormat` to the generated bridge and invokes
`ferryx_core::text_document` on a native worker. Rust converts AsciiDoc in
Secure mode (no includes), reStructuredText and RTF to body HTML, with an
8 MiB output limit. RTF preserves Unicode, codepages and basic inline styles.
It does not reproduce embedded objects or page layout.

Office preview uses the same worker conversion boundary with `office_oxide`
0.1.16: DOCX/XLSX/PPTX and legacy DOC/XLS/PPT become body HTML in Rust,
without external programs or file access by the converter. The repository maps
typed formats; the viewer recognizes their supported template/macro variants.
It reads at most 32 MiB, limits package expansion to 128 MiB, individual parts
to 32 MiB, conversion memory to 64 MiB and HTML including base64 images to 32 MiB.
After extracting image bytes, cleaned markup is limited to 8 MiB. Per-document
options exclude hidden/deleted text and reject incomplete input; they never mutate
process-wide parser settings. Native workers parse the files, Dart isolates
sanitize the result, and stale results are discarded on replacement/disposal.
The existing DOM limit (20,000 elements), viewer sizing, keyboard handling
and pane/full-window placement apply. This is a read-only content preview,
not an Office pagination or presentation-layout engine. XLSB, OpenDocument
and password-protected Office documents are not claimed as supported.

Only office conversion may extract embedded raster data URIs. Sanitization
replaces them with opaque local IDs and a bounded byte map; office image URLs
are removed. `RichTextPreview` passes the bytes to `MarkdownImage`'s existing
bounded decode/cache lifecycle (8 MiB encoded, 2048 pixels per side), never to
renderer-owned resource loaders. Ordinary HTML continues to reject data URIs.

`prepareHtml` and `prepareTable` run in worker isolates. HTML cleaning drops
active content, remote styles, source typography and resource-loading
attributes, limits the DOM to 20,000 elements and clamps table spans.
`RichTextPreview` uses `flutter_widget_from_html_core` with a cached,
controller-backed list renderer, shared typography and colors. Its factory
disables all renderer-owned file/network/data/asset image providers.
HTML tables share theme-colored cell borders and padding. A factory build op
wraps each table in a controller-backed horizontal scroll view before layout,
giving the renderer loose horizontal constraints. Cells have a shared preferred
width scaled with the preview font and accessibility text scale. The renderer
calculates its grid from those cell widths, preserving merged and nested tables
without duplicating its layout algorithm. Tables no longer receive a narrow
viewport sizing hint, so wide sheets can scroll. Table colors and scale
invalidate the HTML cache on theme/font changes.
Fragment links scroll within the document. Other links use `ViewerLink`'s
focusable target/copy dialog, shared with Markdown.

CSV/TSV parsing retains strings and source rows, without assuming headers.
CSV tests comma and semicolon candidates using quote-aware parsing. Tables
are limited to 5,000 rows, 64 columns, 50,000 cells and 16,384 characters per
cell; exceeding a limit offers Text, with no silent truncation. `DelimitedPreview`
builds rows lazily with bounded column widths, two-axis scrolling and
focusable tooltips for full cell contents.

`MarkdownPreview` uses `flutter_markdown_plus` for GFM. Its stylesheet stays
stable across unrelated updates. Monospace Text mode uses
`AppTypography.viewerLineHeightFactor` (1.35); formatted previews retain the
editor type scale's leading. All rendered previews keep their own scroll
state across placement changes; Find and Go to Offset apply to source in
Text/Hex. Text and Hex share a completed window. Returning from Preview
reads the window again at the saved offset. Scrolling updates the line
indicator through a listenable local to the status bar.
Generation checks discard obsolete reads, native conversion and
syntax results after mode changes or disposal; a stale conversion does not
start a sanitizer worker. Parse/limit failures are typed and localized.

Source-window search retains at most 10,000 matches and reports `10,000+`
when truncated. Small windows search synchronously; windows of at least
128 KiB use a cancellable isolate after 100 ms of input coalescing. Query,
window, mode and lifecycle changes cancel pending or running work; results
are revision-checked. Hex search uses KMP with ASCII folding and overlapping
matches, avoiding repeated-prefix quadratic scans. The input names the
current window when the file is larger than it. Standalone raster previews
decode to the viewport's physical dimensions with fit/no-upscaling and a
4,096-pixel bound on each side; owned image providers are evicted on resize,
refresh and disposal.

Pagecraft ZIP reads cap compressed input and actual inflated output at
128 MiB per entry; caller limits may lower output further. Output is checked
incrementally against both the declared size and the actual budget while
inflating in an isolate. EPUB text has a 16 MiB entry limit. Image dimension
probes share in-flight work, queue at most four reads, and stop queued reads
on disposal; retained encoded/pixel data keep their separate cache budgets.

`source_syntax` selects a `re_highlight` grammar for recognized source/config
files up to 256 KiB and tokenizes in an isolate. Windowed reading and exact
source bytes remain unchanged for larger files. Token spans use line-relative
UTF-16 offsets; `source_spans` merges syntax and Find ranges without altering
the text, with search emphasis taking precedence. Theme/font/search changes
reuse tokens. The highlighter is injectable for lifecycle and limit tests.

Text/Hex reads stay bounded to 2 MiB. `prepareTextWindow` decodes windows
of 128 KiB or more in a worker isolate; generation checks also retire late
decoded windows. `TextLayout` keeps logical lines and source offsets intact
while indexing lazy display fragments. Wrapped lines longer than 2,048
UTF-16 code units use viewport-sized visual rows; unwrapped long lines
shape only the horizontal viewport plus overscan and retain the full scroll
extent. Slice boundaries preserve supplementary Unicode scalars. Uniform
visual rows use a fixed sliver extent, and layout indexes are reused across
scrolling and search changes. Find still searches the whole loaded source
window, including matches across display fragments. Its current range reveals
the wrapped row or horizontal position. `source_spans` binary-searches sorted
token/match ranges and paints only those intersecting a visible fragment.

`RelativeViewerSource` resolves Markdown/HTML images to repository-backed sources,
preserving archive/server identity and rejecting absolute/external references
and traversal above an archive root. There is no renderer-owned filesystem or
HTTP access. Each raster image is limited to 8 MiB encoded and 2048 pixels per
side on decode; providers are evicted on replacement/disposal. Refresh rereads
both the document and referenced images. Image failures keep alt text available.
Inline HTML inside Markdown and MDX are not rendered.

`documentFormatOf` recognizes EPUB, FB2 (`.fb2`, `.fbz`, `.fb2.zip`), MOBI
and AZW3/KF8, CBZ, PDF and DjVu (`.djvu`, `.djv`). `ViewerScreen` starts
these files in Preview. `ViewerCubit` skips both `size` and `readRange`
for document Preview, so it neither downloads a server file twice nor
decodes a binary text window before opening the document. Text and hex
retain their existing windowed readers; ordinary images retain their
64 MiB limit.

`DocumentPreviewScreen` injects appearance and an opener into
`DocumentCubit`; the views receive state and callbacks. `DocumentSession`
adapts Pagecraft's reflowable `TextPagesController` or fixed-page sources
(`PdfPages`, `DjvuPages` and Ferryx's `DocumentComicPages`). It exposes
navigation, contents, position and typed failures. Reflowable status counts
sections and pages within the current section, not a guessed book-wide
page total. Fixed documents offer page jumps and zoom. Reflowable books
offer A− / A+ and reset controls, also present in the actions menu.
`Preferences.documentFontSize` is persisted separately from `viewerFontSize`,
clamped to 9–32 with a default of 15, and exposed in Settings → Viewer.
Both preview font-size sliders share these bounds and a one-point step,
so equal values align; their values and defaults remain independent.
Changes update appearance and reflow the existing session without reopening
its file. Primary − / + / 0 decrease, increase and reset book type size;
the same commands zoom and fit fixed pages.
`PreviewSearchController` owns debouncing, cancellation, generations and a
1,000-result cap independently from the text/hex byte search. Renderers bind
`PreviewSearchTarget` through a local scope. HTML-based previews search sanitized
visible text in a worker and add anchors/highlights across inline nodes;
Markdown switches to that safe renderer on the first nonempty query and
retains it after Find closes, so the found passage stays visible. Merely
opening the search field keeps its ordinary renderer and scroll position. CSV/TSV retains its lazy table and
navigates to matching cells. Document sessions search one page/section at a time;
PDF/DjVu use Pagecraft text layers, reflowable books use CFIs. `closeSearch`
retires new reads and drains outstanding source/native work before book close.
Fixed-page search navigates by page with excerpts; selection, annotation and
OCR are not exposed.

`DocumentComicPageImage` limits encoded comic pages to 64 MiB and asks the
decoder for an image of at most six million pixels and 8192 pixels on
either side; limiting width alone would leave long scans unbounded.
PDF/DjVu render requests use the same pixel/side limits. Tracked page image
providers are evicted on session close. FB2 opening and its whole-document
XML parse run in a worker isolate so parsing does not occupy the UI isolate.

`FileRepository.preparePreview` returns a lease synchronously, before
I/O. Its memoized `path` starts `prepare_preview_file` on a bridge worker:
native files lend their original path; archive and server files stream
into a private `ferryx-preview-*` directory. Each preview owns its copy,
separately from the byte-range archive cache and external-open copies.
`cancel_preview_file` sets the stop flag synchronously without waiting
for a bridge worker; `close_preview_file` waits for preparation and removes
the owned temporary directory. Stop checks cover transfer/decode chunks and
preceding members skipped in solid archives; shared archive-index creation
and a codec call already running cannot be interrupted immediately. Native
originals are never deleted.

`DocumentCubit` retires an old attempt when replaced or closed. Preparation
is cancelled even if its path has not arrived. If a Pagecraft open is
already running, its late session is closed before the lease is released;
it is never published into the replacement state. A published session
waits for the view to leave the frame before disposing controllers,
evicting its tracked page images and closing decoder handles. Only then
may the lease delete its file. Pagecraft opening/rendering itself is not
forcibly interrupted by the staging cancellation flag.

The engine's source is kept in `packages/pagecraft`, copied from Readflex
together with `packages/native_text_selection`. Both are local `path`
dependencies maintained in this repository; no Readflex checkout or Git
dependency is involved in resolution. Their READMEs record the original
source revision. The Pagecraft native hooks build its MOBI backend with
Rust 1.99.0 and DjVuLibre 3.5.30 with
C++17, while PDFium is downloaded at build time and bundled. The local
`packages/pdfium_dart` copy of 0.2.5 preserves the Chromium 7811 bindings and
runtime. Its build-only downloader retries transient failures, falls back to
the official GitHub asset API, checks pinned archive sizes and SHA-256 digests,
and atomically publishes the native asset. A verified archive cache outside
`.dart_tool` survives clean builds (`PDFIUM_DART_CACHE` can override it).
Root, Pagecraft and viewer pubspecs each override the dependency source so
standalone package tests use the same hook. These native
components are included even when only another Pagecraft format is
imported. Flutter's native-assets/plugin packaging owns their delivery;
Ferryx's separate Rust workspace still builds through cargokit. The root
Makefile includes these local Dart packages and Pagecraft's Rust crate in
dependency, analysis, formatting and test commands. The
vendored DjVu decoder is GPL-2.0-or-later; its original `COPYRIGHT` and
`COPYING` are registered in Pagecraft's Flutter license bundle. The
[local notices](packages/pagecraft/LICENSE)
describe component licenses; the package is not uniformly MIT.

Pagecraft currently lays out horizontal, reflowable text. Fixed-layout
EPUB/KF8 and vertical writing produce explicit unsupported errors; CBR
is not recognized. Password-protected PDF is identified but there is no
password-entry flow yet. DjVu accepts self-contained single-page and
bundled documents, not indirect/external components or JPEG-in-DjVu;
it does not perform OCR. FB2 parses its complete XML and MOBI 6 assembles
its text stream, so document Preview does not inherit the text viewer's
bounded byte-window behavior.

### The panels

Panel deletion has a separate pre-execution stage. Before confirmation,
the operation service captures local file identities through Rust using
the selected paths. The dialog previews these same paths in a lazy list,
without rereading selection or file metadata. `PendingDeletionsController` freezes the paths,
identities, location and side with one five-second timer per panel. The
timer starts the deletion job at expiry. Cancel/disposal drops the timer
without starting a job. A duplicate request on the same panel neither
replaces nor extends the batch. Local workers check the selected entry
before Trash and permanent deletion, including retries and writes under
a selected directory. Server deletion uses paths because network
protocols do not consistently expose entry identities.
The card animates its monotonic remaining time locally; no periodic timer
rebuilds the file lists. `_PanelOperationsHost` keeps pending and subsequent
progress cards in the source slot, outside the file/viewer subtree.
`WorkspaceOperationsController` tracks operation origins and excludes them
from the global cards. Esc cancellation is a panel mode: text fields retain
their own Escape behavior. Waiting work is session-only and is not persisted.
An operation waiting for input keeps its fraction with animation stopped.
Only successful compression offers to reveal a result. The action checks
the file on demand and verifies the active tab again before navigation.

`PanelCubit` (one per side) keeps `PanelState`: the tabs, each a
`PanelTabState` with its location, the listing the core holds for it, the
rows shown (the listing less what a quick search hides, with calculated
folder sizes merged), the cursor (an index into the rows), the selection
(names; `..` is never selected), the history, the quick search and its
match ranges, the sort options and the layout index. Rules:

- Return enters a folder or an archive, goes up on `..`, and otherwise
  answers an `OpenFileRequest` the workspace opens with the desktop (an
  archive member is extracted to a temporary folder first). ⌘↓ enters the
  focused item as an archive whatever its extension.
- Going up puts the cursor on the folder left; reading again after a
  change keeps the cursor on its name and the selection by names.
- Inline rename follows the tab, entry key and path through row changes.
  An old editor cannot submit a rename for the row that took its place.
  Local inline and batch renames ask the desktop filesystem to reject an
  occupied destination, including during staging and rollback.
- Shift with a movement selects or deselects the rows from the cursor up
  to the target, as the first row of the run decided (`rangeSelecting`); a
  plain movement ends the run. A click moves the cursor only; with the
  primary modifier it flips the row, with Shift it extends the run to the
  clicked row.
- A command works on `targets`: the selection in row order, else the
  focused row unless it is `..`.
- The cursor row takes the emphasized selection colour in the active
  panel of the active window and the unemphasized grey elsewhere; the
  selected rows keep a tint of the accent with link-coloured text in the
  active panel (so cursor and selection read apart, as orthodox managers
  need) and grey too where the focus is not (`RowLook`, through
  `AppFocusArea.activeOf`).
- Unmarked rows in List and Brief use distinct fills for `FileEntry.added`:
  mint under one hour, lavender from one to three, amber from three to 24.
  The legend reads `<1h`, `<3h`, `3–24h`; the exclusive upper bounds also
  schedule clock updates. `RowLook` keeps cursor, selection
  and drop-target fills ahead of recency. Missing/future dates and `..`
  stay untinted; modified/created times are not fallbacks. The core already
  supplies macOS's date added to the item's containing folder, with no
  additional filesystem calls. `RecentEntriesClock` scans dates when the
  visible tab's rows change, schedules the next age boundary (batched to
  minute precision), and notifies visible rows through an inherited clock.
  No directory refresh or per-row timer is involved; Brief's width cache
  stays independent of the clock. Hidden windows suspend the timer and
  resuming recomputes it. The existing footer shows the legend unless a
  selection, search or Vim command needs that space. Focused-item details
  share the row when they fit; a narrow Flat view keeps the relative path
  ahead of the legend so equal file names remain unambiguous.
- Quick search: letters typed in the panel (unless a modifier is required
  by the preferences) filter or underline; the cursor goes to the first
  match; Backspace takes a letter back while a search is on, Esc clears.
  Space, `/` and `~` are keys of their own until a search is on.
  Matching lives in Dart (`quick_search.dart`): each name is folded once
  (`FoldedText`, kept per row), plain ASCII is matched by code units and
  only other names cut into grapheme clusters, and a query typed on
  tries only the last query's matches where every match of it is one of
  them (fuzzy, anywhere, beginning): 100 000 names went from 0.3–0.5 s a
  key to 20–60 ms.
  Stepping through matches (`n` / `N`) reduces the count modulo the
  number of matches and scans at most one full listing, even for `9999n`.
- The view measures itself (`PanelGeometry`: rows per page and per brief
  column) and tells the cubit, so PageUp/Down and ←/→ in brief mode move
  by what fits. Brief columns sized to their names are measured once per
  rows and width, not per frame, and the list is told each column's width
  (`itemExtentBuilder`), so End in 20 000 names lays out the columns in
  view, not the 1 400 before them.
- Large states compare in linear time: a tab's selection compares as a
  set with a hash (Equatable compares sets pairwise), the selected bytes
  are summed once per selection and rows, number and date formats are
  made once per pattern and locale, and a name fitted with a middle
  ellipsis is measured once per text, style and width.
  The selected-byte memo uses weak row-list and selection keys, so a
  remembered selection for `gv` does not retain an old directory listing.
- Tabs: a new tab opens after the active one at the same place; closing
  shows the neighbour and remembers the location for ⇧⌘R; the last tab of
  a panel never closes; each tab's listing is closed in the core with it.
  The tab menu exposes Close, Close Other Tabs and Reopen Closed Tab. It
  resolves the clicked tab by id when an action runs; opening or cancelling
  the menu does not switch tabs.
- Favorites: the quick list and Go To pop-up both link to Manage Favorites,
  using the panel that opened the menu. The dialog exposes Add/Remove and
  each row's menu by mouse and keyboard. Add is idempotent; Remove from
  Favorites is a separate command. Panel and row menus choose the action
  for the focused folder, or the current location when no folder is focused.
- The panels' state is saved to the preferences as the workspace reports
  it (`SavedPanel`: locations, sort, layout, the tab shown, the closed
  ones), and read back at start; a saved folder that is gone falls back
  to the home folder, then the root.

### Flat view

⌥⌘B (Vim `zf`, `:flat`) turns a tab into Total Commander's branch view:
every file under its folder in one list, each row with its folder
relative to the tab's in the secondary colour after the name
(`FileEntry.folder`; in List the name column holds both and the data
columns give way to it sooner, `ColumnWidths.flatNameMin`; a long name
keeps three fifths of the room and its extension, a long folder its last
letters). Folders are not rows — an empty folder shows nothing — and a
symbolic link to a folder is a row, never followed, so a link cannot make
the walk go round. Hidden items follow the preference, a hidden folder
with all it holds. The footer's capsule says "Flat" (with the spinner
while the tree is read) and the count says files; Esc (once no search is
on), the command again, the capsule, or going anywhere else leaves it,
the cursor landing on the item that holds the row it was on. Inside an
archive the view comes from the index, in memory. A tab saved for the
next run keeps its folder, not its flat view.

- **Keys.** Rows of one name in two folders are two rows: a row's key is
  its path under the root (`FileEntry.key`, the name in a plain listing),
  and the selection, the quick search's matches, the cursor kept across a
  re-read and the list's row keys all use it. Commands work on the
  targets' real paths, so copy, move, delete, rename, open and the viewer
  work unchanged; `PanelTabState.locationOf` is where a row is.
- **Streaming.** `open_flat_listing` answers the header and a generation;
  `stream_flat_listing` walks on a thread of its own (`ferryx_vfs::flat`,
  walkdir, cancellable) and sends rows on a stream of their own in batches
  — the first after 200 rows or 30 ms, then every 5 000 rows or 120 ms —
  so the first rows show at once and each batch is decoded as it arrives.
  The walk stops at 200 000 rows and says so (`capped`, "the first 200 000
  files"). Rows show in walk order while they come; at the end
  `sort_flat_listing` answers the order as indices into the rows sent, so
  a sort never sends the rows again (by name, rows of one name keep their
  folders' order). A sort asked meanwhile applies when the walk ends.
  Archive rows are produced lazily from the index: the same cap and
  cancellation apply without first materializing every row in the subtree.
- **Refresh.** The tab's folder is watched, not its subfolders: a change
  there, ⌘R, the hidden items shown or not, or an operation that wrote
  into or took from the tree (`PanelCubit._walkFlatViewsUnder`) walks the
  tree again. A walk again keeps the rows shown and swaps in the new ones
  when it ends (no flicker; cursor and selection stay by key); a change
  during one asks for one more after it. Changes deeper in the tree by
  other programs need ⌘R: watching a whole tree is costly (inotify keeps
  a watch per folder) and re-reading it on every change of a busy tree
  (`~/Library`) would never rest.
- **Measured** (release, M-series Mac, warm cache): `~/Library`, capped at
  200 000 files — first rows after 24 ms, all after 7–9 s, sorted by name
  in 0.33 s; `/usr`, 22 000 files — first rows after 14 ms, all after
  0.5–0.7 s, sorted in 14 ms. Sorting needed the natural collation to
  stop allocating a string per character compared (it took 3.9 s for the
  200 000 rows before; every listing's sort gains the same). The panel
  appends each batch (only the new rows meet the quick search), Brief
  mode sizes its columns as thirds (as it now does for any list over
  2 000 rows), and only the rows in view are built.

### Finder tags

macOS keeps tags in the extended attribute
`com.apple.metadata:_kMDItemUserTags` (a binary property list of
`Name\nColour` strings); `ferryx_vfs::tags` reads and writes it on the
item itself (never through a link) and keeps the legacy Finder-info
colour label in step (the last coloured tag's), so older tools agree.
`capabilities()` says whether the desktop has tags (macOS) and whether
Spotlight answers (`mdfind`); the routing passes them to the workspace
(`WorkspaceScreen.capabilities`) and to Settings (`unavailable`
commands), so ⌃⌘T, its menu items and its Hotkeys row are hidden
elsewhere — features never ask the platform.

- **Read lazily.** One `getxattr` costs about 14 µs on APFS even for an
  item without tags, more than the rest of its row (10 000 files: 0.06–0.1 s
  to list, 0.14–0.16 s more for the tags), so a listing does not read
  them. `PanelCubit` (`readTags`) asks `read_listing_tags` once a listing
  or a flat view shows — read on up to four threads, only the tagged
  items come back — and merges them in by path; a listing read again keeps
  the dots it showed until the new read answers, so they never blink. The
  core reads only the rows not read since they were (`Untagged`): all
  after a whole read, the items the watcher named after a read of those
  (a tag edited elsewhere is such a change), and sends an item whose tags
  are gone with none, so its dots go. One item (`stat`) reads its own.
- **Shown** as Finder does: up to three dots right after the name in List
  and Brief (`AppTagDots`, Finder's colours in light and dark from
  `AppTagColors`, each ringed with the row's background so they stay
  apart on the cursor's accent too), the names in the dots' tip and the
  row's semantics; uncoloured tags have no dot.
- **Edited** with ⌃⌘T (the row menu's "Tags…", `:tag red,work`,
  `:tag -red`): a menu by the cursor's row lists Finder's seven colours in
  its order, then the named tags of the folder's rows, each checked when
  every target has it, with a dash when some do (`AppMenuAction.mixed`);
  a pick turns it on for all, or off when all had it; "New Tag…" asks a
  name and a colour. `set_tags` applies one edit to every target and
  answers each one's tags or its typed failure; the window shows the new
  tags in both panels at once and words the failures in one notice. A
  standard tag is matched by its colour and its name in the interface's
  language or an English Finder's, and taken off under both.

### Keyboard model

Contextual guidance is presentation state, not a second command dispatcher.
The panels' `hintsFor` derives suggestions from selection, search, location
and Vim mode; `KeyHintStrip` resolves current `ShortcutMap` bindings for
the compact inline suggestions. Full discovery is separate: `panelActionsFor`
derives available operations from location, targets and capabilities, without
requiring a key binding. The visible Actions button opens `PanelActionsPicker`,
searchable by localized or English command names, grouped by marked targets,
focused item and current folder. Picks use the existing command handler chain
at the source panel after focus returns, retaining Vim operator transitions;
a changed tab or target set invalidates the pick instead
of silently operating on another file. Text editors retain inline guidance
without opening that picker, since focus loss may commit or cancel an edit.
The Vim command-line focus owns
its Run/complete/history/cancel hints instead of inheriting file commands.
`AppFocusedEditHints` observes the active route/focus scope and its existing
editable controller, exposing native editing affordances without reading
the clipboard. Shared components use `Chord` from `shortcuts` for native
key labels; they do not dispatch application commands or depend on features.
`AppTextField.submitLabel` explicitly describes an owned
submit callback; generic fields do not infer a submit action. Form dialogs
reserve a stable guidance slot; Settings and the workspace reuse the same
resolver. Viewer search hints follow its actual focus/query/match state,
including the search field's clear-before-close Escape behavior.

The composition root's `ContextGuidance` supplies localized
`AppGuidanceLabels` and the user's hint visibility to `AppGuidanceScope`,
an `InheritedTheme` captured by pop-up routes. `AppFocusedControlHints`
describes the existing handlers of focused controls; it does not add a
parallel keyboard model. Menus and pickers share compact guidance, omit
unavailable choices and reserve room for their actionable rows in small
windows. A dialog may override its one guidance slot for a focused result
list, or opt out when recording keys. Covered routes hide their guidance
without changing the underlying layout. Native macOS menus retain their
system presentation and command equivalents.

Result dialogs expose their existing row menus through visible Actions buttons;
`AppRowListState.openMenu` accepts a button anchor and falls back to a selected
row when Select All has left no lead row. Keyboard, mouse and toolbar routes
therefore share command availability and execution.
Focus readers use `attachedFocusContext` before ancestor lookups: a form
can replace its focused subtree while the retired context is still mounted.

- A single `CommandIntent` type carries an `AppCommand`. `CommandShortcuts`
  at the app root (global scope only) raises intents; `CommandDispatcherAction`
  walks the `CommandHandlers` chain from the focused widget outward.
- The workspace installs the `panel` scope around the panels, so the
  arrows, Return, Backspace, Tab, Space and the function keys reach the
  active panel's handlers and never a dialog's field. The viewer installs
  its own scope; the viewer's ⌘1–⌘3 win over the global quick lists there
  because the inner `Shortcuts` is consulted first. The embedded preview
  host forwards only the panel's preview and switch-panel commands to its
  close/focus callbacks; workspace file commands are unavailable while
  preview has focus. The originating list's Esc hook closes preview before
  applying the panel's own search/selection escape behavior.
- A panel's own `Focus.onKeyEvent` takes typed characters for the quick
  search before the shortcuts see them, so `/` and `~` are commands only
  while no search is on.
- Chords are written once for every desktop (`Chord.primary` is ⌘ or
  Ctrl); where Windows and Linux press another key (Del for the trash,
  Shift+F10 for the menu, ⌃⇧ arrows for the split where Ctrl+Alt is AltGr)
  `ShortcutMap.defaults(platform)` lays `_otherDesktops` over the table.
  `ShortcutMap.forUser` applies the user's overrides; the app
  (`DependenciesContainer.shortcutMap`) and Settings → Hotkeys build the
  map the same way.
- A chord's key is the one that types it on a layout of Latin letters. On
  one of another script (Russian, Greek) a chord with ⌘, ⌃ or ⌥ on a
  punctuation key (`Chord.places`) is the key at its place on a US
  keyboard, as AppKit finds key equivalents: in Apple's Russian layout
  the key left of 1 types `]`, and ⌃ on it is ⌃`, not ⌃]. Letters and
  digits need nothing (Flutter names them so on any layout). The runner
  reports whether the layout is ASCII-capable
  (`PlatformServices.latinKeyboard`, macOS only for now); the composition
  root keeps `ChordLayout.latin` current, and a chord recorded in Settings
  goes through `Chord.keyOf`.
- `KeyHintStrip` under the panels shows the keys for the active panel's
  state (`hintsFor`, a pure function over `PanelTabState`: a file, a
  folder, `..`, a selection, the quick search, the Vim prompt and Visual
  mode, an empty folder), with chords and labels from the shortcut map
  and the strings, so a rebound key shows as bound; `Preferences.showKeyHints`
  turns it off (its own close button, Settings → General).
  With multiple tabs in the active panel, previous/next tab lead ordinary
  browsing hints (`gT`/`gt` with Vim keys). Search, rename and selection keep
  their own hints; text fields, the terminal and the shelf take precedence.
  Closing back to one tab restores the ordinary browsing hints.
  Neighboring preview focus keeps the same row mounted and switches to
  `previewHints` (return to files, dismiss, toggle full-window placement),
  without file-operation or Vim browsing hints. Moving focus with Tab or a
  click does not change the panels' or preview's available height.
  The Return hint says Open for a file while keeping the Enter command's
  actual binding; folders keep the Enter label.
  `AppKeyHints(singleLine: true)` measures the actual caps and labels during
  layout and shows a complete leading prefix. The hidden suffix neither
  paints nor enters semantics; resizing or changing the text scale measures
  it again. The strip's Shortcuts button opens the existing cheat-sheet
  navigation callback even without a bound chord.
- `AppMenuBar` in the composition root installs Flutter's `PlatformMenuBar`
  on macOS. Labels and key equivalents come from the shared command model;
  unsupported commands are omitted and commands without a handler in the
  focused scope are disabled. Focus changes rebuild the menus, not the
  window. A selection resolves the current scope again before dispatch.
  Edit routes to Flutter's text-editing intents in a field and to terminal
  clipboard commands in the terminal. Native equivalents yield to field
  editing and shell control keys; Flutter still handles window shortcuts.
- The panel header uses `AppTopBarRow` forms for labelled sort and Commands
  controls, falling back to icons as the path needs room. The sort button
  names the field and direction in its tooltip. Opening the palette first
  focuses that panel and waits for focus to settle, so both the offered
  commands and the return focus belong to the clicked panel.
  The panel menu also offers Go to Folder and history-aware Back/Forward,
  without relying on the macOS menu bar or remembered shortcuts.
- The panel's key map also holds the window's two-key sequences
  (`toShortcuts(sequencesOf:)`), tried before its own keys, so `gn`, `cd`,
  `gj` complete from a panel instead of running its `n`, `d`, `j`; a
  prefix never arms while a text field has the focus, so `g` is a letter
  in a picker or a dialog's field.
- Hint mode (⌘J) labels every clickable thing on the topmost route; the
  menu key (⌃↩, ⇧F10, Menu) opens the focused row's menu by its row; the
  edge between the panels takes the keys with ⌥⌘\ (`AppSplitter`).
- The integrated terminal is outside the panel scope, so no panel key
  fires there; the emulator reads a key before any `Shortcuts` above it,
  so `TerminalPane` asks `TerminalKeys` first (see "The integrated
  terminal").

### Vim mode

Settings → Panels → "Vim keys" (`Preferences.vimMode`) lays a second key
table over the panel scope; nothing else in the window changes.

- `ShortcutMap.forUser(vimMotions: true)` applies `withVimMotions`: `j k`
  move; in a table `h` is the parent and `l` enters (ranger's reading of
  the home row), where the names stand in columns (Brief) they step a
  column left and right (`vimLeft`, `vimRight`), as vifm's ls-like view;
  `gl`, `gf` and `-` go in and out in either; `gg` / `G`, `H M L`,
  `zz zt zb`, `w` / `b` step columns in Brief too,
  `f` / `F` / `;` / `,`, marks `m` and `'`, `v` / `V` Visual, `x` and Space
  select, `*` / `#` by extension, `yy` / `dd` / `p` / `uy` the shelf,
  `yn yp yd` names and paths, `D` trash, `dD` delete, `cw` / `A` / `I`
  rename, `/` `n` `N` search, `:` the command line, `gt gT gn gc` tabs,
  `o…` sorting, `zh` hidden files, `R` refresh, `?` the cheat sheet; on
  macOS also `⌃d ⌃u ⌃f ⌃b ⌃o ⌃i` (Ctrl is the command key elsewhere).
  Vim-only commands (`AppCommand.isVimOnly`) have no default chord, so the
  Hotkeys page lists them only with Vim keys on; two-key sequences are
  `Chord(prefix:)` and show their prefix in the footer while it waits.
- `VimKeys` (in `PanelView._onKey`, before the shortcuts) takes counts
  (`5j`, `3G`, `2gt`), the letter after `f F m '`, and Esc for what waits.
  Letters are commands in Normal mode and quick-search text only while the
  `/` prompt is open (`PanelTabState.searching`); Return keeps the matches
  for `n` / `N`, Esc clears them. Esc then steps back one thing at a time:
  the prompt, the matches, Visual mode, the selection (`gv` brings it back
  from `lastSelection`).
- Visual mode is `visualAnchor` + `visualBase` in the tab: the selection
  is the base plus the rows between the anchor and the cursor, recomputed
  in `moveCursorTo`; an operator (`yy`, `dd`, rename…) ends it and keeps
  the selection, as does `v` again; a new folder drops it.
- Vim's register is the shelf (see below): `yy` and `dd` put the
  targets in its place (`dd` marks them cut), `ys` adds to it, `p` puts
  its items into the active folder (the cut ones moved, and they leave;
  the others copied, and they stay), or pastes the clipboard's paths when
  it is empty; `uy` clears it. Marks persist in `Preferences.vimMarks` (letter → `Location.encode()`);
  `''` goes back in the history.
- The `:` line is `VimCommandLine` in the footer (↑ ↓ history, Tab
  completes command names and paths through `FileRepository.peek`),
  run by `_VimActions._runVimCommand`: `cd` (also `-`, `~`, relative),
  `mkdir`, `touch`, `rename`, `cp`, `mv`, `trash`, `delete`, `sort
  <field>[!]`, `set [no]hidden|foldersfirst|parent|tabs|vim[!]`, `tabnew`,
  `tabclose`/`q`, `tabnext`, `tabprevious`, `e`/`view`, `find`, `marks`,
  `refresh`, `sync`, `swap`, `help`, or a row number.
- Text fields inside the panels (`InlineRename`, the command line) sit in
  a `PanelTextGuard`: every plain panel-scope key (`j`, Space, Backspace,
  `/`, a prefix…) is `DoNothingAndStopPropagationTextIntent` there, so
  typing a name never moves the cursor or climbs a folder.
- `H M L` need the first visible row, which `RowsList` / `RowsBrief`
  report in `PanelGeometry.firstVisibleRow` on scroll; `zz zt zb` set
  `PanelTabState.scrollAlign`, honoured by the views' `_reveal`.

### Palette, jump, shelf and the names editor

Four ways around the window that share one picker. `AppQuickPicker`
(component library) is a search field over a list that builds the rows in
view only (one `rowExtentOf` per row, captions too): ↑ ↓ round the ends
(⌃P ⌃N), PageUp/PageDown, Home/End, Return picks with ⌘ or ⌥ for the
other actions (`AppQuickPickerAction`), Esc leaves; hovering lights a row,
the matched characters are bold, and empty and no-results texts stand in
for rows. `showAppQuickPicker` floats it below the window's top row with
no dimming and gives the focus back before the caller acts.

- Command palette (⌘P, `features/palette`). The app root handles
  `commandPalette` for every route, so it opens over the panels, the
  viewer or a dialog. It lists `commandsAt(focusedContext)`: the commands
  some `CommandHandlers` above the focused widget handles, the window's
  and that place's, never one nothing would run; Vim's only while Vim keys
  are on. With nothing typed: the commands run from it lately
  (`RecentItems` under `ferryx.recentCommands`), then every command by
  `CommandSection`; typing ranks by `fuzzyMatch` (a subsequence, best
  alignment by dynamic programming: word starts, the prefix and runs earn,
  gaps cost; ties to the more recent, then the shorter label) over the
  label and, in another language, the English label too, shown beside it
  when that is what matched. A pick closes the palette, waits for the
  frame in which the focus is back, and invokes a `CommandIntent` at the
  place it was: the handler chain runs it as its key would.
- Jump to Folder (⌘G, Vim `gj`, `:z words`). `PanelCubit.onFolderShown`
  counts each folder on disk the user goes to (not the tabs a start
  restores, nor a folder read again in place) into `FolderFrecency`:
  zoxide's rank (a point a visit, all ranks scaled down once their sum
  passes 10 000), weighted by the last visit (×4 within the hour, ×2 the
  day, ×½ the week, ×¼ after), at most 1 000 folders, the least frecent
  pruned, written under `ferryx.folderFrecency` at most once per 2 s and
  on dispose, never into the preferences blob. A query matches zoxide's
  way (every word in order, case aside; the last as far right as it goes,
  and folders whose own name holds it rank first), the panel's own folder
  left out. Rows show the name and the folder it is in as `~/…`. Return
  opens in the active panel, ⌘Return in a new tab, ⌥Return in the other
  panel; a folder gone from disk leaves the list with a notice. `:z
  words` goes straight to the best match.
- Shelf (Add to Shelf ⌥⌘S / `ys`, show ⌃⌘S / `gs` / `:shelf`). An
  ordered set of items (`Shelf` of `ShelfItem`: the row, a cut mark, a
  missing mark) in `WorkspaceState`, shared by both panels and the Vim
  keys above. Session only: paths gathered for the task at hand go stale
  once the app closes, and an operation must not run on a list nobody
  remembers making. `ShelfStrip` sits between the panels and the key
  hints (`AnimatedSize`, so the panels give it room smoothly, at once
  under reduced motion): the count, the items as fixed-width chips in a
  lazy row (icon, name, folder, cut mark, take-off button), Clear, and
  Copy Here / Move Here into the active panel's folder through the
  operations (items already there or gone from disk stay out; moved ones
  leave the shelf). It shows with the first item and goes with the last.
  The strip is an `AppFocusArea` with a cursor: ← → Home End, Return shows
  the item in the active panel, Delete or Backspace takes it off, Esc
  goes back, and the hint strip shows those keys meanwhile; ⌃⌘S focuses
  it, or hides it from inside. Missing items are found by `stat` after
  operations and directory changes (debounced), drawn faint, and say so.
- Rename in an Editor (⌃⇧M, `cn`, `:names`). The names of the selection,
  else of every row shown but `..` (editing names as lines is for many at
  once; one has rename in place), as monospace text one per line. The
  field never wraps (it is as wide as its longest line inside a sideways
  scroll), and beside it lazy columns of line numbers, the names now and
  the problems follow its scroll row for row (a forced strut keeps every
  line one row). `checkNames` (pure) reads the text: a line kept exactly
  renames nothing, another is trimmed; empty, a `/`, `.`/`..`, a name on
  two lines, a name of the folder not being renamed (hidden ones too, from
  `peek`), extra or missing lines are errors, marked by their lines and
  summed up under them with the caret's line's message. Rename (⌘Return;
  Return is a new line) runs `RenameService.apply` once for every change;
  the core stages swaps through temporary names and puts an item that
  cannot land back under its own name. Esc asks before edits are lost.

### The integrated terminal

The user's shell below one panel's files, in a terminal tab, across both
panels, in their place, or over the whole window. One session per window
moves between these placements without replacing the PTY or emulator.

- **Core** (`ferryx_term`). `Session::spawn` resolves the shell (the
  settings' path or a name on `PATH`, checked, else `$SHELL`, the passwd
  shell, `/bin/zsh`, `/bin/bash`; `pwsh`, PowerShell, `cmd` on Windows),
  runs it as a login shell (`-zsh` as its name) in the panel's folder with
  `TERM=xterm-256color`, `COLORTERM=truecolor`, `TERM_PROGRAM=Ferryx`, and
  `LANG` set from the system's language when the environment names no
  locale (an app started from the Dock has none). Three threads: the reader
  (our own non-blocking duplicate of the master, waited on in 100 ms
  slices so a closing session never hangs it; portable-pty's writer is not
  used, as dropping it types a newline and EOF), the writer (keystrokes in
  order), and the pump: chunks gathered into batches (one per 10 ms at
  most while bytes flow, 64 KiB each, an echo after a pause at once), sent
  while the listener has credit (two batches; `terminal_ack` gives one
  back). Without credit the pump stops reading, the bounded channel fills
  and the kernel's buffer stops the program, as a real terminal does. The
  shell's state (`idle`: the terminal's foreground process group is the
  shell's; `folder`: `proc_pidinfo(PROC_PIDVNODEPATHINFO)` on macOS,
  `/proc/<pid>/cwd` on Linux) is probed 40 ms after output stops and every
  400 ms, and sent when it changes; a folder the interface asked for is
  reported as it spelled it (`/tmp`, not `/private/tmp`). `change_directory`
  types ` cd -- '<folder>'` and Return only when the shell is idle and
  elsewhere (single quotes, a leading space for the history; a name with a
  control character is never typed). `close` hangs up the shell and its
  foreground job; the pump reaps it, SIGKILL after a second. Windows:
  ConPTY names no foreground process and another process's folder is only
  in its PEB, so both stay unknown and the folder is never synchronised.
- **Bridge** (`api/terminal.rs`). `terminal_start` answers an id;
  `terminal_events(id)` is the session's own stream; `terminal_write`,
  `terminal_resize`, `terminal_ack` and `terminal_state` are sync, so
  keystrokes keep their order (a write only queues them for the writer).
- **Emulation** (`features/terminal`). `TerminalSessionCubit` owns the
  xterm.dart `Terminal` (scrollback from the settings, 10 000 lines by
  default) and lives as long as the window, so hiding the terminal keeps
  the shell and its output. The shell starts the first time the terminal is
  shown, once the view has measured itself. Output is decoded across
  batches (a chunked UTF-8 decoder) and parsed at most 16 KiB per turn of
  the event loop, later events held back meanwhile, so frames keep coming
  in a flood (debug JIT: `yes | head -n 200000` in about 200 ms, the
  longest stall about 18 ms); the batch is acknowledged after it is parsed.
  Repaints are the render object's, once a frame. The theme's surface,
  text and accent (the cursor, translucent so the letter shows), the
  selection colours (emphasized where the keys are, grey elsewhere) and
  `AppTerminalColors` (sixteen ANSI colours per brightness) make its
  colours; the selected monospace family (the platform default when empty)
  and size come from `TerminalPreferences` independently of the interface's
  text scale. Changing either updates the existing view and its cell
  measurements without replacing the session. The system monospace face
  remains a fallback for a missing font, with Nerd Font faces as fallbacks
  for prompt icons. An
  exit or a failed start shows a line under the emulator; Return or its
  button starts a new shell below the old output, the modes a program
  left on reset.
- **Keys**. Every key goes to the shell but the terminal's own commands
  (`CommandScope.terminal`: copy, paste, select all, clear, scroll a page;
  ⌘C ⌘V ⌘A ⌘K ⇧PgUp ⇧PgDn, Ctrl+Shift+C/V/A/K elsewhere, where Ctrl+C is
  the shell's), its menu key, its place (`ShortcutMap.terminalPlacement`),
  and the window's chords no program in a terminal is given
  (`Chord.reachesWindowFromTerminal`: those with ⌘ on macOS, those with
  Ctrl+Shift elsewhere). ⌘K is "Connect to Server" in the window but
  clears inside the terminal, as in Terminal.app: the terminal's keys are
  matched first. ⌘ chords the window does not bind are swallowed, never
  typed. On Windows and Linux the terminal's places are Ctrl+\` (whole
  window), Ctrl+Shift+↑/↓ and Ctrl+Shift+\`, as Ctrl+Alt is AltGr there.
- **Folder sync** (`FolderSync`). A terminal attached to one panel follows
  that panel; a terminal across the window follows the active panel.
  Panel to shell: when its panel's folder changes and the terminal is on screen, `cd`
  is typed if the shell waits at its prompt with nothing typed on its line
  (the cubit watches what the user types: Return, ⌃C, ⌃U, ⌃D clear the
  line, a program ending leaves a fresh prompt); a hidden terminal follows
  when it is shown again; a folder inside an archive is never sent. Shell
  to panel: when the shell comes back to its prompt in another folder than
  at its last prompt, its hosting panel opens it. While a `cd` the terminal
  typed is under way (until the shell reports it, or two seconds), the
  shell's folders are not sent back, so a panel moving quickly is never
  pulled back; the panel moving while a program runs is not undone when it
  ends. Known limit: a line continued with PS2 counts as clean.
- **In the window** (`features/panels`). `TerminalDock` keeps the place
  (`TerminalPlace`: hidden, overlapped, panel tab, panels hidden, full window),
  the host (`TerminalHost`: window, left, right), tab order/selection and height
  in lines. `PanelTerminal` is a presentation contract: terminal tabs do not
  create filesystem listings or alter `PanelCubit`'s file-tab model. The
  workspace supplies the view through the composition root and uses one
  `GlobalKey` and `FocusScopeNode` across moves, retaining the view state.
  `PanelTerminalBody` keeps covered file content or inactive terminal content
  mounted, offstage and excluded from focus and semantics. File actions are
  absent from the terminal's command scope; a modal shortcut boundary prevents
  panel Vim/search handlers from reading shell input. The workspace lays the
  panels and the terminal out in a `Stack` (the panels are unmounted while hidden, so hint mode never
  labels them), with a vertical `AppSplitter` between them (drag, or ↑ ↓,
  0, Home/End, Return, Esc; the panels keep a header, four rows and the
  footer). ⌃` (or NC's ⌃⌥↑) opens it below the active panel's files and gives it the keys, and
  when it has them, makes it a line taller; ⌃⇧` (or ⌃⌥↓) hides it from
  anywhere and gives the panel the keys (⌃` and ⌃⇧` come first on macOS
  because window managers such as Rectangle take ⌃⌥↑ and ⌃⌥↓); ⌃⌥O hides the panels over it and brings them back; ⌥⌘O
  takes the whole window (no key hints, no operation cards) and goes back
  where it was. The terminal bar's move button switches bottom/tab; its
  actions and tab context menu also move it to either panel or across the
  window. The Terminal tab has its own icon, reorders with file tabs and shares
  tab cycling, including Vim's `gt` / `gT` from the file list. Closing it hides
  the live session. The place, host, tab order/selection and height are saved
  (debounced) and restored; old preference files retain their window-wide host. The key hint strip shows the terminal's keys while it has
  them. Vim's `:term [command]` shows it and types the command at a clean
  prompt.

### Operations in the window

`WorkspaceOperationsController` owns the `OperationsService.progress`
subscription, card snapshots, titles, dismissal timers and question ids.
Its `ListenableBuilder` updates only the operation cards, without rebuilding
the workspace for each progress event. A card floats over the panels'
corner with its title, progress, speed, time left, pause and stop; a
successful card goes after three seconds, while failures stay for review.
A question opens `showQuestionDialog` once per operation/question pair;
an answer returned after disposal or after the question changed is ignored.
Disposal cancels the subscription and timers. Panels refresh through their
repository and operation subscriptions; completion also rechecks the shelf.
OperationsService retains the latest progress report from the bridge.
The panel consumes it when it receives the ID of a folder-size operation,
so completion before the start reply is still applied. Content comparisons
publish their result on completion and its operation owns the lifetime:
taking the result or forgetting the finished operation drops it.

### The desktop's own services

Quick Look, the share picker and dragging files to and from other
applications are what some desktops have and others lack, so they reach
the window only through `PlatformServices`, created in
`composeDependencies` for the platform and handed to `WorkspaceScreen`
by `routing.dart`. Features read `capabilities`, never the platform; the
composition root turns a missing capability into unavailable commands
(`unavailableCommandsFor`), which `ShortcutMap.forUser(unavailable:)`
unbinds and `isAvailable` leaves out of the row menu, the cheat sheet,
the hotkeys and the palette. The panels' side is `native_actions.dart`
(a part of the workspace) over the pure `quick_look_pick.dart` and
`drop_plan.dart`.

- **Font families**. `PlatformServices.monospaceFontFamilies` calls
  `fonts.monospaceFamilies` on `ferryx/platform`: AppKit's fixed-pitch faces
  on macOS, DirectWrite on Windows, Pango on Linux. The service returns
  sorted, unique family names, not individual styles. The composition root
  injects this loader into Settings; the terminal page reads it once per
  visit, adds the bundled Geist Mono and System choices, and previews the
  saved family and size. A failed read can be retried; an unavailable saved
  family remains selected rather than being erased from preferences.
- **Quick Look** (⌘Y; built-in neighboring preview uses ⇧⌘Y, Space outside
  Vim mode or `i` in Vim mode):
  `NativeServices.swift` in the runner owns a `QLPreviewPanel` (the window
  is its controller in the responder chain) fed with file paths and an
  index. The panel is ordered front without taking the keys, so the
  panel's cursor keeps them: while it is open the workspace follows the
  active panel's cubit, sends `quickLook.select` when only the cursor
  moved (an index computed from the cursor, nothing per row) and the whole
  list again when the rows, the selection, the tab or the side changed.
  Several selected rows are shown as the list, else the folder's items
  without `..`. Inside an archive the focused file (or the selected
  files) is taken out first through `extractToTemp`, up to 64 MB a member,
  with a counter so a slow extraction never overtakes a later move. The
  panel's preview key (Space outside Vim mode, `i` in Vim mode), Esc and
  ⌘Y close it (`PanelHooks.onEscape` before the panel's own Esc);
  when the user clicks the panel and it takes the keys, the runner sends ↑
  and ↓ back as `quickLook.step` and closes on Space, Esc and ⌘Y. Closing
  puts the focus back on the active panel.
- **Share** (⇧⌘S, the row menu's Share…, `:share`): the targets' URLs to
  `NSSharingServicePicker`, pointing at the cursor's row (keys) or where
  the menu opened (pointer), sent in Flutter's logical coordinates and
  turned into the view's own in Swift. Archive members are taken out
  first. Windows (`IDataTransferManagerInterop`) and Linux have none, so
  the command is hidden there.
- **Drag and drop.** Rows are `FileDragSource`s: a drag starts once the
  primary button has moved past the desktop's threshold (4 on macOS and
  Windows, 8 on GNOME), so clicks, ⇧-clicks and ⌘-clicks stay clicks; it
  takes the selection when the row is in it, else the row alone with the
  cursor moved there. The workspace builds a `FileDragRequest` (the paths,
  a `PanelDragPayload` map for drops in this window, a `FileDragImage`
  painted off screen: the icon with a count badge) and
  `SystemFileDrags` starts the desktop's session: one item per file for
  other applications, the picture on the first item only and a clear
  pixel on the others, the items registered together (1 000 files: about
  30 ms to register and 180 ms to start in a profile build, frames
  keep coming). Archive members travel as in-window data only (copy out).
  Drops land on `PlatformDropArea`, one `DropRegion` over the whole
  window, which hit-tests for the `FileDropTarget` under the pointer (a
  folder row or `..` over its panel) and asks it per move; another
  application's first file is read once per drag, every file on the drop.
  `planDrop` decides: into an archive or a folder into itself refused
  (the desktop's "not allowed"), the folder the items are in nothing, out
  of an archive an extraction, a key that forces an operation wins (the
  desktop leaves ⌥'s copy alone in the allowed set, and none for macOS's
  ⌘, a move), else one volume (`FileRepository.volumeOf`, the Rust
  `volume_id`, cached for the drag) moves and another copies. The spot
  lights up with the emphasized selection (`RowLook.dropTarget`) or the
  panel's `AppDropOutline`, and the drop starts an ordinary copy, move or
  extraction with its questions and progress card. A separate listenable
  feeds the action, count and destination to the preview so modifier changes
  leave the rows alone. Local drags also offer a temporary shelf target.
  `startFileDrag` completes when the desktop ends the session, including
  cancellation. A shelf drop uses the original rows and preserves cut marks.

**Why super_drag_and_drop.** It is the one package that both drags files
out and takes them in, with the operation's feedback, on macOS, Windows
and Linux, and that tells a drag of this window from another
application's (local data); `desktop_drop` only takes drops in, with no
feedback, so drags out would need three native implementations of our own
(an `NSDraggingSource`, OLE `DoDragDrop` with `CF_HDROP`, a GTK source).
It builds Rust through its own copy of cargokit; `cargokit_options.yaml`
at the root opts into its signed precompiled binaries. If their download
fails, it falls back to a source build. `macos/Podfile` pins the rustup stable
compiler for every Cargokit phase so Cargo cannot accidentally use Homebrew's
`rustc` with a different set of target libraries. Our crate, which publishes
no precompiled binaries, is always built by `rust_builder/`. Under
`flutter test` the plugin runs on a mock context, so widget tests need no
native library. The plugin stays inside
`platform_services`: features see `FileDragSource`, `FileDropTarget` and
the service.

## Operations stream: undo, compare and sync, checksums, duplicates

Find, checksums, duplicates and folder comparison use `TaskSession` in
their Cubits. It subscribes before launching, buffers up to 128 early
events until the returned task id can identify them, and replays matching
events in order. A new start, stop or close invalidates the previous run
immediately; an id returned later is cancelled. Stale results and failures
cannot replace the new state. Startup errors and an overflowing early
buffer explicitly fail the run; cleanup errors go to the Bloc observer.
Spotlight's reader also has a bounded queue (256 paths), whose receiver is
dropped on cancellation to release a blocked producer.

### Undo and redo (⌘Z, ⇧⌘Z; Vim `uu`, `U`; `:undo`, `:redo`)

The journal (`ferryx_ops::journal`) lives in the core: the `Runner` owns it,
and supported local operations record what they changed through their
`OpContext` (`record_created`, `record_moved`,
`record_overwritten`, `record`), whatever started it (a panel, a dialog,
the Vim register, a feature of another stream). Bridge calls that change
files themselves (inline and batch rename, new folder or file, links, a
saved checksum file) record through `tasks::record`. A step is a list of
`Change`s in the order they happened:

| Change | Undone by | The other way |
|---|---|---|
| `Created` (a copy, a new folder, an archive, an extraction) | moving it to the trash | putting it back |
| `Moved` (a move, a rename) | the move back (a rename, across volumes a copy and a delete) | the move again |
| `Trashed` (with the trash's receipt) | putting it back | trashing it again |
| `FolderRemoved` (a move emptied it) | making it again | removing it when empty |
| `MoveFolderCreated` (a move needed it) | removing it when empty | making it again |
| `Overwritten` | nothing: its contents are gone | nothing |

Undoing walks the step last change first and records what it did as the
redo step (`Journal::finish_walk`); redo is the same walk over that.
Created items go to the trash; overwritten contents have no backup and
cannot be restored. A copy records only the topmost item it made
(its contents need no separate record); a merge records each item it made
inside the folder that was there. Across volumes each file or link becomes a `Moved` record only
after its source is removed; emptied source folders get `FolderRemoved`
records after their children. The destinations created for a move are
recorded individually and removed only when empty. Undo recreates the
source folders before moving files back, including after a skip, error or
cancellation. Replacements and files added to those folders stay put.
Names that swapped (a batch rename) go back through temporary names. A
step keeps up to 200 000 changes, beyond that it is on record as too big
to undo; undo and redo share limits of 200 000 retained changes, 64 MiB of
retained allocations and 100 steps. Accounting includes owned paths/strings and change-vector
capacity. Old steps are evicted; an oversized single step becomes a truncated
marker instead of offering incomplete undo. Recorder overflow releases its
tracking allocations. The history stays in memory for the process lifetime;
a new step empties redo. Permanent deletion and server operations are
never recorded.

Before a walk, `undo::check` compares every change with the disk. It
blocks missing items, occupied destinations and unavailable Trash restores.
It also blocks an item whose identity no longer matches its creation or
move record. Size/time changes and overwrites are warnings.
The walk rechecks identity before mutation, carries it through
same-volume moves and staging, and
records new identities when a cross-volume move copies entries. Identity
checks concern each recorded entry (the root of a recorded directory),
with a narrow race between a native check and a path-based filesystem
mutation. Directory contents can change independently. The panels ask
`OperationsService.checkStep`, then walk at once when nothing is in the
way, or show `UndoDialog` with each issue by path: "Undo the rest" or, when
nothing is left, "Forget Step". A walk is an operation (`OpKind.undo` /
`redo`) with a card titled by the step ("Undo Move of 3 items");
`OperationsService.journal` brings what undo and redo would do next
(`JournalChanged` events), and the panel menu names it or greys it.

The trash keeps a receipt per item (`ferryx_vfs::trash`): on macOS
`NSFileManager trashItemAtURL:resultingItemURL:` names the item's place in
the Trash and putting back is a rename (Finder's own Put Back does not know
such items); on Linux (the freedesktop trash) and Windows the `trash`
crate's listing finds the item by its original path and deletion time and
`restore_all` puts it back. Elsewhere `put_back_supported` is false and the
check says so. A completed batch records all successful moves or restores
before asking about individual failures, so stopping keeps their inverses.

### Compare Folders (⇧F2, `:compare`, `:compare!`)

Pure Dart over the listings the panels hold (`compareFolderEntries` in the
panels feature): a file or folder on one side only is selected there; of
two files of one name the newer (times within a second agree), both when
the times agree and the sizes do not; folders on both sides are left
alone; a file against a folder selects both. Names pair as the active
panel sorts them: exactly, then ignoring case unless the collation is
case-sensitive. With Settings → General → "Compare the contents of files
of the same size" (or `:compare!`), those files are compared byte for byte
in the core as an operation (`OpKind.compareContents`, a card with
progress and Stop); when it ends `takeContentDifferences` names the pairs
that differ and the panels add them to the selection, if they still show
the same folders.

### Synchronize Folders (⌥⇧F2, `:synchronize`; `:sync` stays Sync Panels)

`sync_feature`: the two folders (prefilled from the panels), the options
(subfolders, contents, two seconds of time tolerance for FAT, hidden
files, a mask for files, the direction and, one way only, deleting what
the source lacks), Compare. `ferryx_ops::sync::compare` walks both trees a
folder at a time, pairs names (exactly, then ignoring case; Unicode forms
are one name) and sends rows as it goes (`CompareProgress`, ≤ 500 rows or
80 ms an event): memory holds one folder of the walk; a hundred thousand
rows live in Dart as one append-only list with one byte of action each.
Each row starts with a suggested action (`defaultAction`: both ways what
is alone or newer crosses; one way the source wins, a newer file on the
target side is left for the user, deletions only with the option). The
table (`AppRowList`) is virtual: ↑ ↓ and ⇧ select, Space walks a row's
actions (several rows follow the first), → ← send rows to a side,
Backspace leaves them, a click on the action walks it, the menu offers
every action. Filters show left-only, right-only, newer, different,
identical rows, each with its count. Synchronize asks first (copies,
bytes, files replaced, items to the trash; destructive when deleting) and
runs `run_sync` as an operation: copies both ways through the copy runner
(attributes and verification as the preferences say), then deletions to
the trash; an item changed since the comparison is asked about, never
overwritten blindly. Changing the roots or comparison settings invalidates
the scan and any pending confirmation. Unreadable branches are excluded,
and a scan with read errors cannot submit deletions. At deletion the core
rechecks the opposite root and the missing entry. A recursive folder row
can only remove the same, still-empty directory. A changed source requires
a new comparison. The step is undoable. The options are kept in
`Preferences.compareOptions`.

### Checksums (⌃⌘H, `:checksum [sha256|sha1|md5|blake3]`)

`checksums_feature`: the targets (folders walked, optionally into
subfolders) are listed first, then hashed on a few workers
(`hashing::parallel`, 1 MiB buffers, cancellable; a BLAKE3 of 64 MiB or
more is read 16 MiB at a time, the next part while one is hashed on every
core: 2 GiB in 0.39 s against 1.37 s on one. Never mapped into memory: a
file cut short by another program meanwhile would bring the app down) as
`ChecksumProgress` events; the table shows the hash in monospace, a
pasted expected hash lights its row, ⌘C copies the selected hashes,
"Save Checksum File…" writes the GNU form (`hash  name`, names relative
to the folder, escaped when they hold a backslash or a line break) and
is undoable. A single
checksum file (`*.sha256`, `SHA256SUMS`, `*.md5`, `*.b3`…, GNU and BSD
lines) is checked instead: OK, mismatch, missing, with a summary.

### Find Duplicates (⇧⌘F, `:dupes`)

`duplicates_feature`: the active folder (and the other panel's on
request), a minimum size, a mask, hidden files. `ferryx_ops::duplicates`
walks without following links, keeps sizes seen twice, folds hard links to
one inode (and overlapping folders) into one file, then settles the
candidates a chunk at a time, the largest first: the first 16 KB hashed,
then the last 16 KB of files over 32 KB, and what still matches read on
past its start (two files compared byte for byte up to the first
difference, more hashed with BLAKE3), each group sent as it is settled.
Rows are grouped (size × copies, space to free); Space marks, "Mark"
keeps the newest, the oldest or the shortest path of each group; Move to
Trash goes through the operations runner, so ⌘Z puts the files back; a
group with every copy marked is warned about.

Streamed duplicate groups use immutable persistent AVL snapshots ordered by
wasted bytes and arrival sequence. Subtree group/row counts provide indexed
lazy list views without inserting into or flattening the whole accumulated
result per batch. Group iteration is linear. Row identity is remapped across
insertions by the shared `AppRowListController.remapRows`, preserving selected
files, lead and range anchor with one notification.

## Network locations

A panel's tab can be a folder on a server: SFTP, FTP and FTPS (explicit
TLS, `AUTH TLS` and `PROT P`), WebDAV over HTTP and HTTPS. Connect to
Server (⌘K; in the terminal ⌘K stays Clear) takes an address
(`sftp://user@host:port/folder`, `ftp://`, `ftps://`, `dav://`, `davs://`,
`http://`, `https://`) or a saved server (name, protocol, host, port,
user, start folder, how SFTP logs in); Go To (F1/F2) lists the saved
servers, Go to Folder and `:connect`/`:cd` take an address, Disconnect
(the panel menu, `:disconnect`) closes the active tab's server.

### Crates

The network protocols use Rust implementations, without OpenSSL or
libssh2. `ring` supplies C and assembly cryptography for rustls and russh;
certificate verification and credential storage use platform services.

| Crate | Why | Licence |
|-------|-----|---------|
| `russh` 0.63, `russh-sftp` 2 | SSH and SFTP v3 in Rust (the client side of Warp's and many servers'), async on tokio; `ring` and `rsa` features only, so no aws-lc. Maintained, frequent releases. | Apache-2.0 |
| `suppaftp` 6.3 | FTP and explicit FTPS, sync API, rustls through `RustlsConnector`; `MLSD`/`MLST`/`FEAT`. The sync API is wrapped so a stop cuts it short (`remote::blocking`). | MIT or Apache-2.0 |
| `reqwest` 0.12, `quick-xml` 0.38 | WebDAV's HTTP (streamed bodies, rustls, no native-tls) and its `PROPFIND` XML. | MIT or Apache-2.0; MIT |
| `rustls` 0.23 + `rustls-platform-verifier` 0.6 | TLS for FTPS and HTTPS, certificates checked against the system's roots and policy (Keychain, CryptoAPI, the distribution's store). | Apache-2.0, ISC or MIT |
| `keyring` 3.6 | Passwords in the macOS Keychain, Windows Credential Manager, the Secret Service (pure-Rust `zbus`, no libdbus). | MIT or Apache-2.0 |
| `tokio` 1 | The runtime of russh and reqwest: two workers owned by the core (`remote::runtime`). | MIT |
| `dav-server`, `rcgen`, `hyper` (tests only) | The in-process WebDAV server and the test certificate authority. | Apache-2.0; MIT or Apache-2.0 |

The workspace declares `rust-version = "1.85"`, but that is not a verified
minimum for the current dependency graph. In the checked-in lockfile,
`unrar-rs` pulls in `ppmd-turbo` 0.2.0 and `reedsolomon-rs` 0.4.11, both
declaring Rust 1.97.1. Use current rustup stable, as cargokit and CI do;
Rust 1.85 is insufficient for this lockfile.

### Locations and keys

`Location.remote(server:, path:)`: `server` is the server's key,
`scheme://user@host:port` (the user percent-encoded, the port always
there), made by the core (`server_key`, `parse_server_address`), never
by Dart, so both sides agree on it; `path` is absolute on the server. It
saves as `remote:<key>#<path>`, shows as `sftp://user@host/path`
(`Location.display`), its root crumb as `user@host` with the server's
icon. Native-only features check the location: a command that works on
this computer alone says so (`networkNotOnServer`) or is hidden from the
row and panel menus. A folder on a server never reaches the terminal (it
does not follow), Jump to Folder (not counted) or the undo journal
(network operations run with `Journaling::Off`).

### The core (`ferryx_vfs::remote`)

- `RemoteFs` is the one trait (list, stat, byte ranges, streamed reads and
  writes with a `Stop`, mkdir, rename, delete, set a file's time where the
  protocol can, a server-side copy for WebDAV, reconnect, close, reap
  idle): `SftpFs` (one SSH connection with one SFTP session that every
  call shares; 16 requests of 64 KiB in flight both ways; keepalive every
  30 s), `FtpFs` (a pool of up to 3 control connections, one transfer
  each; idle ones closed after a minute; `MLSD`, else `LIST` read as Unix,
  DOS or MLSx lines; passive mode with the NAT workaround, `EPSV` over
  IPv6), `DavFs` (`PROPFIND` depth 1, ranged `GET`, streamed `PUT`,
  `MKCOL`, `MOVE`/`COPY` without overwrite, `DELETE`).
- `connection` keeps the servers open by key; one connection attempt per
  key at a time; a server is `Connected`, `Lost` (the next call opens it
  again with the credentials kept for the run, no question) or `Closed`;
  the changes go out as `ConnectionChanged` events. A reaper closes idle
  FTP connections.
- Every wait has a deadline (connect 20 s, a request 30 s) and a `Stop`
  asked every 40–50 ms, so a cancel ends it at once: async calls through
  `runtime::run`; FTP's blocking calls through `blocking` (connection
  attempts on a thread of their own, a call watched by a thread that
  shuts its socket on a stop, data sockets read in 50 ms slices); SFTP
  requests fail as soon as the SSH connection ends instead of at their
  deadline.
- Errors are `VfsError` kinds the interface words (`AuthFailed`,
  `HostUnreachable`, `TimedOut`, `HostKeyUnknown`, `HostKeyChanged`,
  `ConnectionLost`, `NotConnected`, `CertificateInvalid`, and the file
  kinds); the message carries the detail only (the server, the path, the
  known_hosts line).

### Security

- Host keys are checked against `~/.ssh/known_hosts` and Ferryx's own
  file (`~/Library/Application Support/Ferryx/known_hosts`,
  `%APPDATA%\Ferryx\known_hosts`, `$XDG_CONFIG_HOME/ferryx/known_hosts`):
  hashed names, `[host]:port`, patterns and negations; a `@revoked` key is
  refused, `@cert-authority` lines are left aside (host certificates are
  not checked against them). An unknown key asks the
  user with its SHA256 fingerprint (Return is Cancel, never Trust); a
  trusted one may be remembered in Ferryx's file only. A changed or
  revoked key is refused before any password goes out, with an alarm that
  names the known_hosts line and offers no way past it: the old line must
  be removed by hand.
- Passwords and key passphrases go to the system keychain (service
  `Ferryx`; the account is the server key, or `passphrase:<key path>`)
  only when the user ticks Remember; a refused one kept there is asked
  again and replaced. They never go into the preferences (a saved server
  has no password field; recent addresses are kept without one), the
  logs or an event; a password typed into an address is used once. For
  the run, a connection keeps its password in memory to log in again
  after a drop.
- SFTP logs in as OpenSSH does: the agent's keys (`SSH_AUTH_SOCK`, the
  OpenSSH agent's pipe on Windows), the default key files (a passphrase
  asked), the server's prompts (keyboard-interactive), a password.
- FTPS and HTTPS verify certificates with the system's roots; a failure is
  `CertificateInvalid`, never a prompt to accept. Plain FTP and HTTP work
  but say they are not encrypted: a note in Connect to Server and the
  editor, an open lock in an orange capsule in the panel's footer.

### Listings, questions, operations

- `open_listing` reads a server's folder like a disk's (sorted in the
  core, the `..` row, hidden items filtered); nothing watches it: a panel
  reads it again on ⌘R, after an operation that touched the server, and
  on Reconnect. A newer read of a tab replaces an older one still waiting
  (`Cancelled`, which the panel ignores). A tab restored on a server at
  start waits, not connected, with Reconnect in its error strip and its
  footer: nothing asks for a password at start. Going to a server that is
  not connected connects first (with its saved way of logging in); a
  disconnected server sends its tabs back to their last folder on disk.
- A connection's questions (`NetworkQuestion` events: host key, password,
  passphrase, the server's prompts) wait in the core for
  `answer_network_question`; `NetworkPromptHost` shows them one at a time.
  A question its connection gave up on (cancelled, disconnected) is
  withdrawn (`NetworkQuestionWithdrawn`) and its dialog closes.
- `start_network_operation` runs `ferryx_ops::transfer` as an operation
  with its card, pause, cancel and questions: copy and move between the
  disk and a server or two servers (streams, no temporary file; a file cut
  short is removed; modification times kept where the protocol can set
  them: SFTP, FTP with `MFMT`), a move within one server is a rename, a
  copy within WebDAV is the server's own; delete (a server has no trash:
  F8 always asks, and says so); folder sizes. Its sources and destination
  are named `<server key><path>`, so a panel knows which of its tabs to
  read again.
- FTP/FTPS source scans list each selected parent once and reuse its
  metadata for sibling sources. This snapshot belongs only to the scan;
  later operations read fresh metadata. A WebDAV upload is aborted and
  joined on cancellation or timeout before transfer cleanup removes the
  incomplete destination.
- Opening a file on a server (Return, Open) copies it to a temporary
  folder of its own and opens that copy; a notice says that changes stay
  in the copy (nothing is sent back). F3 reads byte ranges from the
  server.

What works on a server: browsing, the viewer, open (a copy), copy, move,
rename, new folder and file, delete, folder sizes, Compare Folders (by
names, sizes and dates), drag and drop between the panels, favorites and
marks. What does not (a notice says so): the terminal, Quick Look, Share,
Open With, Show in Finder, the trash, attributes, links, compress and
extract, checksums, duplicates, synchronize, flat view, Finder tags,
batch rename and the names editor, the shelf, Find Files.

## Start-up

`main.dart` → `starter()` (error zone, bloc observer; `configureWindow()`
picks the `WindowFrame`) → `AppBootstrap` → `composeDependencies()` (bridge
init, preferences, the file repository and the services) → `AppScopes` →
`FerryxApp` (router, theme, locale, global shortcuts). `WindowStateSaver`
starts before `showWindow` applies the saved frame. A failure shows
`InitializationFailedScreen` with retry; the `ResourceDisposer` rolls back
partially created resources in reverse order, including a failure while
handing completed dependencies to the UI. Repeated retry clicks share one
in-flight bootstrap. The logger and successfully initialized Rust bridge
survive a failed attempt; per-attempt listeners and services are disposed.

`AppLifecycle` handles cancelable close and quit requests. It asks the
workspace and window saver for their current state and waits for the
preferences write before allowing exit. A write failure keeps the app open
and asks the user to retry after checking storage.

## Tests

- Rust: unit tests per crate; `ferryx_api/tests/api_flow.rs` runs the
  bridge end to end, `archives_flow.rs`, `flat_flow.rs` and
  `tags_flow.rs` the archives' passwords and Extract To, flat views and
  Finder tags. The archive tests write every format they read (a stored
  RAR5 and an ISO with Joliet names by hand); ignored tests time large
  archives, a flat walk of a big tree (`FERRYX_FLAT_BENCH=~/Library`), tag
  reading, a live Spotlight search, copies (`copy_bench`: a clone of a
  big file, a copy, many small files), moves through a runner with what
  its listener is sent (`move_bench`), recording moves (`record_bench`),
  folder sizes (`FERRYX_SIZES_BENCH=/Applications`, `sizes_bench`), single
  stats (`stat_bench`) and a batch-rename preview of 10 000 files.
- Dart: cubit tests (`bloc_test`, `mocktail`) in the panels, viewer,
  find and terminal features; widget tests in the settings feature, the
  component library and the terminal (its keys on macOS and Linux, the end
  notice, the menu) and the workspace with a fake terminal (its places,
  focus, height, folder sync, `:term`); unit tests in shortcuts,
  preferences_service, monitoring and `FolderSync`; a flood test (200 000
  lines through the cubit); `terminal_service` runs a real `/bin/sh`
  through the host library (`make core`). `workspace_native_test` drives
  the window against `FakePlatformServices` (Quick Look following the
  cursor, Share's anchor, drags past the threshold, drops planned and
  started); `drop_plan_test` and `quick_look_pick_test` cover the pure
  rules; `platform_services_test` the channel both ways.
  The panels' `panel_view_vim_test` drives a panel with simulated keys
  through the real shortcut map (`5j`, `v`, `/`, `:`, `f`, marks, the
  register hooks), `vim_keys_test` the count and pending-key parser.
  `test/support/workspace_harness.dart` pumps the whole window over
  folders in memory; the jump, shelf and names-editor tests drive it with
  keys. The palette's tests run a command from it through a real chain;
  `app_quick_picker_test` covers the picker's keys and virtualization.
- Document engines: `features/viewer/test/document_smoke_test.dart` opens
  generated EPUB, FB2/FBZ/FB2.zip, MOBI 6, KF8/AZW3, CBZ and PDF, plus a
  small original DjVu artwork fixture. It checks real text layout, native
  page pixels, navigation, malformed input and fixed/vertical EPUB refusal.
  It also decodes large comic scans through the actual image provider to
  check both pixel and side limits. `document_preview_smoke_test` exercises
  real EPUB/PDF views, mouse/keyboard navigation, refresh and closing during
  navigation, including a narrow dark Russian UI at double text scale.
  Native build hooks run for these host tests. Passing them does not establish
  packaged-app loading on every target; release smoke checks must open a
  document in the built application too.
- `test/app/` keeps the code to its rules: no Mac glyph or key name in a
  literal (`key_labels_test`), no hairline drawn by Flutter's own borders
  (`hairline_sources_test`), no method or function that builds widgets
  (`widget_helpers_test`), the window frame per platform
  (`window_frame_test`), the window's place on the screens
  (`window_state_test`).
- Operations stream: `ferryx_api/tests/operations_flow.rs` runs move →
  undo → redo, copy and trash undone through the trash (where the desktop
  can put back), renames with swaps, a taken place reported before undo,
  a comparison and a synchronization, content pairs, checksums with a
  check, duplicates; unit tests sit with `journal`, `undo`, `sync`,
  `checksum`, `duplicates`, `hashing` and `trash`. Dart: cubit and widget
  tests in the sync, checksums and duplicates features (the table's keys),
  `folder_compare_test` and `undo_dialog_test` in the panels,
  `app_row_list_test` in the component library.
- Network: `cargo run -p ferryx_test_servers --bin serve` runs the
  three test servers on 127.0.0.1 over folders of a few files (user `me`,
  password `secret`) and prints the FTP commands it gets, to try the
  network locations by hand.
- Network: in-process servers (`ferryx_test_servers`: russh's server with
  russh-sftp's handler, an FTP server of its own with `MLSD` on or off,
  explicit TLS and connections cut or hung after so many bytes,
  dav-server over hyper with Basic auth and TLS from an rcgen CA), so no
  test needs a network. `ferryx_vfs/tests/remote_*.rs`: host keys
  unknown, trusted, remembered, changed (refused without a question),
  wrong passwords asked again and kept in a keychain stand-in, key files
  with and without a passphrase, keyboard-interactive, certificates not
  trusted, names in many scripts, a server without `MLSD`, a connection
  dropped mid-read (reconnected after), a stop during a silent greeting
  and a hung transfer (ended within a poll), 10 000 items listed (≈60 ms
  over SFTP and FTP, ≈110 ms over WebDAV on loopback);
  `ferryx_ops/tests/transfer_flow.rs`: a tree both ways with its times,
  server to server and moves, conflicts, a drop mid-copy tried again, a
  cancel that takes the part away, deletes and sizes, a WebDAV copy made
  on the server; `ferryx_api/tests/network_flow.rs`
  the bridge end to end. Dart: `ConnectCubit`, the dialogs and the prompt
  host (Return never trusts a key; a withdrawn question closes), the
  panel on a server (`network_panel_test`, `network_panel_view_test`:
  waiting at start, Reconnect, given up quietly, a replaced read, a
  disconnect, refresh after an operation, sizes, rename), the drop rules,
  the bridge mapping, and `network_service` against the host library
  (addresses, keys, an unreachable port, a cancel).

## Known gaps

- No extended-attributes or process-list virtual file systems; archives
  are read-only, and a rar set of several volumes lists its first
  volume's members only.
- Closing text/hex or ordinary image Preview does not yet cancel a byte-range
  archive member decode already running in the core. Document Preview has
  separate cancellable staging; its Pagecraft decoder is closed before its
  temporary file is released.
- Servers: a file opened from a server is a copy (edits are not sent
  back); nothing on a server is undone; no flat view, Find Files,
  checksums or synchronize there; WebDAV logs in with Basic auth only (no
  Digest, NTLM or OAuth) and keeps no modification times; FTP's viewer
  opens a transfer per window it reads; SFTP's agent on Windows is the
  OpenSSH agent's pipe only (not Pageant); no SSH jump hosts, no
  `~/.ssh/config` aliases, no client certificates for FTPS or HTTPS; the
  panels poll no server for changes (⌘R reads again).
- The terminal: one session per window; no search in its scrollback;
  NC's "paste the file name into the terminal" (⌃⌥↩) is not there yet; on
  Windows the folder is not synchronised (see above).
- Finder tags have no list column of their own yet (the dots and the
  tip carry them); a flat view sees changes deeper than its folder made
  by other programs only on ⌘R.
- Scroll-only keys (⌥Home, ⌥End, ⌥PgUp, ⌥PgDn) move the cursor as the plain
  keys do.
- Local Copy writes file URIs through `PlatformServices`. Copy Names and
  Copy Full Paths write text. Paste checks the entire list before submitting
  a job. Archive members drag only within the window. Windows drops follow
  the volumes because the drag plugin omits Ctrl and Shift. Quick Look and
  Share are macOS-only.
- Editors launch through the desktop. External tool configuration is saved.
  Tool launch and terminal execution are unavailable.
- CI checks the Windows and Linux builds. The `macos-release` job builds
  and launches the universal macOS app and checks packaged previews.
  The app is signed ad hoc and has no notarisation.
- Undo cannot bring back what was overwritten (it is reported, and left
  as it is) or deleted for good; the journal lives as long as the app.
  Items Ferryx trashes on macOS have no Finder Put Back.
- Hard links are folded into one file by inode on Unix only.

Compare Folders and Synchronize Folders pair literal names first. The panel
uses the core's comparison keys for non-ASCII names. Both paths only match
remaining keys that are unique on each side and keep the actual filenames.

Duplicate groups carry opaque file versions derived from identity, length
and modification time. Before trashing, the dialog checks every file in
each affected group, including retained copies. The operation checks selected
versions again at the trash step. The dialog removes rows on success and
reruns the original query on a partial result or cancellation.

## Named workspaces, search tabs, comparison and thumbnails

`SavedProfiles<T>` in preferences_service stores explicitly named, versioned
collections under separate SideStorage keys. It validates bounds and duplicate
names, serializes writes, and publishes only successful writes. The component
library's `AppNamedItemsDialog` shares keyboard-accessible create, replace,
rename, remove and open behavior. Workspaces capture SavedPanel states and
layout/terminal placement, never processes or credentials. Restoration retires
old listings/search tasks, blocks navigation during replacement and suppresses
partial snapshots. The live terminal session and file operations stay independent.

Saved searches hold `FindRequest`, including optional relative modification age.
The operations service converts it to an absolute cutoff on each run. Rust
applies the cutoff both to traversal and Spotlight candidates. Search result
tabs own TaskSessions and generation/revision guards; FileEntry.folder carries
the relative folder and locationOf resolves the actual path. Sorting reuses
Rust's core comparator over supplied metadata, without filesystem restats.
While a query restarts, sorting keeps the displayed results until the
replacement is ready. Search tabs cannot also enter Flat view.
Removing a condition replaces just that tab's query and clears its saved
label. The old task is detached synchronously before starting the next run.
Queries are saved instead of stale result lists; reopening reruns them. The
10,000-hit cap cancels native work and is visible in the toolbar. Explicit
refresh and application file-operation completion rerun queries; no recursive
watcher is installed for arbitrary roots.

File comparison is routed by the composition root; panels pass only a pair of
Locations. FileDiffCubit bounds repository reads before an isolate performs a
line-token Myers diff with a deadline. Aligned lazy columns share vertical
scrolling and keep horizontal scrolling independent. Byte equality is distinct
from line-ending/BOM-normalized display equality. No comparison path writes files.

`ViewMode.thumbnails` uses a lazy row-major grid and PanelGeometry.columnsPerRow
for cursor navigation. It is a separate per-tab choice (layoutIndex -1), and can
also be selected in editable presets. Panels depend only on ThumbnailProvider's
domain lease interface; the composition root injects thumbnail_service. The
service handles native image/PDF decoding through repository leases and
Pagecraft: two concurrent jobs, shared/refcounted requests, queued cancellation,
256 cached results and an 8 MiB encoded-byte LRU, cleared on memory pressure.
Keys include location, size, modification time and target pixel width; negative
results are cached too. Sources over 64 MiB and nonnative locations retain icons.
No preview files are downloaded merely by browsing remote/archive directories.

### Keyboard state boundaries

PanelView retires counts, character waits and shared sequence prefixes when
focus, active tab or folder changes. CommandHandlers.onInvoked observes handled
commands from the focused scope through the handler's owner, so a window command
also finishes local Vim input. Only character-taking commands keep their wait.
Modifiers are not find targets; nontext navigation cancels the wait and continues
to shortcuts. A modified key in `/` search continues to the window. Escape in
ordinary browsing clears search, then selection, then leaves Flat view.

Command-line completion serializes source requests, guards edits with revisions
and coalesces repeated Tab/Shift+Tab steps. Late results cannot replace typed text;
history keeps its unfinished draft. Blur does not request the old panel's focus;
rename restores focus on submission before I/O, never after a slow write.

ShortcutMap.conflicts compares effective desktop modifiers within overlapping
scopes. Primary and Control must be resolved before checking Windows/Linux
bindings; the settings warning and regression matrix use these semantics.

Vim's `vimBlockPrevious` / `vimBlockNext` (`{` / `}`) use
`PanelCubit.moveBlock`: boundaries start at the first non-parent row and
stand `geometry.rowsPerPage` apart. A backward motion inside a block reaches
its start; from a boundary it reaches the previous one. Explicit counts
span boundaries arithmetically, clamped to the shown items, with no wrapping
or redundant scroll requests at an end. From `..`, forward reaches the
first item and backward stays put. Target calculation is O(1), independent
of listing length, and calls the existing cursor path (which applies Visual
ranges). It reads no files. Sort and filtering are already reflected in
`PanelTabState.rows`; geometry covers List, Brief and thumbnail layouts.
`firstItemIndex`, `itemCount` and `cursorPosition` keep block and footer
numbering consistent. A capacity-only `screenItems` listenable updates hints
on resize without emitting file state or reacting to scroll offset changes.
The Vim footer replaces the item total with a
localized position/total, adding `+` for capped Flat results. Block hints
appear only for multi-screen browsing; tab, editing and selection contexts
retain their priorities. Default chords are Vim-only and share the existing
shifted bracket/brace event normalization and input guards.

### Interface motion

Shared motion lives in component_library: AppMotion.short (160 ms),
AppMotion.quick (100 ms exits), easeOutCubic and a 6 px settling distance for
floating dialogs/pickers. AppDialogRoute is used by showAppDialog and DialogPage;
AppPage fades full-window viewer/comparison routes without moving window chrome.
Menus/popovers fade at their anchors. All durations resolve through context.motion
and transitions also observe runtime changes to MediaQuery.disableAnimations.

AppPresence fades optional surfaces and can reveal their extent. Outgoing
content loses pointer input, focus and semantics immediately, then unmounts after
the exit; maintained hidden content has its tickers muted. It never uses two
copies of a live view. Terminal and preview hosts retain closing content only
when hidden: a move to another host releases the old GlobalKey in the same frame.
The terminal session, viewer and file-list state therefore survive reparenting.
Search/error/tab/hint bars, the shelf and operation overlays share this primitive.
Bottom-anchored cards reveal upward so their bounds stay inside their source pane.

AppSplitView keeps both file panes mounted and animates only a change between
one/two panes. Divider dragging and window resizing remain immediate. Closing
panes retain a readable layout extent behind a clip, preventing narrow-layout
overflow during the animation. List rows, cursor moves and progress events do
not start surface transitions. Widget tests exercise intermediate frames,
reversal, focus exclusion, reduced motion and live-view moves between hosts.

File cursor reveals share `AppScrollReveal`. Requests coalesce after layout
and read the latest cursor; near targets use the shared 160 ms curve, with
100 ms retargets, while moves beyond one viewport jump directly. Futures
carry a generation so interruption never clears a newer destination. A
reversal into the current viewport stops the old animation. Native user
scroll notifications drop pending keyboard reveals; wheel, trackpad and
scrollbar motion keep Flutter's own activities. Initial layout, a different
tab/folder and changed geometry reveal immediately. Rows observe changes to
Reduce Motion and finish an active keyboard reveal without waiting for it.
Focus/color changes alone do not reveal a manually scrolled cursor.

Brief widths and their prefix offsets are cached by geometry. Uniform widths
use `itemExtent`; measured widths retain `itemExtentBuilder`. Cursor ranges
use O(1) prefix lookup and animation geometry uses O(log n) binary search,
with no per-frame scans or name measurements. The three views retain lazy
rows, their existing selection logic and scroll-controller ownership.

### Failed navigation

Native listing reads preserve the OS error kind and path: existence and access
checks must not collapse into `is_dir == false`. PanelCubit keeps the current
listing, cursor, marks, query and history position until a replacement read
succeeds. Search tasks are retired only on success. Per-tab request tokens and
tab-id lookup discard superseded navigation/refresh results after moves or closes.
`failedLocation` belongs to the current error; Retry opens that target, while
Esc/the close button clears the message and returns focus to the file rows.

Expected path/access errors are informational log records without a stack.
Unexpected read failures keep the original error/stack in diagnostics, clear the
loading state and expose a typed I/O error with the target path in the view.
