# SkiaVirtualTree v0.61

A modern, high-performance **virtualized TreeGrid control for FireMonkey (FMX) and VCL** written in pure **Delphi**, powered by **`TSkiaCustomThreadedBase`** and rendered 100% with **Skia4Delphi**.

[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/LaMitaOne/Skia-VirtualTree)

<img height="500" alt="Unbenannt" src="https://github.com/user-attachments/assets/a837fe4f-d705-439c-b8de-61adf609c92c" />


Sample Video: https://youtu.be/-ectqRxcu9M   

Built to give Delphi developers **zero-boilerplate out-of-the-box usability** like a classic `TTreeView`, combined with **true data virtualization** (`100,000+` nodes), dual FMX/VCL support (`SKTREE_VCL` / `FRAMEWORK_VCL`), multi-column headers, built-in Skia cell editors and data gadgets, granular per-part hot-tracking, custom Skia hint balloons with appear animations, Delphi-style scrollbar bookmark markers, a configurable background render thread (default `120 FPS`, `15..240 FPS` + `AdaptiveFPS`), and smooth animations.

---

## Key Features

### Dual FMX & VCL Support + Configurable Threaded Render Engine
* **Single Codebase for FMX & VCL:** Defaults to FireMonkey (`SKVT_FMX`) and switches cleanly to VCL (`SKVT_VCL`) via the `SKTREE_VCL` or `FRAMEWORK_VCL` project define across both `uSkiaVirtualTree.pas` and `uSkiaCustomThreadedBase.pas`.
* **Powered by `TSkiaCustomThreadedBase`:** QPC-timed background render thread with configurable `TargetFPS` (`15..240 FPS`, default `120 FPS`) and `AdaptiveFPS` (`ActiveTargetFPS`, `IdleTargetFPS`, `IdleTimeoutSec`, `NotifyActivity`, `IdleMode`) so rendering runs smoothly during interaction and throttles down automatically at rest.
* **Explicit Threading Model:** Paint and data callbacks (`OnGetText`, `OnDrawNode`, `OnBeforeCellPaint`, `OnAfterCellPaint`, `OnPaintText`, `OnGetNodeIcon`, `OnDrawNodeIcon`, `OnFilterNode`, `OnGetCellProgress`, `OnGetCellSparkline`, `OnGetCellRating`, `OnGetCellButtons`, `OnGetFooterText`) execute on the worker thread under `FTreeLock` and should read only thread-safe in-memory data rather than touching UI controls directly.

### Zero-Boilerplate Out-of-the-Box Usage & Granular Hot-Tracking
* **Drop & Go:** Place `TSkVirtualTree` on a form and populate it directly with text and sub-columns—no mandatory `OnGetText`, `NodeDataSize`, or manual pointer allocation required just to display items.
* **Per-Part Hot-Tracking (`HotTrackParts`):** Independently toggle background fill, 1 px border, and font color on hover for rows, cells, headers, and footers (`htpRowBackground`, `htpRowBorder`, `htpRowFont`, `htpCellBackground`, `htpCellBorder`, `htpCellFont`, `htpHeaderBackground`, `htpHeaderBorder`, `htpHeaderFont`, `htpFooterBackground`, `htpFooterBorder`, `htpFooterFont`, `htpExpander`, `htpCheck`)—defaulting to crisp border + font highlighting without opaque background overlays, backed by separate `RowHot*`, `CellHot*`, `HeaderHot*`, and `FooterHot*` color properties plus `HotTrackColor`.
* **Custom Skia Hint Balloons (`OnGetHint`):** Native Skia-rendered rounded tooltips (no OS/FMX default hints) supporting `HintOptions` (`hoShowHints`, `hoTruncatedOnly`, `hoHeaderHints`, `hoFooterHints`, `hoFollowCursor`, `hoTrackTicks`), `HintDelay`, `HintAnimDuration`, `HintMaxWidth`, and node-style appear effects (`HintEffect`: `aeNone`, `aeFadeIn`, `aeSlideIn`, `aePopScale`). Hint borders automatically adopt the active hot-border color of the hovered target unless `Colors.HintBorder` is explicitly overridden.
* **Built-In Vector Icons & Custom Expander Images:** Renders crisp Skia vector folder/document icons and configurable expand/collapse chevrons (`ArrowColor`, `ArrowExpandedColor`, `ArrowHotColor`, `ArrowSize`) or custom PNG/stream images (`LoadExpandImagesFromStream` / `ClearExpandImages`) with smooth transitions.
* **Adaptive Header, Footer & Rich Styling:** Automatically hides the header bar when no columns are defined, supports an optional column-aligned bottom footer (`ShowFooter`, `FooterHeight`, `OnGetFooterText`), and exposes full styling controls (`HeaderFont`, `TreeLineStyle` (`tlsNone`, `tlsSolid`, `tlsDotted`), `TreeLineWidth`, `IndentWidth`, `SelectionBorderRadius`, `FocusBorderColor`, and Dark, Light, and Custom/Cyber themes).

### True Virtualization, Filter Modes & Lazy Loading
* **Scales to 100,000+ Nodes:** Lightweight `PVirtualNode` records with O(1) visible-row indexing and O(n) `Clear` ensure fast updates, massive trees, and instant resets.
* **On-Demand Lazy Loading:** Populate deep or massive hierarchies dynamically when parent nodes expand (`OnInitChildren`), and decode custom icons or image thumbnails inside `OnDrawNodeIcon` strictly for rows inside the visible viewport.
* **Live Branch Filtering (`FilterMode`):** Filter in real time via `FilterText` (and optional `OnFilterNode`) with selectable `FilterMode`: `fmHideNonMatching` keeps only matching nodes and their ancestor paths visible, while `fmHighlight` keeps the full tree visible and highlights matched substrings, matched cell borders, and scrollbar match ticks.
* **Custom Per-Node Data:** Attach arbitrary records or objects (`NodeDataSize` / `GetNodeData`) and override cell text dynamically (`OnGetText`) whenever full virtualization is needed.

### Interactive Multi-Column TreeGrid & Built-In Skia Cell Types
* **Column Management, Pinned Columns & Multi-Sort:** Click headers to sort (`AutoSort`, `coAllowSort`), `Shift+Click` for secondary multi-column sorting, drag column dividers to resize (`crHSplit`), double-click dividers to auto-fit, drag headers to reorder (including hidden-column-aware index mapping), right-click headers for a themed column-visibility popup (`coVisible`), choose any tree column (`MainColumn`), and pin leftmost columns (`FixedColumns`) during horizontal scrolling.
* **Skia-Native Cell Types & Inline Editors:**
  * **Themed Dropdown ComboBox (`coDropDown`):** Skia-rendered popup list (`OnGetCellComboItems`, `OnCellComboSelect`) matched to active Dark, Light, or Cyber colors with keyboard navigation and item hover.
  * **Star Rating (`coRating`):** Vector 5-point stars (`MaxRating`, `OnGetCellRating`, `OnCellRatingChange`) with full/half/outline states, hover preview, click commit, and `0`–`5` keys.
  * **Progress Bars (`coProgress`):** Rounded themed bars (`OnGetCellProgress`) with normalized `0..1` values and optional centered text.
  * **Sparklines (`coSparkline`):** Smooth `ISkPath` curves (`OnGetCellSparkline`) with translucent gradient fill underneath.
  * **Inline Mini Action Buttons (`coToolbar`):** Compact pill buttons per cell (`OnGetCellButtons`, `OnCellButtonClick`) with hover highlight and direct hit-testing.

### Scrollbar Bookmarks with Stable Cluster Fan-Out
* **Delphi-Style Track Markers:** Toggle bookmarks per node (`vsBookmarked`, `ToggleBookmark`, `ClearBookmarks`, `JumpToNextBookmark`) to show gutter dots on rows and proportional marker ticks along the vertical scrollbar track for all visible bookmarks and active `FilterText` matches.
* **Stable Cluster Fan-Out:** Hovering near tightly clustered scrollbar ticks gently separates neighboring ticks around the fixed cluster midpoint (rather than chasing the cursor), keeping every marker stationary and easy to click with its animated Skia hint tooltip.

### Smooth Skia Animations & Foreground Dust Particles
* **Kinetic & Elastic Scrolling:** Configurable scroll physics (`smInstant`, `smSmooth`, `smElastic`) paired with modern Skia overlay scrollbars.
* **Individually Gliding Multi-Delete:** When deleting single or multiple selected nodes (`DeleteSelectedNodes`), rows above stay rock-solid while rows below glide smoothly into place (`SlideOffsetY`).
* **Up to `10,000` Foreground Particles:** Separate delete (`DeleteEffect`), clear (`ClearEffect`), add (`AddNodeEffect`: `aeNone`, `aePopScale`, `aeFadeIn`, `aeSlideIn` for both root and child nodes), and expand (`ExpandEffect`) animations (`deDustDisintegrate`, `ceDustDisintegrate`, `dePixelSandFall`, `deShatter`, `deFadeOut`, `deSlideAway`) split `Effects.ParticleMaxCount` (up to `10,000`) across visible affected rows and skip row background pixels so only glyphs, icons, badges, bars, and borders dissolve.

### Complete Interaction, Clipboard & Custom-Draw Pipeline
* **Selection, Clipboard & Keyboard Navigation:** Single and multi-select (`Ctrl+Click`, `Shift+Click`, `Ctrl+Space`, `Shift+Space`, `SelectAll`, `DeleteSelectedNodes`), plain-text row copy (`Ctrl+C` / `CopySelectedToClipboard`, tab-separated columns), full arrow/page navigation, and `700 ms` keyboard type-ahead jump.
* **Checkboxes, Drag & Drop & Inline Editing:** Built-in node checkboxes, tri-state checkboxes, and radio buttons (`ctCheckBox`, `ctTriStateCheckBox`, `ctRadioButton`), drag-and-drop node reordering, and inline cell editing (`F2` or double-click).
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

* **Complete Demo Project Included:** Full Delphi project source, tabbed runtime showcase inspector (`Effects`, `Hot & Theme`, `Layout`, `Actions`), and prebuilt Windows executable ready to run out of the box.
* **Self-Contained Units (`uSkiaVirtualTree.pas` + `uSkiaCustomThreadedBase.pas`):** Pure Object Pascal implementation with zero child-control bloat (`TScrollBar`, `TPanel`, etc.).
* **Requirements:** Delphi **11.2+ / 12 / 13** with **Skia4Delphi** enabled (`GlobalUseSkia := True`) on **FireMonkey (FMX)** (Win32, Win64, macOS, Linux, iOS, Android) or **VCL** (define `SKTREE_VCL` or `FRAMEWORK_VCL`).   


## Changelog

### v0.61
- Fixed property and UI changes waiting for mouse movement before redrawing
- Fixed column drag ghost badge and drop indicator stalling during header reordering
- Fixed HeaderVisible and ShowFooter affecting each other instead of toggling independently
- Fixed missing horizontal row lines and low dark-theme contrast for ShowGridLines
- Fixed DefaultNodeHeight and layout changes not updating existing row heights and scroll bounds
- Fixed ParticleSize being ignored during delete particle spawning
- Fixed combo popup selections not being applied to the target cell
- Fixed missing left text padding and inverted closed/open chevron direction in combo cells
- Fixed DeleteSelectedNodes jumping focus and selection to row 0 instead of the next row (or row above at the bottom, leaving index 0 unselected)
- Fixed off-by-one VCL Ctrl+A..Z shortcut character mapping
- Fixed Shift+Click header sorting clearing secondary sort columns
- Fixed stale hint node references after clearing or detaching nodes
- Fixed OnScroll firing on the worker thread during animated scrolling
- Fixed FMX demo checkboxes reading the previous IsChecked state and unsynchronized cross-thread access to FThumbCache


### v0.6

#### New Features
- **Dual FMX & VCL Support (`SKTREE_VCL` / `FRAMEWORK_VCL`):** Shared `ISkCanvas` render pipeline across both `uSkiaVirtualTree.pas` and `uSkiaCustomThreadedBase.pas`, defaulting to FireMonkey (`SKVT_FMX`) and switching to VCL (`SKVT_VCL`) via project define.
- **Granular Per-Part Hot-Tracking (`HotTrackParts`):** Independently toggle hover background fill, 1 px border, and font color for rows, cells, headers, footers, expanders, and check glyphs (`htpRowBackground`, `htpRowBorder`, `htpRowFont`, `htpCellBackground`, `htpCellBorder`, `htpCellFont`, `htpHeaderBackground`, `htpHeaderBorder`, `htpHeaderFont`, `htpFooterBackground`, `htpFooterBorder`, `htpFooterFont`, `htpExpander`, `htpCheck`), defaulting to border + font highlighting without opaque background overlays, paired with separate `RowHot*`, `CellHot*`, `HeaderHot*`, and `FooterHot*` theme colors.
- **Custom Skia Hint Balloons (`OnGetHint`):** Native Skia-rendered rounded tooltips with multiline wrapping, viewport clamping, hover delay (`HintDelay`), animation duration (`HintAnimDuration`), max width (`HintMaxWidth`), `HintOptions` (`hoShowHints`, `hoTruncatedOnly`, `hoHeaderHints`, `hoFooterHints`, `hoFollowCursor`, `hoTrackTicks`), and node-style appear effects (`HintEffect`: `aeNone`, `aeFadeIn`, `aeSlideIn`, `aePopScale`). Hint borders follow the hovered area's active hot-border color unless `Colors.HintBorder` is explicitly overridden.
- **Selectable Filter Modes (`FilterMode`):** Switch live between `fmHideNonMatching` (keeps matching nodes and their ancestor paths visible) and `fmHighlight` (keeps the full tree visible while highlighting matches, matched cell borders, and scrollbar match ticks).
- **Configurable Frame Rate & `AdaptiveFPS`:** Integrated `TargetFPS` (`15..240 FPS`, default `120 FPS`) and `AdaptiveFPS` (`ActiveTargetFPS`, `IdleTargetFPS`, `IdleTimeoutSec`, `NotifyActivity`, `IdleMode`) from `uSkiaCustomThreadedBase.pas`.
- **Dedicated `ClearEffect` Option (`ceDustDisintegrate`):** Added `ceDustDisintegrate` to `TSkiaTreeClearEffect` and decoupled `Clear` from `DeleteEffect`.
- **Tabbed Runtime Showcase Inspector (`Unit1.pas`):** Rebuilt the right-hand inspector as a 4-tab `TTabControl` (`Effects`, `Hot && Theme`, `Layout`, `Actions`) with uniform stacked labels/controls, equal-width action buttons, live `TargetFPS` and particle sliders, per-part `HotTrackParts` toggles, hint and filter controls, bookmark actions (`Add Bookmark`, `Toggle Bookmark`, `Prev Bookmark`, `Next Bookmark`, `Clear Bookmarks`), check/node-state toggles (`ctNone`, `ctCheckBox`, `ctTriStateCheckBox`, `ctRadioButton`, `vsMultiline`, `vsDisabled`), and a live event log.

#### Fixes & Improvements
- **Immediate Repaint Without Mouse Hover:** Ensured property changes, checkbox/radio toggles, bookmark actions (`Add Bookmark`, `Clear Bookmarks`), filter updates, node state changes (`vsMultiline`, `vsDisabled`), and column updates trigger immediate redraws without waiting for pointer movement over the tree.
- **Stable Scrollbar Bookmark Cluster Fan-Out:** Anchored hover fan-out around each neighboring tick cluster's fixed midpoint with tighter spacing instead of centering on the moving cursor Y coordinate, keeping clustered ticks stationary and easy to click.
- **Respected `ClearEffect` on `Clear`:** Evaluated `FEffects.ClearEffect` directly in `TSkiaVirtualTree.Clear` instead of letting `FEffects.DeleteEffect` override it.
- **O(n) `Clear` Fast Path:** Released root children in a single linear pass after clearing selection and transient node references once, avoiding repeated `UnlinkNode` / `ReindexChildren` sweeps on large flat trees (`50,000` nodes).
- **TreeLine Positioning & Clipping:** Passed the indented node X position (`LBaseX`) to `DrawTreeLines` and clipped lines to the main column bounds so solid and dotted connectors render cleanly without spilling into adjacent columns.
- **Smooth `aeSlideIn` for Root & Child Nodes:** Applied `SkTEaseOutCubic` easing to both horizontal and vertical (`OffsetY`) offsets during node insertion.
- **Hot-Cell & Reorder Bounds Accuracy:** Clipped main-column hot-cell overlays to the main column width and mapped visible header insert indices to collection indices in both `DrawHeader` and `MouseUp` when columns are hidden.
- **Search Across Collapsed Branches & Columns (`Find` / `Next`):** Updated demo search to wrap across all nodes and visible columns case-insensitively, automatically expanding and scrolling collapsed matches into view (including pressing `Enter` in the find box).
- **Inspector Readability & Alignment:** Set high-contrast dark label text on light tab pages, escaped `Hot && Theme`, stacked labels above full-width combos/sliders, and aligned two-column buttons and checkboxes to a consistent grid.

