# SkiaVirtualTree v0.5

A modern, high-performance **virtualized TreeGrid control for FireMonkey (FMX)** written in pure **Delphi**, powered by **`TSkiaCustomThreadedBase`** and rendered 100% with **Skia4Delphi**.
            
[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/LaMitaOne/Skia-VirtualTree)    
      
<img height="600" alt="Unbenannt" src="https://github.com/user-attachments/assets/d349c25e-9b50-4526-bf18-9f37e5091807" />


Built to give FMX developers **zero-boilerplate out-of-the-box usability** like a classic `TTreeView`, combined with **true data virtualization** (`100,000+` nodes), multi-column headers, built-in Skia cell editors and data gadgets, global hot-tracking, Delphi-style scrollbar bookmark markers, a dedicated 120 FPS background render thread with **0% idle CPU**, and smooth animations.

---

## Key Features

### Threaded Render Engine with 0% Idle CPU
* **Powered by `TSkiaCustomThreadedBase`:** Inherits directly from `TSkiaCustomThreadedBase` for tear-free, QPC-timed 120 FPS animations without blocking the FMX main thread.
* **Automatic Idle Sleep:** Automatically puts the background render thread to sleep when no input, scroll inertia, hover fan-out, or node animation is active—consuming **0% CPU** at rest and waking instantaneously on interaction.
* **Explicit Threading Model:** Paint and data callbacks (`OnGetText`, `OnDrawNode`, `OnBeforeCellPaint`, `OnAfterCellPaint`, `OnPaintText`, `OnGetNodeIcon`, `OnDrawNodeIcon`, `OnFilterNode`, `OnGetCellProgress`, `OnGetCellSparkline`, `OnGetCellRating`, `OnGetCellButtons`, `OnGetFooterText`) execute on the worker thread under `FTreeLock` and should read only thread-safe in-memory data rather than touching FMX controls directly.

### Zero-Boilerplate Out-of-the-Box Usage & Global Hot-Tracking
* **Drop & Go:** Place `TSkVirtualTree` on any FMX form and populate it directly with text and sub-columns—no mandatory `OnGetText`, `NodeDataSize`, or manual pointer allocation required just to display items.
* **Global Hot-Tracking (`TAlphaColors.Aqua`):** Continuous hover tracking (`HotTrack`, `Colors.HotTrackColor := TAlphaColors.Aqua`) across rows, cells, expander chevrons, checkboxes, header columns, column resize dividers, inline controls, footer cells, and scrollbar markers.
* **Built-In Vector Icons & Custom Expander Images:** Renders crisp Skia vector folder/document icons and configurable expand/collapse chevrons (`ArrowColor`, `ArrowExpandedColor`, `ArrowHotColor`, `ArrowSize`) or custom PNG/stream images (`LoadExpandImagesFromStream` / `ClearExpandImages`) with smooth transitions.
* **Adaptive Header, Footer & Rich Styling:** Automatically hides the header bar when no columns are defined, supports an optional column-aligned bottom footer (`ShowFooter`, `FooterHeight`, `OnGetFooterText`), and exposes full styling controls (`HeaderFont`, `TreeLineStyle` (`tlsNone`, `tlsSolid`, `tlsDotted`), `IndentWidth`, `SelectionBorderRadius`, `FocusBorderColor`, and Dark, Light, and Cyber/Yutani themes).

### True Virtualization, Filtering & Lazy Loading
* **Scales to 100,000+ Nodes:** Lightweight `PVirtualNode` records with O(1) visible-row indexing ensure only visible rows are measured and rendered.
* **On-Demand Lazy Loading:** Populate deep or massive hierarchies dynamically when parent nodes expand (`OnInitChildren`), and decode custom icons or image thumbnails inside `OnDrawNodeIcon` strictly for rows inside the visible viewport.
* **Live Branch Filtering & Match Highlighting:** Filter branches in real time via `FilterText` (`vsFiltered` and optional `OnFilterNode`), keeping matching nodes and their ancestors visible while highlighting matched substrings and matched cell borders in `TAlphaColors.Aqua`.
* **Custom Per-Node Data:** Attach arbitrary records or objects (`NodeDataSize` / `GetNodeData`) and override cell text dynamically (`OnGetText`) whenever full virtualization is needed.

### Interactive Multi-Column TreeGrid & Built-In Skia Cell Types
* **Column Management, Pinned Columns & Multi-Sort:** Click headers to sort (`AutoSort`, `coAllowSort`), `Shift+Click` for secondary multi-column sorting, drag column dividers to resize (`crHSplit`), double-click dividers to auto-fit, drag headers to reorder, right-click headers for a themed column-visibility popup (`coVisible`), choose any tree column (`MainColumn`), and pin leftmost columns (`FixedColumns`) during horizontal scrolling.
* **Skia-Native Cell Types & Inline Editors:**
  * **Themed Dropdown ComboBox (`coDropDown`):** Skia-rendered popup list (`OnGetCellComboItems`, `OnCellComboSelect`) matched to active Dark, Light, or Cyber colors with keyboard navigation and `TAlphaColors.Aqua` item hover.
  * **Star Rating (`coRating`):** Vector 5-point stars (`MaxRating`, `OnGetCellRating`, `OnCellRatingChange`) with full/half/outline states, hover preview, click commit, and `0`–`5` keys.
  * **Progress Bars (`coProgress`):** Rounded themed bars (`OnGetCellProgress`) with normalized `0..1` values and optional centered text.
  * **Sparklines (`coSparkline`):** Smooth `ISkPath` curves (`OnGetCellSparkline`) with translucent gradient fill underneath.
  * **Inline Mini Action Buttons (`coToolbar`):** Compact pill buttons per cell (`OnGetCellButtons`, `OnCellButtonClick`) with hover highlight and direct hit-testing.

### Scrollbar Bookmarks with Fisheye Fan-Out
* **Delphi-Style Track Markers:** Toggle bookmarks per node (`vsBookmarked`, `ToggleBookmark`, `ClearBookmarks`, `JumpToNextBookmark`) to show gutter dots on rows and proportional marker ticks along the vertical scrollbar track for all visible bookmarks and active `FilterText` matches.
* **Cursor Fisheye Fan-Out:** Hovering near tightly clustered scrollbar ticks fans neighboring ticks smoothly apart around the cursor with hairline leader lines back to their true positions, so every individual marker displays its node caption tooltip and can be clicked cleanly.

### Smooth Skia Animations & Omnidirectional Dust Particles
* **Kinetic & Elastic Scrolling:** Configurable scroll physics (`smInstant`, `smSmooth`, `smElastic`) paired with modern Skia overlay scrollbars.
* **Individually Gliding Multi-Delete:** When deleting single or multiple selected nodes (`DeleteSelectedNodes`), rows above stay rock-solid while rows below glide smoothly into place (`SlideOffsetY`).
* **Up to `10,000` Foreground Particles:** Built-in delete, clear, and add effects (`deDustDisintegrate` default, `dePixelSandFall`, `deShatter`, `deFadeOut`, `deSlideAway`, `aePopScale`, `aeSlideIn`) split `Effects.ParticleMaxCount` (up to `10,000`) across all visible affected rows and skip row background pixels so only glyphs, icons, badges, bars, and borders dissolve.

### Complete Interaction, Clipboard & Custom-Draw Pipeline
* **Selection, Clipboard & Keyboard Navigation:** Single and multi-select (`Ctrl+Click`, `Shift+Click`, `Ctrl+Space`, `Shift+Space`, `SelectAll`, `DeleteSelectedNodes`), plain-text row copy (`Ctrl+C` / `CopySelectedToClipboard`, tab-separated columns), full arrow/page navigation, and `700 ms` keyboard type-ahead jump.
* **Checkboxes, Drag & Drop & Inline Editing:** Built-in node checkboxes/radio buttons, drag-and-drop node reordering, and inline cell editing (`F2` or double-click).
* **Full Skia Custom-Draw Hooks:** Customize backgrounds, cells, text, or entire rows directly on `ISkCanvas` (`OnBeforeDraw`, `OnBeforeItemErase`, `OnBeforeCellPaint`, `OnAfterCellPaint`, `OnPaintText`, `OnDrawNode`, `OnAfterDraw`).

---

## Keyboard & Mouse Controls

| Input | Action |
| :--- | :--- |
| **Click / Ctrl+Click / Shift+Click** | Select single, toggled, or range of nodes |
| **Ctrl+Space / Shift+Space** | Toggle focused row selection or select range in `MultiSelect` |
| **Double-Click / F2 / Alt+Down** | Expand/collapse parent node, edit cell inline, or open `coDropDown` list |
| **0–5 (on `coRating` cell)** | Set or clear cell star rating |
| **Ctrl+B / F3 / Shift+F3** | Toggle node bookmark and cycle bookmarks or matches |
| **Ctrl+C** | Copy selected rows to clipboard as tab-separated text |
| **Arrow Keys / PageUp / PageDown / Home / End** | Navigate tree and expand/collapse branches |
| **Delete** | Delete selected nodes with particle & slide-up animations |
| **Type-Ahead** | Incremental search jump to matching node (`700 ms` reset) |
| **Header Click / Shift+Click / Drag / Right-Click** | Sort, multi-sort, reorder columns, or toggle column visibility |
| **Header Divider Drag / Double-Click** | Resize column width or auto-fit column |

---

## Repository Contents & Requirements

* **Complete Demo Project Included:** Full Delphi project source, sample form, and prebuilt Windows executable ready to run out of the box.
* **Self-Contained Units (`uSkiaVirtualTree.pas` + `uSkiaCustomThreadedBase.pas`):** Pure Object Pascal implementation with zero FMX child-control bloat (`TScrollBar`, `TPanel`, etc.).
* **Requirements:** Delphi **11.2+ / 12 / 13** (Win32, Win64, macOS, Linux, iOS, Android) with **FireMonkey (FMX)** and **Skia4Delphi** enabled (`GlobalUseSkia := True`).
