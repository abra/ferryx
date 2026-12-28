<p align="center"><img src="brand/ferryx-256.png" width="128" height="128" alt="Ferryx"></p>

# Ferryx

A desktop file manager built for the keyboard, with two panels and tabs.
Browse local folders, archives and servers; preview documents; run file
operations in the background; keep a terminal beside your files.

For **macOS, Windows and Linux**, with an **English or Russian** interface,
light and dark themes, and platform-specific controls.

[Get started](#get-started) · [Panels](#panels-and-navigation) ·
[Files](#file-operations) · [Archives](#archives) · [Preview](#preview) ·
[Terminal](#terminal) · [Servers](#servers) ·
[Keyboard and Vim](#keyboard-and-vim) · [Settings](#settings)

![Ferryx on macOS in the Balanced light theme, with two file panels, tabs and contextual keyboard hints](docs/screenshots/ferryx-macos.png)

## Get started

1. Open a folder in each panel. **Tab** switches between them.
2. Mark files, then use **F5** to copy or **F6** to move them to the other panel.
   With nothing marked, the operation uses the current file.
3. Press **Space** to preview a file, or **i** in Vim mode.
4. Use **Commands** in the panel header to find an action and **Shortcuts**
   below the panels to see its keys.

The cursor and marked selection are separate: arrows move the cursor without
changing marks. **Insert** (or **Option+Space** on macOS) marks a file and
moves down. In Vim mode, **Space marks files** instead of opening Preview.

Shortcuts below use macOS defaults unless a Windows/Linux alternative is
shown. Your current bindings are always available in **Settings → Hotkeys**.

## Panels and navigation

Each panel keeps its own tabs, history, sorting and view mode. Panels sit
beside each other in a wide window and stack in a tall one; **⌥⌘P** or
Settings → Panels fixes the arrangement you prefer.

If a folder cannot be opened, the current files and marks stay in place.
**Retry** tries the requested folder again; **Esc** or the message's close
button dismisses the error without clearing marks.

Local names outside Unicode are omitted from listings and file search
results. The folder's status bar marks this when such names are present.
Transfers to a server report an error for folders containing these names.

An accent outline identifies the area receiving keyboard input: a file
panel, the terminal or preview. It follows focus after a click or Tab;
opening a menu keeps the last area indicated. In file panels it surrounds
the files, starting below the column headings and ending above the bottom
status bar. The path, toolbar and tabs sit above the outline.
Tabs show selection with their normal platform colors, without a blue underline.

Panels and auxiliary bars open and close smoothly; dialogs, menus and the
command palette use short fades. Transitions follow the system's **Reduce
Motion** setting. Keyboard commands and file navigation respond immediately.

The file list scrolls smoothly to follow keyboard navigation, horizontally
between columns and vertically in List and thumbnail views. Repeated keys
update the current destination; distant jumps go straight to the target.
Mouse and trackpad input take over immediately. **Reduce Motion** also
disables these scroll animations.

The default Full layout starts with Name, Size and Modified. Custom layouts
and saved column choices are preserved. Narrow panels keep the current folder
visible and offer a menu for its ancestors. When both panels end in the same
folder name, the compact path also shows a distinguishing parent when it fits.

Recently added files and folders have a soft **mint background for less than
1 hour**, **lavender for 1–3 hours**, **amber for 3–24 hours**, then the usual
background. When any of these highlights apply, the footer legend shows
**<1h**, **1–3h** and **3–24h**. Selection totals, search and Vim's command
line take its place while in use.
Current-file details remain beside
the legend when there is room; a narrow Flat view prioritizes the relative
path. Cursor and selection colors take priority. This uses the **date added
to the folder** supplied by macOS;
items without that date keep their usual background. Editing an existing
file does not make it recent.

Drag the divider to resize. Hovering or dragging shows both percentages.
Double-click it, click **Equal panels**, or use **View → Make Panels Equal**
to restore **50/50**. The split is remembered.

<details>
<summary>Tabs, places, favorites and views</summary>

| Task | macOS default |
|---|---|
| New tab | ⌘T |
| Next / previous tab | ⌃Tab / ⌃⇧Tab; also ⇧⌘] / ⇧⌘[ |
| Swap panels | ⌘U |
| Show the current folder in the other panel | ⌥⌘U |
| Show one panel | ⇧⌘P |
| Resize with the keyboard | `⌥⌘\` |
| Go To pop-up | F1 / F2 |
| Parent folders / history / favorites / volumes | ⌘1 / ⌘2 / ⌘3 / ⌘4 |
| Go to a typed path | ⇧⌘G |
| Jump to a frequent folder | ⌘G |

In keyboard-resize mode, arrows move the divider, Shift+arrows take larger
steps, **0** restores equal panels, Return keeps the size and Esc restores
the previous split. When stacked, the left panel is the upper one.

Jump to Folder ranks visited places by frequency and recency. Type parts of
a path, then open it in the active panel, a new tab (⌘Return) or the other
panel (⌥Return).

**⌘B** adds a folder to favorites. Open **Manage Favorites**, select an entry
and click **Remove** to remove it; its row menu also renames and reorders.
Adding the same folder again keeps the existing entry.

Brief view shows names in columns; List shows a metadata table. Five view
presets on ⌃1–⌃5 are editable in Settings. Sort by name, extension, size or
file times, with folders-first and natural/case-sensitive ordering choices.
The header shows the active field and direction.

**Thumbnails** in the panel's view menu shows local PNG/JPEG/WebP/GIF/BMP
images and the first page of PDF files. Other files retain their type icons.
Only visible cards load previews; files over 64 MiB retain icons. This mode
is remembered per tab and works with arrows, selection and Vim navigation.
Use a normal view preset to return to a list.

**Workspaces…** in the Commands palette saves named sets of both panels'
tabs, sorting, view modes, active panel, split and terminal placement. Save,
replace, rename and remove them in the same dialog. Restoring a workspace
keeps running file operations and the current terminal session; it does not
recreate shell processes or store credentials.

Typing starts quick search in normal mode; Vim uses `/`. Search can be
fuzzy, prefix-based or anywhere in the name, optionally hiding non-matches.
**Find Files** (⌘F) searches local folders by mask, regular expression,
contents, size and modification age. Results arrive progressively; macOS
can use Spotlight. **Saved searches…** stores the query and its options,
including relative ages such as “last 7 days”, which are recalculated when run.
**Open results in tab** creates a panel tab with paths relative to the search
root. Open, preview and file operations work on those results. Its toolbar
can stop, refresh, edit or save the query, or open the root folder. Remove a
condition in the toolbar or its **+N** menu to rerun just this tab. Saved
searches keep their original conditions. Results
are capped at 10,000 with an explicit warning. Refresh reruns the query;
changes made through Ferryx refresh an active search tab. Other programs'
deep changes require Refresh.

**Flat view** (⌥⌘B, Vim `zf` / `:flat`) lists files below a folder together
with their relative paths. It works in local folders and read-only archives.
The footer reports skipped items. If a refresh fails, the previous list
stays visible until you retry. Deep changes by other programs may require
Refresh (⌘R).

</details>

## File operations

Copy and move jobs run in the background with progress, pause/stop controls
and conflict questions. Their dialogs show the source folder and let you
change the destination. The info button opens full paths and error messages
that you can select or copy. When more than four operations share a stack,
**All operations** opens a live list with controls for each job.
While an operation waits for an answer, the progress bar stays at its last
known position. An unknown total is shown without a percentage.
When a local copy replaces an existing file, Ferryx keeps the destination
until the incoming file has been copied and checked. To copy a file beside
a same-named folder, choose **Keep Both**.

Deleting from a file panel starts with a **5-second countdown** in that
panel. Files stay in place until it ends. **Cancel**, or **Esc** while a
file list has focus, cancels the whole pending batch. The card stays with
its source panel when focus changes; changing tabs or marks does not
change the captured targets. Closing the window cancels pending batches.
Permanent/server deletion and the optional Trash confirmation still ask
first; the countdown follows confirmation. Once work starts, **Stop**
stops further processing; local Trash operations can be undone with ⌘Z.
Ferryx checks that each local deletion still targets the original file or
folder. Server deletion targets the selected paths because servers may omit
stable file identifiers.

| Tool | Purpose |
|---|---|
| Copy As / Move As | Choose a destination and a new name |
| New Folder | Create a folder, including a nested path |
| Duplicate and links | Duplicate local files; create symbolic/hard links |
| Batch Rename | Rename using patterns, dates, counters and search/replace, with a live preview |
| Rename in Editor | Edit local names in a built-in multiline dialog |
| File Attributes | Change permissions and modified/accessed times, optionally recursively |
| Compare Folders | Compare current listings and mark missing/newer items |
| Synchronize Folders | Review recursive one-way or two-way changes between local trees |
| Checksums | Calculate, look up, save or verify SHA-256, SHA-1, MD5 and BLAKE3 |
| Find Duplicates | Group identical local files and choose which copies to trash |

**Undo / Redo** (⌘Z / ⇧⌘Z) covers supported local changes for the current
session. It cannot restore **overwritten contents**, **permanent deletion**
or **server operations**.

<details>
<summary>Selection, renaming, the Shelf and Undo details</summary>

- Shift with movement selects a range. ⌘A marks all, ⌥⌘A clears marks and
  ⌃⌘A inverts them. Select by Mask (⌘=) accepts masks or regular expressions.
- Control+Space toggles a mark without moving. The parent row (`..`) is
  never an operation target.
- **Copy** (⌘C or Ctrl+C) puts local files on the system clipboard.
  Paste and Move Items Here prefer those file references. For text, use
  one absolute path per line. Spaces are significant. An unreadable or
  invalid entry stops the whole request before it starts.
- **Copy Names** (⇧⌘C on macOS, Ctrl+Shift+C on Windows/Linux) copies the
  marked items' names, including extensions, as plain text, one per line.
  **Copy Full Paths** (⌥⌘C / Ctrl+Alt+C) copies their full paths in the same
  format. Both use the panel's displayed order, or the focused item when
  nothing is marked; copying keeps the marks. The row context menu offers
  both actions. In Vim mode, use `yn` for names and `yp` for full paths.
  Selection hints prioritize these two shortcuts, including when marking
  items with Space in Vim Normal mode or using Visual selection.
- The delete dialog previews the first three names and their folders.
  Choose **Show more** to review a larger selection. Return cancels a
  permanent deletion prompt.
- The Shelf collects local files from several folders. Add with ⌥⌘S or
  drag rows onto **Add to the Shelf** at the bottom of the window. The files
  stay in place. Show the Shelf with ⌃⌘S to copy or move them together.

Batch Rename patterns include name/path components (`[N]`, `[E]`, `[A]`,
`[P]`, `[G]`), substrings (`[N2-4]`, `[N-5,3]`), dates (`[d]`, `[Y]`,
`[M]`, `[D]`, `[t]`), counters (`[C5+5/2:3]`) and case conversion
(`[U]`, `[L]`, `[F]`, `[n]`). Rename in Editor validates empty, invalid,
duplicate or occupied names and supports name swaps.

File Attributes supports owner/group changes on Unix, file flags on macOS
and the read-only flag on Windows. macOS Finder tags appear beside file names;
⌃⌘T edits common/mixed tags and can create new names and colors.

Configure an external editor in **Settings → Editors** before using F4.
Editors launch through desktop integration. External tool configurations
can be saved. Launching those tools and starting editors inside Ferryx's
terminal are currently unavailable.

Drag local files between panels, onto folder rows or to/from other apps.
The receiving panel shows the action, number of items and destination.
Same-volume drops move; cross-volume drops copy. macOS Option forces copy
and Command forces move. Windows modifiers are not reported by the drag
plugin, so the volume rule applies. Archive members drag within Ferryx only.

Undo retains up to **100 steps**, within a shared **64 MiB** memory budget
for undo and redo. Older steps expire when the budget is reached; an operation
too large to record is identified as unavailable for undo. Created items go to Trash,
moved items move back and trashed items are restored. A preflight check
reports missing items, replaced move targets, metadata changes and conflicting
paths. Undo and Redo leave replacements at recorded move locations in place. Items Ferryx
trashes on macOS do not have Finder Put Back.

</details>

**Compare Files** in the Commands palette or file context menu compares two
marked files, or the focused file in each panel when nothing is marked. It
shows aligned lines and highlights additions, removals and changes; arrows
move between change groups. The comparison is read-only and accepts UTF-8
text up to 4 MiB / 25,000 lines per file (16,384 characters per line).
Line endings are normalized for display; byte differences are reported.
Binary files and other encodings are rejected explicitly.

## Archives

Open supported archives as **read-only folders**, or create/extract them
with the built-in engine and installed programs.

**Compress:** ⌃⌘C on macOS, F9 on Windows/Linux, or Vim `zc`.
**Extract To:** ⌃⌘E on macOS, Alt+F9 on Windows/Linux, or Vim `zx`.

The dialogs offer format, name, engine and destination choices; the
extension follows the format. Engine/format choices are remembered.
In **Extract To**, press Tab for folder suggestions, use the arrow keys to
preview a match, then Return to accept it or Esc to restore your input.
After compression succeeds, **Show in Panel** selects the new archive.
**Settings → Archivers** detects programs, enables/disables them, adds
manual executable profiles and configures each program.

<details>
<summary>Formats, program settings and passwords</summary>

Built-in browsing covers ZIP-family archives, TAR with/without gzip, bzip2,
xz or zstd, 7z, RAR, ISO (Joliet/Rock Ridge), and single-file gzip/bzip2/xz/zstd
streams. Return opens a supported archive; ⌘↓ also checks file signatures.
F5 extracts selected members. Opening a member externally uses a temporary
copy; editing it does not update the archive. Multi-volume RAR browsing lists
the first volume's members only.

| Installed program | Creation in Ferryx |
|---|---|
| 7-Zip (`7zz`, `7z`, `7za`) | 7z, ZIP |
| TAR (`tar`, `bsdtar`) | TAR, TAR.GZ, TAR.BZ2, TAR.XZ, TAR.ZST |
| ZIP / UnZip | ZIP creation through `zip`; `unzip` extracts |
| RAR / UnRAR | RAR creation through `rar`; `unrar` extracts |
| The Unarchiver (`unar`) | Extraction only |
| gzip / pigz | GZ, TAR.GZ |
| bzip2 / pbzip2 | BZ2, TAR.BZ2 |
| xz | XZ, TAR.XZ |
| zstd | ZST, TAR.ZST |
| LZ4 | LZ4, TAR.LZ4 |

Formats depend on the installed program/version. Extra extractors do not
automatically extend built-in archive browsing; use Extract To for them.

Automatic selection uses built-in ZIP and the built-in reader where
available. Compressed TAR creation prefers a dedicated compressor when found.
One regular file can use a plain compression stream; folders, symlinks and
multiple items use a container. Sources are kept.

Each program's settings button offers supported compression levels, threads,
solid mode and **one additional argument per line**, without shell quoting.
Ferryx accepts supported compression/format arguments and supplies paths,
passwords and operation switches itself. Reset selects program defaults;
Save applies them. Settings are per executable and are not imported from
Keka, WinRAR or other graphical applications. Solid mode applies to 7z/RAR;
BSD tar's thread setting applies to TAR + zstd.

Built-in ZIP supports an optional AES-256 password. External password entry
is supported for 7-Zip. ZIP creation with 7-Zip and a non-ASCII password
switches to built-in ZIP with an explanation. Opened ZIP/7z/RAR passwords
are remembered for the session, not saved in program settings.

Jobs support cancellation, conflict handling and Undo. External work can show
an activity bar when its total is unknown. On Unix, pause suspends the worker;
on Windows, the program may keep preparing output while publication waits.

Vim examples: `:pack 7z`, `:pack tar.gz`, `:pack zst`,
`:unpack ~/Downloads`, `:archivers`. `:compress` aliases `:pack`,
`:zip` selects ZIP, and `:extract` aliases `:unpack`.

</details>

## Preview

**Space** in normal mode, **i** in Vim mode or **⇧⌘Y** opens preview beside
the file list. **F3** opens the full-window viewer. Use the placement button
to switch without reopening the document; **Tab** moves between files and
preview, and **Esc** closes it. The covered panel is restored on close.
The bottom shortcut strip stays in place when focus moves between files
and preview, showing the keys for the active area.

| Content | Supported formats |
|---|---|
| Text and hex | TXT, LOG and other UTF-8 text; windowed reads, Find and Go to Offset |
| Code and configuration | Syntax coloring for JSON, YAML, TOML/INI, XML, Dart, Rust, JavaScript/TypeScript, Python, Shell, C/C++, Java, Kotlin, Go, Swift, SQL and more |
| Tables | CSV (comma or semicolon) and TSV; quoted fields, row/column labels and selectable cells |
| Markdown | `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`; headings, lists, tables, task lists and code |
| Formatted text | HTML/HTM/XHTML, RTF, AsciiDoc (`.adoc`, `.asciidoc`) and reStructuredText (`.rst`, `.rest`) |
| Office documents | DOCX, XLSX, PPTX and legacy DOC, XLS, PPT; supported template and macro-enabled variants |
| Images | Whole-file preview, limited to 64 MiB |
| Reflowable books | EPUB, FB2 (also `.fbz` / `.fb2.zip`), MOBI 6, AZW3/KF8 |
| Fixed pages | PDF, CBZ, self-contained DjVu (`.djvu` / `.djv`) |

On macOS, **⌘Y opens system Quick Look**, separately from built-in Preview.

Office files open directly in built-in Preview, including in the neighboring
pane. No office application needs to be installed. Preview shows document text,
tables, worksheet sections, slide content and supported embedded raster images;
it is read-only and does not reproduce every aspect of the original page or
slide layout. Tables have visible cell borders and padding. Wide tables scroll
horizontally instead of squeezing every column into the pane; column widths
also follow the preview font size. Password-protected Office files and
XLSB/OpenDocument formats are not supported by this preview.

<details>
<summary>Reading controls and format limits</summary>

Code and configuration open in **Text**, with syntax coloring, Find,
wrapping and Go to Offset. Coloring applies to files up to 256 KiB;
larger files remain readable with windowed Text/Hex reads.
Large text files load in 2 MiB parts. Very long lines, including minified
JSON, render in visible fragments with wrapping or horizontal scrolling.
Find searches the loaded part; use **Next part**, **Previous part** or
**Go to Offset** to move through the file.
Text/Hex search retains the first 10,000 matches per part and displays
`10,000+` when there are more. Searches in large parts run in the background;
changing the query or closing preview cancels the previous search.

Markdown, tables and formatted text open in **Preview**. **⌘F** searches
rendered Markdown, HTML, Office documents, other formatted text and CSV/TSV.
Matches are highlighted and the arrows move between them. Use **Text** or
**Hex** to inspect and search the original file; Go to Offset works on that
source. Preview type size follows Settings → Viewer → Font size.
Text and book font sizes have independent settings on the same 9–32 scale,
in steps of 1.
Text mode uses compact line spacing (1.35 times the font size).
CSV/TSV keep values as text, including leading zeros, and do not assume
the first row is a header. Long cell contents are available on hover and
keyboard focus.

Formatted preview is limited to 512 KiB; Office source files to 32 MiB.
Office parsing also bounds decompressed data and memory. Converted Office
content may use up to 32 MiB including embedded images, with 20,000 elements
for rendering. Tables also have limits of 5,000 rows, 64 columns, 50,000 cells
and 16,384 characters per cell. A file that
exceeds a limit offers **Open Text** instead of showing a partial table.

HTML, AsciiDoc and reStructuredText show document content using the app's
typography. Scripts, forms, embedded media and external resources are not
loaded. AsciiDoc includes are disabled; Sphinx extensions are not supported.
RTF shows text, paragraphs and basic emphasis; embedded pictures, objects
and original page layout are not reproduced. Markdown supports GFM;
inline HTML and MDX are not rendered.

Markdown and HTML-based previews support selectable text and relative
raster images from the same filesystem, archive or server. Each image is
limited to 8 MiB encoded and 2048 pixels per side when decoded; external
and absolute image references are not loaded. Links show a selectable,
copyable target, as in book previews; HTML fragment links jump within
the document.

Books have A− / A+ controls and a reset to 15, with sizes from 10 to 32.
Book size is remembered separately from text/hex size and is available in
Settings → Viewer. ⌘− / ⌘+ / ⌘0 changes/resets book type size or zooms/fits
fixed pages; Windows/Linux use Ctrl instead of Command.

Page navigation, contents where available, zoom and Go to Page support
fixed-page reading. Text/hex use ⌘F for Find and ⌘L for Go to Offset;
their actions menu keeps controls available in narrow windows.
**⌘F** also searches text in PDF/DjVu and EPUB/FB2/MOBI/KF8 books, with
excerpts and navigation to the matching page or book passage. Enter/⌘G
moves forward, ⇧⌘G back; Esc closes search before closing preview. Search
ignores case and Latin/Cyrillic diacritics and shows the first 1,000 matches.
Scans without a text layer and comic images are not searchable.

- EPUB/KF8 require horizontal reflowable text; fixed-layout books and vertical
  writing are unsupported.
- CBZ is supported; CBR is not.
- Encrypted PDFs show a password-required message; password entry is not implemented.
- DjVu must be self-contained; indirect documents and JPEG-in-DjVu are unsupported.
- There is no OCR. PDF/DjVu selection and annotation tools are not exposed.

Books and fixed-page documents read native files in place. Their server
files/archive members use an owned temporary copy, released when preview
closes or changes.

</details>

## Terminal

Keep a terminal below a panel, in a **Terminal** tab or across the window.
The terminal bar and its actions/tab menus move the same running session,
preserving output and scroll position. Closing its tab hides the session.

Choose an installed monospaced font, Geist Mono or the system default in
**Settings → Terminal**. Font and size changes apply without restarting the shell.

<details>
<summary>Terminal keys, folder following and limits</summary>

Here, backtick means the <kbd>&#96;</kbd> key.

| Action | macOS | Windows/Linux |
|---|---|---|
| Show/focus; make a focused bottom terminal taller | Control + backtick | Ctrl+Shift+Up |
| Hide | Control+Shift + backtick | Ctrl+Shift+Down |
| Toggle full-window terminal | ⌥⌘O | Ctrl + backtick |
| Toggle panels over terminal | ⌃⌥O | Ctrl+Shift + backtick |
| Copy / Paste / Clear | ⌘C / ⌘V / ⌘K | Ctrl+Shift+C / Ctrl+Shift+V / Ctrl+Shift+K |

macOS also has Control+Option+Up/Down show/hide aliases where the OS permits.
The actions menu offers Copy, Paste, Select All and Clear. Shell control keys
go to the shell; supported window commands remain available.

On macOS/Linux, a panel-attached terminal follows its local folder while the
shell waits at a prompt; a shell `cd` updates the panel. Across both panels
it follows the active one. Running programs such as Vim, top or SSH are left
alone. Windows does not synchronize shell/panel folders. Server locations
do not become terminal working directories.

There is **one session per window**, no scrollback search and no dedicated
"paste the current file name into the terminal" command. Vim `:term make`
runs a command when the shell is ready. `gt` / `gT` cycles terminal/folder
tabs while the file list has Vim focus.

</details>

## Servers

Connect with **⌘K** (Ctrl+K on Windows/Linux) to **SFTP, FTP/FTPS or WebDAV**
over HTTP/HTTPS. Browse, preview and transfer files in either direction or
between servers, rename, create folders and delete items. Transfers have
progress and cancellation; saved servers appear in the connection dialog
and Go To pop-up.

**Server deletion is permanent and cannot be undone.** Externally opened
files are local copies; saving them does not upload changes automatically.
Refresh reads the folder again; there is no background server watcher.

<details>
<summary>Credentials and connection limits</summary>

SSH host keys are checked against OpenSSH files and Ferryx's `known_hosts`;
a changed key is refused. SFTP supports the SSH agent and key files.
Passwords/passphrases go to the system keychain only when you choose
**Remember**; saved server definitions contain no passwords. Plain FTP and
HTTP are not encrypted.

Flat view, Find Files, checksums and folder synchronization are local
features. WebDAV uses Basic authentication. SSH jump hosts, `~/.ssh/config`
aliases and client certificates for FTPS/HTTPS are unsupported.

Vim example: `:connect sftp://me@host/srv`.

</details>

## Keyboard and Vim

**Commands** (⌘P / Ctrl+P) finds actions with fuzzy search, including English
names in any UI language. **Shortcuts** (⌘/ / Ctrl+/) shows current bindings.
**Settings → Hotkeys** assigns or replaces them. Click hints (⌘J / Ctrl+J)
label controls; the footer suggests keys for the current area/selection.
In the file list, **Actions** opens a searchable list of available operations,
including commands without a shortcut. Click an action or press Enter to run
it. The list distinguishes marked files from the item under the cursor and
the current folder, and remains available after marking with Space, mouse
selection, Visual mode or quick search. The row context menu also links to
**Actions**. Selection, quick search, renaming and the Vim `:` command line
each have their own short hints. Hints use your assigned shortcuts;
unavailable archive/server operations are omitted.

While editing a field, guidance follows its text and selection: select all,
copy/cut selected text, paste, and submit where the field names its action.
Form dialogs and Settings show this guidance locally. Search in preview
distinguishes **Esc to clear** a nonempty input from **Esc to close search**,
and offers match navigation when results exist.

Menus and choice lists show navigation, selection and closing keys. In
Settings, the footer follows the focused control: Space for a switch or
pop-up, arrows for segments and sliders. Search results, Favourites,
checksums, duplicates, synchronization and file comparison suggest actions
for the current row. Checksums, duplicates and synchronization also have a
visible **Actions** menu for their results. A foreground menu owns the hints until it closes;
the underlying window keeps its layout. Compact menus use labelled keycaps
with descriptions on hover. **Settings → General → Contextual key hints**
controls automatic guidance; task-specific instructions remain available.

Form fields share text sizing, spacing and focus indicators, including
monospace fields for paths and arguments. Enter keeps focus when a form stays open.

<details>
<summary>Everyday shortcuts</summary>

| Action | macOS | Windows/Linux |
|---|---|---|
| Switch panels | Tab | Tab |
| New tab | ⌘T | Ctrl+T |
| Reopen closed tab | ⇧⌘R | Ctrl+Shift+T |
| Mark and move to the next file | ⌥Space | Insert / Alt+Space |
| Clear search, then selection | Esc | Esc |
| Next / previous tab | ⌃Tab / ⌃⇧Tab | Ctrl+Tab / Ctrl+Shift+Tab |
| Find files | ⌘F | Ctrl+F |
| Full-window viewer / external editor | F3 / F4 | F3 / F4 |
| Copy / Copy As | F5 / ⇧F5 | F5 / Shift+F5 |
| Copy names as text | ⇧⌘C | Ctrl+Shift+C |
| Copy full paths as text | ⌥⌘C | Ctrl+Alt+C |
| Move / Move As | F6 / ⇧F6 | F6 / Shift+F6 |
| Rename in place | ⌃F6 | Ctrl+F6 |
| New folder | F7 | F7 |
| Delete dialog | F8 | F8 |
| Move to Trash | ⌘Backspace | Delete |
| Compress / compress to the other panel | ⌃⌘C / ⌃⇧⌘C | F9 / Shift+F9 |
| Extract To | ⌃⌘E | Alt+F9 |
| Undo / Redo | ⌘Z / ⇧⌘Z | Ctrl+Z / Ctrl+Shift+Z |
| Context menu | ⌃Return / Shift+F10 | Shift+F10 / Menu |

macOS retains F9 / Shift+F9 / Option+F9 archive aliases; its primary archive
keys do not require Fn. The macOS menu bar follows current bindings.
On Windows/Linux, Ctrl+1–5 changes views, Ctrl+Shift+1–7 sorts, and Alt+1–4
opens parents/history/favorites/volumes. Alt+Enter shows attributes;
Ctrl+Enter reveals the file in the other panel. Ctrl+Shift+B manages
favorites; Ctrl+Shift+I inverts the selection. Ctrl+Shift+L/R focuses the
left/right panel; Tab remains the quick way to switch panels. Tab-bar
visibility is available through View/Commands and can receive a custom key.

</details>

<details>
<summary>Vim mode</summary>

Enable **Settings → Panels → Vim keys**. These keys apply to file panels;
text fields keep normal editing and terminal input goes to the shell.

| Task | Keys |
|---|---|
| Move; use a count | `j` / `k`, e.g. `5j` |
| Out / in | `h` / `l` in table mode; `-` / `gl` in any view |
| Move between name columns | `h` / `l` |
| First / last row | `gg` / `G`; counts such as `3G` |
| Top / middle / bottom visible row | `H` / `M` / `L` |
| Previous / next screen-sized block | `{` / `}`; counts such as `3}` |
| Scroll the cursor into place | `zz` / `zt` / `zb` |
| Jump by first letter; repeat | `f` / `F`, then `;` / `,` |
| Visual selection / toggle marks | `v` / `x` or Space |
| Shelf copy / move / paste | `yy` / `dd` / `p` |
| Copy names / full paths as text | `yn` / `yp` |
| Move to Trash / delete permanently | `D` / `dD`; Cancel / Esc during the countdown |
| Search; next / previous match | `/`, then `n` / `N` |
| Next / previous tab | `gt` / `gT`, including counts such as `2gt` |
| Neighboring preview | `i` |
| Named workspaces | `:workspaces`, `:workspace name`, `:worksave name` |
| Saved searches | `:searches` |
| Compare two files | `:diff` |
| Thumbnail view | `:thumbs` / `:thumbnails` |
| Compress / extract | `zc` / `zx` |
| Flat view / frequent folders | `zf` / `gj` |
| Set / jump to a persistent mark | `m` / `'` |
| Rename | `cw`, `A`, `I` |

Unfinished counts and key sequences end when you change focus, tabs or folders;
`f` never traps Tab or the arrow keys. Shortcuts with modifiers remain available
while the `/` search prompt is open. Esc clears search before clearing marked
files; in Visual mode it ends Visual mode first. The bottom hints follow each step.

`{` and `}` jump between block boundaries anchored at the first file, with
one screen of items per block. A panel showing 40 items has boundaries
1, 41, 81 and so on, even in a folder with 100,000 files. The `..` row is
excluded; the last jump stops at the final item. Counts cross several
boundaries, and Visual mode extends the selection. Blocks follow the current
sort, filter and view size. The Vim footer shows the current position and
shown item count, such as **41 / 300**; a trailing **+** marks a Flat view
that reached its result limit. Long lists also offer the brace keys in the
bottom browsing hints.

The `:` command line has ↑/↓ history, preserves the draft you were typing,
and cycles completions with Tab / Shift+Tab. Tab commands include a terminal
shown as a panel tab. Leaving the command line or rename field keeps focus
where you moved it. Examples:
`:cd ~/src`, `:mkdir notes`, `:sort size!`, `:set hidden`, `:tabnew`,
`:marks`, `:42`, `:tag red,work`, `:tag -red`.

`:sync` points the other panel at the current folder. Use `:synchronize`
for recursive file synchronization.

</details>

## Settings

On macOS, fields keep desktop text selection and editing shortcuts. Clearing
a search field keeps its keyboard focus. Space toggles a checkbox; Return
remains available to confirm the dialog.

Settings groups appearance/language, panel layouts/search/Vim keys,
viewer sizes, terminal shell/fonts, hotkeys, external editors/tools and
archiver profiles.

<details>
<summary>Saved data, host keys and temporary copies</summary>

Preferences remember tabs/locations, modes, favorites, application profiles,
shortcuts, terminal choices and archiver settings. Closing Ferryx saves the
current tabs, panel split and window frame before it exits. Visited-folder
rankings and recent commands/server addresses are stored separately.
Recent/saved server addresses contain no passwords.

Accepted SSH host keys are written to Ferryx's own file; the user's/system's
OpenSSH files are read without being modified:

| Platform | Ferryx host-key file |
|---|---|
| macOS | `~/Library/Application Support/Ferryx/known_hosts` |
| Windows | `%APPDATA%/Ferryx/known_hosts`; fallback `~/AppData/Roaming/Ferryx/known_hosts` |
| Linux | `$XDG_CONFIG_HOME/ferryx/known_hosts`; fallback `~/.config/ferryx/known_hosts` |

External server/archive copies live under `Ferryx/` in the system temporary
directory and are not synchronized back. Preview-owned copies are released
when the preview closes or changes; native originals are not removed.
Archive passwords and Undo history stay in memory for the session only.

</details>
