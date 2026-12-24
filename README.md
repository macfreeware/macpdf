<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="MacPdf icon">
</p>

<h1 align="center">MacPdf</h1>

<p align="center">
  A free, open-source, native <b>PDF reader and markup tool</b> for macOS.<br>
  Written entirely in Swift with SwiftUI and PDFKit; no Electron and no third-party libraries.
</p>

<p align="center">
  <b>🇬🇧 English</b> · <a href="README.tr.md">🇹🇷 Türkçe</a>
</p>

<p align="center">
  <a href="https://gitlab.com/freeware2/macpdf/-/releases/permalink/latest/downloads/MacPdf.zip"><img src="docs/download-button.png" width="364" alt="Download MacPdf for macOS"></a>
</p>

<p align="center">
  <a href="https://gitlab.com/freeware2/macpdf/-/releases">All releases</a> · <a href="#download-and-install">Installation steps</a> · The interface is in English and Turkish
</p>

> [!warning] The first time you open MacPdf, macOS blocks it. This is expected.
> MacPdf is free and not notarized by Apple, so the first time you open it macOS says it *could not verify* the app and does not open it. You only need to allow it once:
>
> 1. In the warning, click **Done**. Do **not** click *Move to Trash*.
> 2. Open **System Settings ▸ Privacy & Security** and scroll down to **Security**.
> 3. On the line saying MacPdf was blocked, click **Open Anyway** and confirm with your password or Touch ID.
>
> Prefer Terminal? Run `xattr -dr com.apple.quarantine /Applications/MacPdf.app`, then open MacPdf.

## Screenshots

### Reading and marking up

Page thumbnails in the sidebar, highlights in several colors, an underline, a sticky note and a text box typed directly on the page. Every PDF opens in its own tab.

<p align="center"><img src="docs/screenshots/main-window.png" alt="MacPdf with page thumbnails, highlights, a sticky note and a text box"></p>

### Dual view

Two PDFs, or two places in the same PDF, side by side (⌥⌘S). Each pane has its own tabs, and the toolbar works on the pane you clicked.

<p align="center"><img src="docs/screenshots/dual-view.png" alt="Dual view: two PDFs side by side, each pane with its own tabs"></p>

### Night reading mode

The dark appearance together with the night reading mode (⌥⌘N), which is easier on the eyes in the dark. The file itself is not changed.

<p align="center"><img src="docs/screenshots/night-dark.png" alt="Dark appearance with the night reading mode"></p>

<p align="center"><sub>Screenshots from the English interface, with sample files. You can switch to Turkish in Settings; the change takes effect when MacPdf restarts.</sub></p>

## Features

**Reading**
- **Tabs** (a middle click closes one), and a **dual view** as in MacExplorer (⌥⌘S): each pane has its own tabs, so you can study two PDFs, or two places in the same PDF, side by side. The pane you click is active and the toolbar works on it
- **Page thumbnails and bookmarks** in a sidebar you can resize (⌥⌘B)
- **Remembers where you left off:** the page and zoom of every PDF, and the tabs that were open when you quit
- **Back and forward** (⌘[ / ⌘]) after jumping from the contents, a link or a page number; the mouse side buttons work too
- **Night and sepia reading modes** (⌥⌘N); the file itself is not changed
- Fast background search that can highlight every match (⌘F, ⌘G)
- Single page, two pages (book view), continuous; fit page, fit width, ⌘ + scroll wheel zooms where the pointer is
- Hold Space and drag, press the mouse wheel and drag, or drag with the right button to scroll with any tool (a right click without moving opens the menu)
- **Zoom to an area** tool (⌥⌘6): frame the part you want to enlarge; a click zooms 2×, ⌥-click zooms out
- A **customizable toolbar** as in MacNote++: move or hide its groups; buttons to rotate the page left and right

**Marking up**
- Highlight, underline and strikethrough in six colors; style and color are chosen from one drop-down button
- Sticky notes, and **text boxes** typed directly on the page, with a small bar for size and color. Notes and boxes are dragged to move them, and text stays sharp at any zoom
- **Region copy:** frame a diagram or table and it goes to the clipboard as a 300 dpi image
- **Delete content:** pick text, pictures, shapes or annotations with the Delete tool (click, or frame an area) and press ⌫, or select text and press ⌫. What is deleted leaves the page's content, it is not just covered; undo with ⌘Z, save with ⌘S
- **Recurring headers and footers:** Tools > Delete Recurring Header/Footer finds them, page numbers included, and takes them off the pages you choose in one step. Or pick anything with the Delete tool and delete it from all pages with a right-click
- **Document information:** File > Document Information shows title, author, subject, keywords, dates, the programs used and XMP metadata; edit the fields or remove everything
- Every change can be undone (⌘Z) and is written into the PDF only when you save (⌘S)
- A list of all notes and markups in the document

**Pages**
- Rotate pages left or right (⌘L / ⌘R)
- **Save selected pages as a separate PDF**: `5`, `1-5`, `1-5, 8 10`, `12-` (to the end), `-3` (from the start), `9-6` (reverse order)
- **Append another PDF** to the end of the document
- Print

**Other**
- Show the file in **MacExplorer** when it is installed, otherwise in Finder
- Light, dark or system appearance; English and Turkish interface
- Can be made the default app for PDF files from Settings

## Settings

MacPdf › Settings… (⌘,) or the gear button in the toolbar opens the settings over the main window. Every change is saved at once.

- **General:** language (takes effect when MacPdf restarts), appearance, reopening the last session, remembering positions, keeping the jump history or not, the recent files menu, the default PDF app
- **Display:** opening zoom, page layout, the color behind the pages, reading mode, gaps between pages, sidebar
- **Toolbar:** show, hide and order its groups; live edit mode; button size (100–200%) for large displays
- **Tools and Shortcuts:** the starting tool, markup style and color, highlighting search matches, a list of shortcuts
- **Updates:** checks GitLab for new versions once a day. With **Update Now** MacPdf downloads the new version, verifies its SHA-256 checksum and signature, replaces itself and reopens. It never installs anything without your approval

## Download and install

The package runs on Apple Silicon and Intel Macs; macOS 14 or later is required.

1. Download the latest version with the [download button](https://gitlab.com/freeware2/macpdf/-/releases/permalink/latest/downloads/MacPdf.zip) at the top, or pick a version on the [Releases](https://gitlab.com/freeware2/macpdf/-/releases) page.
2. Open the zip. Safari usually opens it by itself and a `MacPdf` folder appears in Downloads; if not, double-click the zip.
3. Drag `MacPdf.app` from that folder to **Applications**. The `LICENSE.txt` next to it is the license text; it does not need to be installed.
4. Open MacPdf. **The first time, macOS blocks it:** allow it once as described at the top. If *Open Anyway* is missing, try to open MacPdf once more: the button only appears after an attempt.

### Verifying the download

Compare the zip with the SHA-256 value in the release notes:

```bash
shasum -a 256 ~/Downloads/MacPdf.zip
```

## Building from source

Requires Xcode 15.3 or later and macOS 14 or later.

```bash
git clone https://gitlab.com/freeware2/macpdf.git
cd macpdf
scripts/build_app.sh              # build/MacPdf.app
scripts/build_app.sh --universal  # Apple Silicon + Intel
scripts/build_app.sh --install    # copies it to /Applications
scripts/build_app.sh --zip        # build/release/MacPdf.zip and its SHA-256 file
scripts/build_app.sh --universal --install  # options can be combined
swift test                        # unit tests
```

## Shortcuts

| Shortcut | Action |
|---|---|
| ⌘O / ⌘T | Open a PDF |
| ⌘W / middle click | Close tab |
| Wheel press + drag | Scroll the page with any tool |
| Right button + drag | Scroll the page with any tool; a right click without moving opens the menu |
| ⇧⌘] / ⇧⌘[ | Next / previous tab |
| ⌥⌘S | Dual view |
| ⌥⌘← / ⌥⌘→ | Left / right pane |
| ⌘[ / ⌘] | Back / forward |
| ⌥⌘B | Sidebar |
| ⌘F / ⌘G | Search / find next |
| ⌥⌘0 … ⌥⌘7 | Pan, Select, Markup, Note, Text, Region, Zoom, Delete |
| ⌫ | Delete the selected text, or what the Delete tool has picked |
| ⇧⌘H / ⇧⌘U / ⇧⌘X | Highlight / underline / strike through the selection |
| ⌘L / ⌘R | Rotate page left / right |
| ⌥⌘N | Next reading mode |
| ⌘+ / ⌘- / ⌘0 | Zoom in / out / 100% |
| ⌘8 / ⌘9 | Fit page / fit width |
| ⇧⌘E | Save pages as a separate PDF |
| ⌘I | Document information |
| ⌘Z / ⇧⌘Z | Undo / redo |

## Project layout

```
Sources/MacPdf/
  Models/    Tabs, settings, session, page ranges, updater
  Views/     SwiftUI windows and the PDF view (InteractivePDFView)
Tests/       Unit tests
scripts/     App build, icon, translation check
Resources/   Info.plist, icon, translations (tr.lproj, en.lproj)
```

### Translations

Interface strings are written in Turkish in the source code and double as translation keys. The English texts are in `Resources/en.lproj/Localizable.strings`, singular/plural forms in `Localizable.stringsdict`. When you add a string, check that both languages have it:

```bash
scripts/check_strings.sh
```

## License

Copyright © 2026 Rafet SAPANCI

MacPdf is free software: you can use, change and redistribute it under the [GNU General Public License](LICENSE), version 3 or (at your option) any later version (GPL-3.0-or-later). If you distribute changed versions, you must offer their source code under the same license. The program comes with **no warranty**; see [LICENSE](LICENSE) for details.
