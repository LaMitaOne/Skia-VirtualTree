unit Unit1;

{*******************************************************************************
  TSkVirtualTree showcase demo
*******************************************************************************}
{ A complete demonstration of the TSkiaVirtualTree TreeGrid: typed columns
  (combo, rating, progress, sparkline, toolbar), effects and particle tuning,
  themes, granular hot-track parts, bookmarks, live filtering plus a separate
  find / jump control, a real folder browser with lazily decoded image
  thumbnails, a benchmark of 50,000 nodes and a status bar. The right-hand
  inspector is a TTabControl with four tabs (Effects, Hot & Theme, Layout,
  Actions) so every published feature of the tree is directly testable; each
  tab scrolls vertically when the window is small. The entire UI is built in
  code inside FormCreate; the .fmx file stays a minimal form shell. }

interface

uses
  System.SysUtils, System.Types, System.UITypes, System.Classes,
  System.Math, System.StrUtils, System.IOUtils, System.Diagnostics,
  System.Generics.Collections, System.SyncObjs, System.Skia,
  FMX.Types, FMX.Controls, FMX.Forms, FMX.Graphics, FMX.Dialogs,
  FMX.StdCtrls, FMX.Edit, FMX.Controls.Presentation, FMX.ListBox,
  FMX.TabControl, FMX.Layouts, FMX.Menus,
  uSkiaVirtualTree;

type
  { Per-node payload referenced through GetNodeData. The worker-thread
    callbacks read it while a frame renders, so it must stay plain data
    without any FMX reference (see the note at the end of FormCreate). }
  TNodeInfo = record
    Kind: Integer;        // 0 = branch, 1 = leaf, 2 = image file, 3 = folder
    SizeBytes: Int64;     // raw size in bytes (0 for branches)
    Modified: TDateTime;  // file time stamp
    SparkSeed: Integer;   // deterministic seed for the sparkline samples
    ImagePath: string;    // full path when Kind = 2, otherwise ''
    DirPath: string;      // folder path when Kind = 3, otherwise ''
  end;
  PNodeInfo = ^TNodeInfo;

  TForm1 = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
  private
    FTree: TSkiaVirtualTree;
    FThumbCache: TDictionary<string, ISkImage>;
    { Guards FThumbCache: TreeDrawNodeIcon reads and fills it on the worker
      thread while ClearClick / LoadFolderTree flush it on the UI thread. }
    FThumbLock: TCriticalSection;
    FFindStartNode: PVirtualNode;
    FLastOpMs: Int64;
    FFilterEdit: TEdit;
    FFindEdit: TEdit;
    FStatusLabel: TLabel;
    { Inspector: tab control plus the controls the handlers read back. }
    FInspector: TTabControl;
    FComboDelete: TComboBox;
    FComboClear: TComboBox;
    FComboAdd: TComboBox;
    FComboExpand: TComboBox;
    FComboScroll: TComboBox;
    FComboFPS: TComboBox;
    FLabelFPS: TLabel;
    FLabelCount: TLabel;
    FLabelSize: TLabel;
    FLabelGravity: TLabel;
    FLabelDuration: TLabel;
    FTrackFPS: TTrackBar;
    FTrackCount: TTrackBar;
    FTrackSize: TTrackBar;
    FTrackGravity: TTrackBar;
    FTrackDuration: TTrackBar;
    { Live-value labels of the layout sliders. }
    FLabelLineWidth: TLabel;
    FLabelIndent: TLabel;
    FLabelArrow: TLabel;
    FLabelNodeHeight: TLabel;
    FLabelHeaderHeight: TLabel;
    FLabelFooterHeight: TLabel;
    FLabelRadius: TLabel;
    FLabelFontSize: TLabel;
    FCheckRotate: TCheckBox;
    FComboTheme: TComboBox;
    FComboHotColor: TComboBox;
    FCheckHotTrack: TCheckBox;
    FCheckHtpRowBg: TCheckBox;
    FCheckHtpRowBorder: TCheckBox;
    FCheckHtpRowFont: TCheckBox;
    FCheckHtpCellBg: TCheckBox;
    FCheckHtpCellBorder: TCheckBox;
    FCheckHtpCellFont: TCheckBox;
    FCheckHtpHeaderBg: TCheckBox;
    FCheckHtpHeaderBorder: TCheckBox;
    FCheckHtpHeaderFont: TCheckBox;
    FCheckHtpFooterBg: TCheckBox;
    FCheckHtpFooterBorder: TCheckBox;
    FCheckHtpFooterFont: TCheckBox;
    FCheckHtpExpander: TCheckBox;
    FCheckHtpCheck: TCheckBox;
    FComboLines: TComboBox;
    FTrackLineWidth: TTrackBar;
    FTrackIndent: TTrackBar;
    FTrackArrow: TTrackBar;
    FTrackNodeHeight: TTrackBar;
    FTrackHeaderHeight: TTrackBar;
    FTrackFooterHeight: TTrackBar;
    FTrackRadius: TTrackBar;
    FTrackFontSize: TTrackBar;
    FComboFixed: TComboBox;
    FComboFilterMode: TComboBox;
    FCheckHeader: TCheckBox;
    FCheckFooter: TCheckBox;
    FCheckGrid: TCheckBox;
    FCheckTreeLines: TCheckBox;
    FCheckIcons: TCheckBox;
    FCheckScrollBars: TCheckBox;
    FCheckMulti: TCheckBox;
    FCheckSort: TCheckBox;
    FCheckKeyDel: TCheckBox;
    FCheckReadOnly: TCheckBox;
    FCheckExpanders: TCheckBox;
    FComboCheckType: TComboBox;
    FCheckMultiline: TCheckBox;
    FCheckDisabled: TCheckBox;
    { Custom hint test controls of the Effects tab. }
    FComboHintEffect: TComboBox;
    FTrackHintDelay: TTrackBar;
    FLabelHintDelay: TLabel;
    FCheckShowHints: TCheckBox;
    FCheckTruncHints: TCheckBox;
    { Standard context menu opened through the tree's OnNodeContextPopup. }
    FContextMenu: TPopupMenu;
    procedure BuildToolbar;
    procedure BuildTree;
    procedure BuildInspector;
    procedure BuildStatusBar;
    procedure LoadDemoData;
    procedure UpdateStatus;
    procedure LoadFolderTree(const ADir: string);
    procedure BuildFolderNode(const ADir: string; AParent: PVirtualNode);
    procedure FolderChildren(ANode: PVirtualNode);
    procedure ApplyCyberPreset;
    procedure ApplyExpandImages;
    function MakeExpanderPng(const AGlyph: Char): TStream;
    { UI-thread actions }
    procedure Add50Click(Sender: TObject);
    procedure DeleteSelectedClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    procedure ExpandAllClick(Sender: TObject);
    procedure CollapseAllClick(Sender: TObject);
    procedure NextBookmarkClick(Sender: TObject);
    procedure BenchmarkClick(Sender: TObject);
    procedure LoadFolderClick(Sender: TObject);
    { Filter and find }
    procedure FilterChange(Sender: TObject);
    procedure FindNextClick(Sender: TObject);
    procedure FindEditKeyDown(Sender: TObject; var Key: Word; var KeyChar: WideChar;
      Shift: TShiftState);
    { Inspector handlers }
    procedure DeleteEffectChanged(Sender: TObject);
    procedure ClearEffectChanged(Sender: TObject);
    procedure AddEffectChanged(Sender: TObject);
    procedure ExpandEffectChanged(Sender: TObject);
    procedure ScrollModeChanged(Sender: TObject);
    procedure FPSComboChanged(Sender: TObject);
    procedure FPSTrackChange(Sender: TObject);
    procedure ParticleCountChange(Sender: TObject);
    procedure ParticleSizeChange(Sender: TObject);
    procedure ParticleGravityChange(Sender: TObject);
    procedure ParticleDurationChange(Sender: TObject);
    procedure ParticleRotateClick(Sender: TObject);
    procedure ThemeChanged(Sender: TObject);
    procedure HotColorChanged(Sender: TObject);
    procedure HotPartClick(Sender: TObject);
    procedure LinesChanged(Sender: TObject);
    procedure FilterModeChanged(Sender: TObject);
    procedure FixedChanged(Sender: TObject);
    procedure LayoutTrackChange(Sender: TObject);
    procedure LayoutCheckClick(Sender: TObject);
    procedure CheckTypeChanged(Sender: TObject);
    procedure NodeStateClick(Sender: TObject);
    procedure HintEffectChanged(Sender: TObject);
    procedure HintDelayChange(Sender: TObject);
    procedure HintOptionClick(Sender: TObject);
    procedure ActionClick(Sender: TObject);
    { Tree events (worker-thread safe) }
    procedure TreeGetText(Sender: TObject; ANode: PVirtualNode; AColumn: Integer;
      ATextType: TTextType; var ACellText: string);
    procedure TreeGetSparkline(Sender: TObject; ANode: PVirtualNode;
      AColumn: Integer; var AValues: TArray<Single>);
    procedure TreeDrawNodeIcon(Sender: TObject; const ACanvas: ISkCanvas;
      ANode: PVirtualNode; const ARect: TRectF; var ADefaultDraw: Boolean);
    procedure TreeCompareNodes(Sender: TObject; ANode1, ANode2: PVirtualNode;
      AColumn: Integer; var AResult: Integer);
    procedure TreeGetFooterText(Sender: TObject; AColumn: Integer;
      var AText: string);
    procedure TreeFilterNode(Sender: TObject; ANode: PVirtualNode;
      const AText: string; var AInclude: Boolean);
    procedure TreeInitChildren(Sender: TObject; ANode: PVirtualNode;
      var AChildCount: Integer);
    { Tree events (UI thread) }
    procedure TreeGetCellItems(Sender: TObject; ANode: PVirtualNode;
      AColumn: Integer; var AItems: TStringList);
    procedure TreeCellPick(Sender: TObject; ANode: PVirtualNode; AColumn: Integer;
      const AItems: TStringList; AIndex: Integer; var AAccept: Boolean);
    procedure TreeCellRating(Sender: TObject; ANode: PVirtualNode;
      AColumn: Integer; ARating: Integer);
    procedure TreeCellProgressClick(Sender: TObject; ANode: PVirtualNode;
      AColumn: Integer; APercentage: Integer; var AAccept: Boolean);
    procedure TreeCellButtonClick(Sender: TObject; ANode: PVirtualNode;
      AColumn: Integer; const AButton: string);
    procedure TreeEdited(Sender: TObject; ANode: PVirtualNode; AColumn: Integer);
    procedure TreeGetHint(Sender: TObject; ANode: PVirtualNode; AColumn: Integer;
      var AHintText: string; var AAllow: Boolean);
    procedure TreeChange(Sender: TObject; ANode: PVirtualNode);
    { Context menu wired to OnNodeContextPopup }
    procedure TreeContextPopup(Sender: TObject; ANode: PVirtualNode;
      AColumn: Integer; const ALocalPos, AScreenPos: TPointF;
      var AHandled: Boolean);
    procedure ContextAddSubNode(Sender: TObject);
    procedure ContextEditCell(Sender: TObject);
    procedure ContextToggleBookmark(Sender: TObject);
    procedure ContextDeleteSelected(Sender: TObject);
  public
  end;

var
  Form1: TForm1;

implementation

{$R *.fmx}

const
  { Column indices of the demo grid. }
  ColName = 0;
  ColStatus = 1;
  ColRating = 2;
  ColProgress = 3;
  ColActivity = 4;
  ColSize = 5;
  ColActions = 6;
  ColModified = 7;

  { Status choices offered by the coDropDown column. }
  StatusChoices: array[0..3] of string = ('READY', 'SYNC', 'WARN', 'ARCHIVE');

  { Hot-track color presets of the inspector: the shared HotTrackColor plus
    the per-element border colors derive from these hues. }
  HotAqua = $6600FFFF;
  HotAmber = $66FFC107;
  HotEmerald = $6600E676;
  HotMagenta = $66FF00A8;

  { Geometry of the inspector panel. }
  InspectorWidth = 296;
  InspectorGap = 8;

  { Sender.Tag ids of the shared layout track handler. }
  tagLineWidth = 1;
  tagIndent = 2;
  tagArrow = 3;
  tagNodeHeight = 4;
  tagHeaderHeight = 5;
  tagFooterHeight = 6;
  tagRadius = 7;
  tagFontSize = 8;

  { Sender.Tag ids of the shared layout / hot check handler. }
  tagHeaderVisible = 20;
  tagShowFooter = 21;
  tagGridLines = 22;
  tagTreeLines = 23;
  tagIcons = 24;
  tagScrollBars = 25;
  tagMulti = 26;
  tagSort = 27;
  tagKeyDel = 28;
  tagReadOnly = 29;
  tagHotTrack = 30;
  tagExpanders = 31;
  tagMultiline = 32;
  tagDisabled = 33;
  { Hint option checkboxes of the Effects tab. }
  tagHintShow = 34;
  tagHintTrunc = 35;
  { Hot-track part checkboxes: Tag = tagHtpFirst + Ord(TSkHotTrackPart). }
  tagHtpFirst = 40;

  { Sender.Tag ids of the shared actions handler. }
  tagAddRoot = 60;
  tagAddSub = 61;
  tagInsertBefore = 62;
  tagInsertAfter = 63;
  tagDeleteChildren = 64;
  tagDeleteSelected = 65;
  tagSelectAll = 66;
  tagClearSelection = 67;
  tagEditFocused = 68;
  tagAddBookmark = 69;
  tagToggleBookmark = 70;
  tagPrevBookmark = 71;
  tagNextBookmark = 72;
  tagClearBookmarks = 73;
  tagClearFilter = 74;

function NodeInfo(ANode: PVirtualNode; ATree: TSkiaVirtualTree): PNodeInfo;
begin
  if ANode = nil then
    Exit(nil);
  Result := PNodeInfo(ATree.GetNodeData(ANode));
end;

function FormatSize(const ABytes: Int64): string;
begin
  if ABytes >= 1024 * 1024 then
    Result := Format('%.1f MB', [ABytes / (1024.0 * 1024.0)],
      TFormatSettings.Invariant)
  else
    Result := Format('%d KB', [ABytes div 1024], TFormatSettings.Invariant);
end;

function IsImageFile(const AFileName: string): Boolean;
const
  ImageExts: array[0..4] of string = ('.png', '.jpg', '.jpeg', '.bmp', '.webp');
var
  I: Integer;
  LExt: string;
begin
  LExt := LowerCase(ExtractFileExt(AFileName));
  Result := False;
  for I := 0 to High(ImageExts) do
    if LExt = ImageExts[I] then
      Exit(True);
end;

{ -------------------------------------------------------------------------- }
{ Form setup                                                                  }
{ -------------------------------------------------------------------------- }

procedure TForm1.FormCreate(Sender: TObject);
begin
  { Skia renders every FMX control of this form. The canonical place for
    GlobalUseSkia is the project source before Application.Initialize; the
    demo keeps the assignment here so the unit is self-contained and works
    because FormCreate runs after the FMX.Skia unit is initialized. }
  Caption := 'TSkiaVirtualTree Showcase';
  ClientWidth := 1500;
  ClientHeight := 980;
  Fill.Kind := TBrushKind.Solid;
  Fill.Color := TAlphaColors.Black;
  OnResize := FormResize;
  OnDestroy := FormDestroy;

  FThumbCache := TDictionary<string, ISkImage>.Create;
  FThumbLock := TCriticalSection.Create;
  FFindStartNode := nil;
  FLastOpMs := 0;

  BuildToolbar;
  BuildTree;
  BuildInspector;
  BuildStatusBar;
  LoadDemoData;

  { Threading contract of TSkiaVirtualTree: OnGetText, OnFilterNode,
    OnGetSparkline, OnGetFooterText, OnDrawNodeIcon and OnCompareNodes run
    on the worker thread while a frame renders (under FTreeLock). They read
    only the node records (Caption / SubTexts / GetNodeData payload) and the
    thread-safe cached ISkImage interface - never FMX controls. Everything
    that touches controls (buttons, combos, edits, status label) stays on
    the UI thread. }
end;

procedure TForm1.FormDestroy(Sender: TObject);
begin
  { The tree frees its nodes itself; the caches hold pure interfaces. The
    lock guards the teardown against a worker frame that is still decoding
    a thumbnail, and goes away last. }
  FThumbLock.Enter;
  try
    FThumbCache.Free;
  finally
    FThumbLock.Leave;
  end;
  FThumbLock.Free;
end;

procedure TForm1.FormResize(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.Width := Max(240, ClientWidth - InspectorWidth - InspectorGap - 16);
  FTree.Height := Max(160, ClientHeight - 76);
  if FStatusLabel <> nil then
  begin
    FStatusLabel.Position.Y := ClientHeight - 30;
    FStatusLabel.Width := Max(240, ClientWidth - InspectorWidth - InspectorGap - 16);
  end;
  { The inspector is anchored [akTop, akRight, akBottom]; the explicit
    placement keeps it glued to the right edge even before the first
    anchor-driven resize. }
  if FInspector <> nil then
  begin
    FInspector.Position.X := ClientWidth - InspectorWidth - InspectorGap;
    FInspector.Height := Max(160, ClientHeight - 48);
  end;
end;

{ -------------------------------------------------------------------------- }
{ Toolbar: quick actions, filter and find                                     }
{ -------------------------------------------------------------------------- }

procedure TForm1.BuildToolbar;
var
  LLeft: Single;

  function MakeBtn(const ACaption: string; AWidth: Single;
    AClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Self;
    Result.Position.X := LLeft;
    Result.Position.Y := 8;
    Result.Width := AWidth;
    Result.Height := 26;
    Result.Text := ACaption;
    Result.OnClick := AClick;
    LLeft := LLeft + AWidth + 6;
  end;

  function MakeLabel(const AText: string; AWidth: Single): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Self;
    Result.Position.X := LLeft;
    Result.Position.Y := 12;
    Result.Width := AWidth;
    Result.Height := 18;
    Result.Text := AText;
    Result.StyledSettings := [];
    Result.FontColor := TAlphaColors.White;
    LLeft := LLeft + AWidth + 4;
  end;

begin
  LLeft := 8;
  MakeBtn('Add 50 Nodes', 96, Add50Click);
  MakeBtn('Delete Selected', 108, DeleteSelectedClick);
  MakeBtn('Clear', 56, ClearClick);
  MakeBtn('Expand All', 84, ExpandAllClick);
  MakeBtn('Collapse All', 90, CollapseAllClick);
  MakeBtn('Benchmark 50,000 Nodes', 152, BenchmarkClick);
  MakeBtn('Load Folder...', 96, LoadFolderClick);

  { Live filter: feeds FilterText so non-matching branches fold away while
    matching substrings, cell borders and scrollbar ticks stay highlighted. }
  MakeLabel('Filter:', 34);
  FFilterEdit := TEdit.Create(Self);
  FFilterEdit.Parent := Self;
  FFilterEdit.Position.X := LLeft;
  FFilterEdit.Position.Y := 8;
  FFilterEdit.Width := 170;
  FFilterEdit.Height := 26;
  FFilterEdit.TextPrompt := 'type to filter rows...';
  FFilterEdit.OnChange := FilterChange;
  LLeft := LLeft + 176;

  { Find / jump: locates the next matching node via ScrollIntoView without
    hiding non-matching nodes - a separate mechanism from the filter. }
  MakeLabel('Find:', 30);
  FFindEdit := TEdit.Create(Self);
  FFindEdit.Parent := Self;
  FFindEdit.Position.X := LLeft;
  FFindEdit.Position.Y := 8;
  FFindEdit.Width := 130;
  FFindEdit.Height := 26;
  FFindEdit.TextPrompt := 'jump to row...';
  FFindEdit.OnKeyDown := FindEditKeyDown;
  LLeft := LLeft + 136;
  MakeBtn('Next', 56, FindNextClick);
end;

{ -------------------------------------------------------------------------- }
{ Tree                                                                        }
{ -------------------------------------------------------------------------- }

procedure TForm1.BuildTree;
var
  LMenuItem: TMenuItem;
begin
  FTree := TSkiaVirtualTree.Create(Self);
  FTree.Parent := Self;
  FTree.Position.X := 8;
  FTree.Position.Y := 40;
  FTree.Width := Max(240, ClientWidth - InspectorWidth - InspectorGap - 16);
  FTree.Height := Max(160, ClientHeight - 76);
  FTree.Anchors := [TAnchorKind.akLeft, TAnchorKind.akTop,
    TAnchorKind.akRight, TAnchorKind.akBottom];

  FTree.MultiSelect := True;
  FTree.AutoSort := True;
  FTree.AllowKeyDelete := True;
  FTree.HotTrack := True;
  FTree.ShowFooter := True;
  FTree.FixedColumns := 1;
  FTree.MainColumn := ColName;
  FTree.NodeDataSize := SizeOf(TNodeInfo);

  { Column 0 - Name: auto-spring main column; checkboxes go on leaf nodes,
    image thumbnails are painted lazily in OnDrawNodeIcon. }
  with FTree.Columns.Add do
  begin
    Text := 'Name';
    Width := 330;
    Options := [coVisible, coDraggable, coResizable, coShowDropMark,
      coAllowSort, coAutoSpring];
  end;

  { Column 1 - Status: coDropDown cell fed by OnGetCellItems. }
  with FTree.Columns.Add do
  begin
    Text := 'Status';
    Width := 90;
    CellType := sctDropDown;
  end;

  { Column 2 - Rating: plain digit strings '0'..'5' in the cell text. }
  with FTree.Columns.Add do
  begin
    Text := 'Rating';
    Width := 100;
    CellType := sctRating;
    MaxRating := 5;
    Alignment := taCenter;
  end;

  { Column 3 - Progress: plain digit strings '0'..'100' in the cell text. }
  with FTree.Columns.Add do
  begin
    Text := 'Progress';
    Width := 130;
    CellType := sctProgress;
    ShowProgressText := True;
  end;

  { Column 4 - Activity: TArray<Single> from OnGetSparkline, with the
    pipe-separated cell text as the fallback when the handler exits early. }
  with FTree.Columns.Add do
  begin
    Text := 'Activity';
    Width := 150;
    CellType := sctSparkline;
  end;

  { Column 5 - Size: right-aligned formatted KB / MB text, numeric sort. }
  with FTree.Columns.Add do
  begin
    Text := 'Size';
    Width := 90;
    Alignment := taRightJustify;
  end;

  { Column 6 - Actions: toolbar cell with two buttons per row. }
  with FTree.Columns.Add do
  begin
    Text := 'Actions';
    Width := 110;
    CellType := sctToolbar;
    SetToolbar(['Mk', 'mark', 'Del', 'del']);
  end;

  { Column 7 - Modified: formatted time stamp text. }
  with FTree.Columns.Add do
  begin
    Text := 'Modified';
    Width := 150;
  end;

  { Worker-thread data events (read only pre-stored node data). }
  FTree.OnGetText := TreeGetText;
  FTree.OnGetSparkline := TreeGetSparkline;
  FTree.OnDrawNodeIcon := TreeDrawNodeIcon;
  FTree.OnCompareNodes := TreeCompareNodes;
  FTree.OnGetFooterText := TreeGetFooterText;
  FTree.OnFilterNode := TreeFilterNode;
  FTree.OnInitChildren := TreeInitChildren;

  { UI-thread interaction events. }
  FTree.OnGetCellItems := TreeGetCellItems;
  FTree.OnCellPick := TreeCellPick;
  FTree.OnCellRating := TreeCellRating;
  FTree.OnCellProgressClick := TreeCellProgressClick;
  FTree.OnCellButtonClick := TreeCellButtonClick;
  FTree.OnEdited := TreeEdited;
  FTree.OnChange := TreeChange;
  { Custom hints: the handler below decorates header captions and leaves the }
  { built-in cell / tick texts untouched. }
  FTree.OnGetHint := TreeGetHint;

  { External context menu: a plain TPopupMenu opened through
    OnNodeContextPopup at the exact cursor position. The handlers read
    FTree.ContextNode, so no node pointer is cached. }
  FContextMenu := TPopupMenu.Create(Self);

  LMenuItem := TMenuItem.Create(FContextMenu);
  LMenuItem.Text := 'Add Sub-Node';
  LMenuItem.OnClick := ContextAddSubNode;
  FContextMenu.AddObject(LMenuItem);

  LMenuItem := TMenuItem.Create(FContextMenu);
  LMenuItem.Text := 'Edit Cell (F2)';
  LMenuItem.OnClick := ContextEditCell;
  FContextMenu.AddObject(LMenuItem);

  LMenuItem := TMenuItem.Create(FContextMenu);
  LMenuItem.Text := 'Toggle Bookmark';
  LMenuItem.OnClick := ContextToggleBookmark;
  FContextMenu.AddObject(LMenuItem);

  LMenuItem := TMenuItem.Create(FContextMenu);
  LMenuItem.Text := 'Delete Selected';
  LMenuItem.OnClick := ContextDeleteSelected;
  FContextMenu.AddObject(LMenuItem);

  FTree.OnNodeContextPopup := TreeContextPopup;
end;

{ -------------------------------------------------------------------------- }
{ Inspector panel: TTabControl with four feature tabs                        }
{ -------------------------------------------------------------------------- }

procedure TForm1.BuildInspector;
var
  LY: Single;

  { One vertical content stack per tab, scrolled when the window is small. }
  function NewScrollBox(const ATab: TTabItem): TVertScrollBox;
  begin
    Result := TVertScrollBox.Create(Self);
    Result.Parent := ATab;
    Result.Align := TAlignLayout.Client;
    Result.Margins.Rect := RectF(4, 4, 4, 4);
    Result.Padding.Rect := RectF(2, 2, 2, 2);
  end;

var
  LTab: TTabItem;
  LBox: TVertScrollBox;
  LLabel: TLabel;
  LHalfW: Single;

  { Cursor helpers: everything is placed at (LX, LY) inside the active box.
    The stack metrics are fixed: LPad from the left, LGap between two
    half-width controls, LContentW = the usable width of a tab page. }
  LX: Single;
const
  LPad = 10;
  LGap = 6;
  LContentW = InspectorWidth - 2 * LPad - 22;

  { Caption row above a combo / track: dark text on the light tab pages. }
  procedure AddLabel(const AText: string);
  begin
    LLabel := TLabel.Create(Self);
    LLabel.Parent := LBox;
    LLabel.Position.X := LPad;
    LLabel.Position.Y := LY;
    LLabel.Width := LContentW;
    LLabel.Height := 16;
    LLabel.Text := AText;
    LLabel.StyledSettings := LLabel.StyledSettings - [TStyledSetting.FontColor];
    LLabel.TextSettings.FontColor := $FF1E222B;
    LY := LY + 16;
  end;

  function AddCombo(AOnChange: TNotifyEvent; AItems: array of string;
    ADefault: Integer): TComboBox;
  var
    I: Integer;
  begin
    Result := TComboBox.Create(Self);
    Result.Parent := LBox;
    Result.Position.X := LPad;
    Result.Position.Y := LY;
    Result.Width := LContentW;
    Result.Height := 24;
    for I := 0 to High(AItems) do
      Result.Items.Add(AItems[I]);
    Result.ItemIndex := ADefault;
    Result.OnChange := AOnChange;
    LY := LY + 24 + LGap;
  end;

  function AddTrack(AOnChange: TNotifyEvent; AMin, AMax, ADefault: Integer;
    ATag: Integer): TTrackBar;
  begin
    Result := TTrackBar.Create(Self);
    Result.Parent := LBox;
    Result.Position.X := LPad;
    Result.Position.Y := LY;
    Result.Width := LContentW;
    Result.Height := 22;
    Result.Min := AMin;
    Result.Max := AMax;
    Result.Value := ADefault;
    Result.Tag := ATag;
    Result.OnChange := AOnChange;
    LY := LY + 22 + LGap;
  end;

  { Checkbox at the left or right slot of a two-column row. }
  function AddCheck(const ACaption: string; ATag: Integer;
    ADefault: Boolean; AOnClick: TNotifyEvent; ARight: Boolean): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := LBox;
    if ARight then
      Result.Position.X := LPad + LHalfW + LGap
    else
      Result.Position.X := LPad;
    Result.Position.Y := LY;
    Result.Width := LHalfW;
    Result.Height := 22;
    Result.Text := ACaption;
    Result.IsChecked := ADefault;
    Result.Tag := ATag;
    Result.OnChange := AOnClick;
  end;


  { Button at the left or right slot of a two-column row, or full width. }
  function AddBtn(const ACaption: string; ATag: Integer; AFull: Boolean = False): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := LBox;
    if AFull then
    begin
      Result.Position.X := LPad;
      Result.Width := LContentW;
    end
    else
    begin
      Result.Position.X := LX;
      Result.Width := LHalfW;
    end;
    Result.Position.Y := LY;
    Result.Height := 26;
    Result.Text := ACaption;
    Result.Tag := ATag;
    Result.OnClick := ActionClick;
    LX := LX + LHalfW + LGap;
  end;

  procedure NewRow(AHeight: Single = 28);
  begin
    LY := LY + AHeight;
    LX := LPad;
  end;

begin
  { Right-hand inspector: a TTabControl so every feature group gets its own
    scrollable page. Anchored to the top-right-bottom edge; FormResize keeps
    the explicit X position in sync before the first anchor resize. }
  FInspector := TTabControl.Create(Self);
  FInspector.Parent := Self;
  FInspector.Position.X := ClientWidth - InspectorWidth - InspectorGap;
  FInspector.Position.Y := 40;
  FInspector.Width := InspectorWidth;
  FInspector.Height := Max(160, ClientHeight - 48);
  FInspector.Anchors := [TAnchorKind.akTop, TAnchorKind.akRight,
    TAnchorKind.akBottom];
  FInspector.TabPosition := TTabPosition.Top;

  LHalfW := (LContentW - LGap) * 0.5;

  { ======================= Tab: Effects ======================= }
  LTab := FInspector.Add(TTabItem);
  LTab.Text := 'Effects';
  LBox := NewScrollBox(LTab);
  LX := LPad;
  LY := 4;

  AddLabel('Delete Effect:');
  FComboDelete := AddCombo(DeleteEffectChanged, ['Dust Disintegrate', 'None',
    'Fade Out', 'Slide Away', 'Pixel Sand Fall', 'Shatter'], 0);
  AddLabel('Clear Effect:');
  FComboClear := AddCombo(ClearEffectChanged, ['Pixel Sand Fall', 'None',
    'Fade Out', 'Slide Away', 'Shatter', 'Dust Disintegrate'], 0);
  AddLabel('Add Node Effect:');
  FComboAdd := AddCombo(AddEffectChanged, ['Pop Scale', 'None', 'Fade In',
    'Slide In'], 0);
  AddLabel('Expand Effect:');
  FComboExpand := AddCombo(ExpandEffectChanged, ['Smooth Slide', 'None',
    'Fade Slide'], 0);
  AddLabel('Scroll Mode:');
  FComboScroll := AddCombo(ScrollModeChanged, ['Smooth', 'Instant', 'Elastic'], 0);
  NewRow(2);

  AddLabel('TargetFPS preset:');
  FComboFPS := AddCombo(FPSComboChanged, ['30', '60', '120', '144', '240'], 2);
  AddLabel('TargetFPS: 120');
  FLabelFPS := LLabel;
  FTrackFPS := AddTrack(FPSTrackChange, 15, 240, 120, 0);
  NewRow(2);

  AddLabel('Particles: 10000');
  FLabelCount := LLabel;
  FTrackCount := AddTrack(ParticleCountChange, 100, 10000, 10000, 0);
  AddLabel('Particle Size: 2');
  FLabelSize := LLabel;
  FTrackSize := AddTrack(ParticleSizeChange, 1, 8, 2, 0);
  AddLabel('Gravity: 2400');
  FLabelGravity := LLabel;
  FTrackGravity := AddTrack(ParticleGravityChange, 0, 100, 48, 0);
  AddLabel('Duration: 0.30 s');
  FLabelDuration := LLabel;
  FTrackDuration := AddTrack(ParticleDurationChange, 10, 150, 30, 0);
  FCheckRotate := AddCheck('Particle Rotation', 0, True, ParticleRotateClick, False);
  NewRow(28);

  AddLabel('HintEffect:');
  FComboHintEffect := AddCombo(HintEffectChanged, ['Slide In', 'None',
    'Fade In', 'Pop Scale'], 0);
  AddLabel('HintDelay: 0.45 s');
  FLabelHintDelay := LLabel;
  FTrackHintDelay := AddTrack(HintDelayChange, 0, 30, 9, 0);
  FCheckShowHints := AddCheck('hoShowHints', tagHintShow, True, HintOptionClick, False);
  FCheckTruncHints := AddCheck('hoTruncatedOnly', tagHintTrunc, True, HintOptionClick, True);
  NewRow(28);

  { ======================= Tab: Hot && Theme ======================= }
  LTab := FInspector.Add(TTabItem);
  LTab.Text := 'Hot && Theme';
  LBox := NewScrollBox(LTab);
  LX := LPad;
  LY := 4;

  AddLabel('Theme:');
  FComboTheme := AddCombo(ThemeChanged, ['Dark', 'Light', 'Custom Cyber'], 0);
  AddLabel('Hot Colors:');
  FComboHotColor := AddCombo(HotColorChanged, ['Aqua', 'Amber', 'Emerald',
    'Magenta'], 0);
  NewRow(4);
  FCheckHotTrack := AddCheck('HotTrack on/off', tagHotTrack, True, LayoutCheckClick, False);
  NewRow(28);

  { One checkbox per HotTrackParts element so every combination (e.g. hot
    border + hot font without any background fill) is directly testable. }
  AddLabel('Hot Parts:');
  NewRow(4);
  FCheckHtpRowBg := AddCheck('Row Background', tagHtpFirst + Ord(htpRowBackground),
    False, HotPartClick, False);
  FCheckHtpRowBorder := AddCheck('Row Border', tagHtpFirst + Ord(htpRowBorder),
    False, HotPartClick, True);
  NewRow(24);
  FCheckHtpRowFont := AddCheck('Row Font', tagHtpFirst + Ord(htpRowFont),
    False, HotPartClick, False);
  NewRow(24);
  FCheckHtpCellBg := AddCheck('Cell Background', tagHtpFirst + Ord(htpCellBackground),
    False, HotPartClick, False);
  FCheckHtpCellBorder := AddCheck('Cell Border', tagHtpFirst + Ord(htpCellBorder),
    True, HotPartClick, True);
  NewRow(24);
  FCheckHtpCellFont := AddCheck('Cell Font', tagHtpFirst + Ord(htpCellFont),
    False, HotPartClick, False);
  NewRow(24);
  FCheckHtpHeaderBg := AddCheck('Header Background', tagHtpFirst + Ord(htpHeaderBackground),
    False, HotPartClick, False);
  FCheckHtpHeaderBorder := AddCheck('Header Border', tagHtpFirst + Ord(htpHeaderBorder),
    True, HotPartClick, True);
  NewRow(24);
  FCheckHtpHeaderFont := AddCheck('Header Font', tagHtpFirst + Ord(htpHeaderFont),
    True, HotPartClick, False);
  NewRow(24);
  FCheckHtpFooterBg := AddCheck('Footer Background', tagHtpFirst + Ord(htpFooterBackground),
    False, HotPartClick, False);
  FCheckHtpFooterBorder := AddCheck('Footer Border', tagHtpFirst + Ord(htpFooterBorder),
    True, HotPartClick, True);
  NewRow(24);
  FCheckHtpFooterFont := AddCheck('Footer Font', tagHtpFirst + Ord(htpFooterFont),
    True, HotPartClick, False);
  NewRow(24);
  FCheckHtpExpander := AddCheck('Expander', tagHtpFirst + Ord(htpExpander),
    True, HotPartClick, False);
  FCheckHtpCheck := AddCheck('Check', tagHtpFirst + Ord(htpCheck),
    True, HotPartClick, True);
  NewRow(28);

  { ======================= Tab: Layout ======================= }
  LTab := FInspector.Add(TTabItem);
  LTab.Text := 'Layout';
  LBox := NewScrollBox(LTab);
  LX := LPad;
  LY := 4;

  AddLabel('TreeLineStyle:');
  FComboLines := AddCombo(LinesChanged, ['Solid', 'Dotted', 'None'], 0);
  NewRow(2);

  AddLabel('TreeLineWidth (0.5..4): 1.0');
  FLabelLineWidth := LLabel;
  FTrackLineWidth := AddTrack(LayoutTrackChange, 5, 40, 10, tagLineWidth);
  AddLabel('IndentWidth (8..40): 18');
  FLabelIndent := LLabel;
  FTrackIndent := AddTrack(LayoutTrackChange, 8, 40, 18, tagIndent);
  AddLabel('ArrowSize (6..20): 10');
  FLabelArrow := LLabel;
  FTrackArrow := AddTrack(LayoutTrackChange, 6, 20, 10, tagArrow);
  AddLabel('NodeHeight (18..48): 26');
  FLabelNodeHeight := LLabel;
  FTrackNodeHeight := AddTrack(LayoutTrackChange, 18, 48, 26, tagNodeHeight);
  AddLabel('HeaderHeight (22..52): 30');
  FLabelHeaderHeight := LLabel;
  FTrackHeaderHeight := AddTrack(LayoutTrackChange, 22, 52, 30, tagHeaderHeight);
  AddLabel('FooterHeight (20..48): 26');
  FLabelFooterHeight := LLabel;
  FTrackFooterHeight := AddTrack(LayoutTrackChange, 20, 48, 26, tagFooterHeight);
  AddLabel('SelectionRadius (0..14): 5');
  FLabelRadius := LLabel;
  FTrackRadius := AddTrack(LayoutTrackChange, 0, 14, 5, tagRadius);
  AddLabel('FontSize (9..20): 12');
  FLabelFontSize := LLabel;
  FTrackFontSize := AddTrack(LayoutTrackChange, 9, 20, 12, tagFontSize);
  AddLabel('FixedColumns:');
  FComboFixed := AddCombo(FixedChanged, ['0', '1', '2', '3'], 1);
  NewRow(2);

  { Behaviour switches, two per row where they fit. }
  FCheckHeader := AddCheck('HeaderVisible', tagHeaderVisible, True, LayoutCheckClick, False);
  FCheckFooter := AddCheck('ShowFooter', tagShowFooter, True, LayoutCheckClick, True);
  NewRow(24);
  FCheckGrid := AddCheck('ShowGridLines', tagGridLines, True, LayoutCheckClick, False);
  FCheckTreeLines := AddCheck('ShowTreeLines', tagTreeLines, True, LayoutCheckClick, True);
  NewRow(24);
  FCheckIcons := AddCheck('ShowIcons', tagIcons, True, LayoutCheckClick, False);
  FCheckScrollBars := AddCheck('ShowScrollBars', tagScrollBars, True, LayoutCheckClick, True);
  NewRow(24);
  FCheckMulti := AddCheck('MultiSelect', tagMulti, True, LayoutCheckClick, False);
  FCheckSort := AddCheck('AutoSort', tagSort, True, LayoutCheckClick, True);
  NewRow(24);
  FCheckKeyDel := AddCheck('AllowKeyDelete', tagKeyDel, True, LayoutCheckClick, False);
  FCheckReadOnly := AddCheck('ReadOnly', tagReadOnly, False, LayoutCheckClick, True);
  NewRow(24);
  FCheckExpanders := AddCheck('custom +/- images', tagExpanders, False, LayoutCheckClick, False);
  NewRow(28);

  { ======================= Tab: Actions ======================= }
  LTab := FInspector.Add(TTabItem);
  LTab.Text := 'Actions';
  LBox := NewScrollBox(LTab);
  LX := LPad;
  LY := 4;

  AddBtn('Add Root', tagAddRoot);
  AddBtn('Add Sub-Node', tagAddSub);
  NewRow(28);
  AddBtn('Insert Before', tagInsertBefore);
  AddBtn('Insert After', tagInsertAfter);
  NewRow(28);
  AddBtn('Delete Children', tagDeleteChildren);
  AddBtn('Delete Selected', tagDeleteSelected);
  NewRow(28);
  AddBtn('Select All', tagSelectAll);
  AddBtn('Clear Selection', tagClearSelection);
  NewRow(28);
  AddBtn('Edit Focused (F2)', tagEditFocused, True);
  NewRow(30);

  AddLabel('CheckType:');
  FComboCheckType := AddCombo(CheckTypeChanged, ['None', 'CheckBox',
    'TriStateCheckBox', 'RadioButton'], 0);
  NewRow(2);
  FCheckMultiline := AddCheck('vsMultiline', tagMultiline, False, NodeStateClick, False);
  FCheckDisabled := AddCheck('vsDisabled', tagDisabled, False, NodeStateClick, True);
  NewRow(28);

  AddBtn('Add Bookmark', tagAddBookmark);
  AddBtn('Toggle Bookmark', tagToggleBookmark);
  NewRow(28);
  AddBtn('Prev Bookmark', tagPrevBookmark);
  AddBtn('Next Bookmark', tagNextBookmark);
  NewRow(28);
  AddLabel('Filter Mode:');
  FComboFilterMode := AddCombo(FilterModeChanged, ['Highlight only',
    'Hide non-matching'], 1);
  NewRow(28);
  AddBtn('Clear Bookmarks', tagClearBookmarks);
  AddBtn('Clear Filter', tagClearFilter);
  NewRow(28);

  { The tab control starts on the first page. }
  FInspector.TabIndex := 0;
end;

{ -------------------------------------------------------------------------- }
{ Status bar                                                                 }
{ -------------------------------------------------------------------------- }

procedure TForm1.BuildStatusBar;
begin
  FStatusLabel := TLabel.Create(Self);
  FStatusLabel.Parent := Self;
  FStatusLabel.Position.X := 8;
  FStatusLabel.Position.Y := ClientHeight - 30;
  FStatusLabel.Width := Max(240, ClientWidth - InspectorWidth - InspectorGap - 16);
  FStatusLabel.Height := 24;
  FStatusLabel.Text := '';
  FStatusLabel.StyledSettings := [];
  FStatusLabel.FontColor := TAlphaColors.White;
end;

procedure TForm1.UpdateStatus;
begin
  if (FTree = nil) or (FStatusLabel = nil) then
    Exit;
  FStatusLabel.Text := Format(
    'Nodes: %d    Visible: %d    Selected: %d    Last op: %d ms    |    ' +
    'F2 edit / dropdown    Alt+Down dropdown    0-5 rating    ' +
    'Ctrl+B bookmark    F3 / Shift+F3 bookmarks or matches    ' +
    'Ctrl+C copy TSV    Del particle delete    Shift+Header Click multi-sort    ' +
    'Header Right-Click columns',
    [FTree.NodeCount, FTree.VisibleCount, FTree.SelectedCount, FLastOpMs]);
end;

{ -------------------------------------------------------------------------- }
{ Demo data                                                                   }
{ -------------------------------------------------------------------------- }

procedure TForm1.LoadDemoData;
var
  I, J, K: Integer;
  LRoot, LSub, LLeaf: PVirtualNode;
  LWatch: TStopwatch;

  procedure SeedRow(ANode: PVirtualNode; AKind: Integer; ASize: Int64;
    AYear, AMonth, ADay, AHour, AMin: Integer; ASeed: Integer);
  var
    LSeedInfo: PNodeInfo;
  begin
    LSeedInfo := NodeInfo(ANode, FTree);
    LSeedInfo.Kind := AKind;
    LSeedInfo.SizeBytes := ASize;
    if (AYear > 0) then
      LSeedInfo.Modified := EncodeDate(AYear, AMonth, ADay) + EncodeTime(AHour, AMin, 0, 0)
    else
      LSeedInfo.Modified := 0;
    LSeedInfo.SparkSeed := ASeed;
    LSeedInfo.ImagePath := '';
    LSeedInfo.DirPath := '';
  end;

begin
  LWatch := TStopwatch.StartNew;
  FTree.BeginUpdate;
  try
    for I := 1 to 20 do
      case I mod 3 of
        1: // project folders with two levels of children
          begin
            LRoot := FTree.AddChild(nil, Format('Project Folder %d', [I]));
            SeedRow(LRoot, 0, 0, 2026, 12, (I mod 28) + 1, 14, (I * 7) mod 60, I * 31);
            FTree.CellText[LRoot, ColStatus] := 'READY';
            FTree.CellText[LRoot, ColRating] := IntToStr(I mod 6);
            FTree.CellText[LRoot, ColProgress] := IntToStr((I * 17) mod 101);
            FTree.CellText[LRoot, ColActivity] := '12|17|9|22|31';
            FTree.CellText[LRoot, ColModified] :=
              FormatDateTime('yyyy-mm-dd hh:nn', NodeInfo(LRoot, FTree).Modified);
            for J := 1 to 3 do
            begin
              LSub := FTree.AddChild(LRoot, Format('Subfolder %d.%d', [I, J]));
              SeedRow(LSub, 0, 0, 2026, 12, (I mod 28) + 1, 11, (J * 13) mod 60,
                I * 17 + J);
              FTree.CellText[LSub, ColStatus] := 'SYNC';
              FTree.CellText[LSub, ColRating] := IntToStr(J mod 6);
              FTree.CellText[LSub, ColProgress] := IntToStr((J * 41) mod 101);
              FTree.CellText[LSub, ColActivity] := '4|9|6|11|8';
              FTree.CellText[LSub, ColModified] :=
                FormatDateTime('yyyy-mm-dd hh:nn', NodeInfo(LSub, FTree).Modified);
              for K := 1 to 3 do
              begin
                LLeaf := FTree.AddChild(LSub, Format('Unit_%d_%d_%d.pas', [I, J, K]));
                SeedRow(LLeaf, 1, (12 + (I * 7 + J * 3 + K * 5) mod 240) * 1024,
                  2026, 12, ((I + K) mod 28) + 1, 9, (K * 19) mod 60,
                  I * 13 + J * 7 + K);
                LLeaf.CheckType := ctCheckBox;
                if (I + J + K) mod 2 = 0 then
                  LLeaf.CheckState := csChecked;
                FTree.CellText[LLeaf, ColStatus] := 'READY';
                FTree.CellText[LLeaf, ColRating] := IntToStr((I + J + K) mod 6);
                FTree.CellText[LLeaf, ColProgress] :=
                  IntToStr((I * 29 + J * 11 + K * 7) mod 101);
                FTree.CellText[LLeaf, ColSize] :=
                  FormatSize(NodeInfo(LLeaf, FTree).SizeBytes);
                FTree.CellText[LLeaf, ColModified] :=
                  FormatDateTime('yyyy-mm-dd hh:nn', NodeInfo(LLeaf, FTree).Modified);
              end;
              if (I <= 4) and (J = 1) then
                FTree.Expanded[LSub] := True;
            end;
            if I <= 7 then
              FTree.Expanded[LRoot] := True;
          end;
        2: // asset packs
          begin
            LRoot := FTree.AddChild(nil, Format('Assets %d', [I]));
            SeedRow(LRoot, 0, 0, 2026, 11, (I mod 28) + 1, 16, (I * 5) mod 60, I * 41);
            FTree.CellText[LRoot, ColStatus] := 'WARN';
            FTree.CellText[LRoot, ColRating] := IntToStr(I mod 6);
            FTree.CellText[LRoot, ColProgress] := IntToStr((I * 23) mod 101);
            FTree.CellText[LRoot, ColActivity] := '8|15|12|19|25';
            FTree.CellText[LRoot, ColModified] :=
              FormatDateTime('yyyy-mm-dd hh:nn', NodeInfo(LRoot, FTree).Modified);
            for J := 1 to 4 do
            begin
              LLeaf := FTree.AddChild(LRoot, Format('Texture_%d_%d.png', [I, J]));
              SeedRow(LLeaf, 1,
                Round((0.4 + ((I + J) mod 15) * 0.3) * 1024 * 1024),
                2026, 11, (I mod 28) + 1, 18, (J * 11) mod 60, I * 23 + J * 3);
              LLeaf.CheckType := ctCheckBox;
              FTree.CellText[LLeaf, ColStatus] := 'SYNC';
              FTree.CellText[LLeaf, ColRating] := IntToStr((I * J) mod 6);
              FTree.CellText[LLeaf, ColProgress] :=
                IntToStr((I * 19 + J * 13) mod 101);
              FTree.CellText[LLeaf, ColSize] :=
                FormatSize(NodeInfo(LLeaf, FTree).SizeBytes);
              FTree.CellText[LLeaf, ColModified] :=
                FormatDateTime('yyyy-mm-dd hh:nn', NodeInfo(LLeaf, FTree).Modified);
            end;
            if I <= 5 then
              FTree.Expanded[LRoot] := True;
          end;
      else // plain config leaves at the root level
        begin
          LRoot := FTree.AddChild(nil, Format('Config_%d.json', [I]));
          SeedRow(LRoot, 1, (4 + (I * 3) mod 64) * 1024,
            2026, 12, (I mod 28) + 1, 20, (I * 9) mod 60, I * 7);
          LRoot.CheckType := ctCheckBox;
          FTree.CellText[LRoot, ColStatus] := 'ARCHIVE';
          FTree.CellText[LRoot, ColRating] := IntToStr(I mod 6);
          FTree.CellText[LRoot, ColProgress] := IntToStr((I * 37) mod 101);
          FTree.CellText[LRoot, ColSize] := FormatSize(NodeInfo(LRoot, FTree).SizeBytes);
          FTree.CellText[LRoot, ColModified] :=
            FormatDateTime('yyyy-mm-dd hh:nn', NodeInfo(LRoot, FTree).Modified);
        end;
      end;
  finally
    FTree.EndUpdate;
  end;

  { Pre-seeded bookmarks: a spread over the whole tree plus a tight cluster
    of five adjacent rows so the scrollbar fisheye fan-out and the leader
    lines can be tested immediately. All sibling lists stay sorted and the
    seeding runs over visible root rows only, so the ticks really cluster
    in the scrollbar track. }
  FTree.BeginUpdate;
  try
    LRoot := FTree.GetFirst;
    while LRoot <> nil do
    begin
      if LRoot.Index mod 9 = 3 then
        Include(LRoot.States, vsBookmarked);
      LRoot := FTree.GetNextSibling(LRoot);
    end;
    { The tight cluster: five consecutive root-level rows. }
    LRoot := FTree.GetFirst;
    while (LRoot <> nil) and (LRoot.Index < 2) do
      LRoot := FTree.GetNextSibling(LRoot);
    for I := 0 to 4 do
    begin
      if LRoot = nil then
        Break;
      Include(LRoot.States, vsBookmarked);
      LRoot := FTree.GetNextSibling(LRoot);
    end;
  finally
    FTree.EndUpdate;
  end;

  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

{ -------------------------------------------------------------------------- }
{ Folder browser                                                             }
{ -------------------------------------------------------------------------- }

{ Builds the row of one file-system directory. Sub-directories are marked
  with vsHasChildren so they stay collapsed until the tree asks for their
  children through OnInitChildren; files are materialized immediately. }
procedure TForm1.BuildFolderNode(const ADir: string; AParent: PVirtualNode);
var
  LNode: PVirtualNode;
  LInfo: PNodeInfo;
begin
  LNode := FTree.AddChild(AParent, ExtractFileName(ADir));
  if LNode.Caption = '' then
    LNode.Caption := ADir; // drive roots such as 'C:\'
  LInfo := NodeInfo(LNode, FTree);
  LInfo.Kind := 3;
  LInfo.SizeBytes := 0;
  LInfo.Modified := 0;
  LInfo.SparkSeed := Length(ADir);
  LInfo.ImagePath := '';
  LInfo.DirPath := ADir;
  FTree.CellText[LNode, ColStatus] := 'READY';
  FTree.CellText[LNode, ColRating] := '0';
  FTree.CellText[LNode, ColProgress] := '0';
  FTree.CellText[LNode, ColSize] := '';
  FTree.CellText[LNode, ColModified] := '';
  try
    if Length(TDirectory.GetDirectories(ADir)) > 0 then
      Include(LNode.States, vsHasChildren);
  except
    // unreadable or vanished directory: keep the row without children
    Exclude(LNode.States, vsHasChildren);
  end;
end;

{ Fills the file rows of a directory into the given folder node. Called
  lazily from OnInitChildren (UI thread: expansion is user interaction). }
procedure TForm1.FolderChildren(ANode: PVirtualNode);
var
  LInfo: PNodeInfo;
  LDir: string;
  LSubs, LFiles: TArray<string>;
  I: Integer;
  LChild: PVirtualNode;
  LChildInfo: PNodeInfo;
begin
  LInfo := NodeInfo(ANode, FTree);
  if (LInfo = nil) or (LInfo.DirPath = '') then
    Exit;
  LDir := LInfo.DirPath;

  FTree.BeginUpdate;
  try
    try
      LSubs := TDirectory.GetDirectories(LDir);
    except
      LSubs := nil;
    end;
    for I := 0 to High(LSubs) do
      BuildFolderNode(LSubs[I], ANode);

    try
      LFiles := TDirectory.GetFiles(LDir);
    except
      LFiles := nil;
    end;
    for I := 0 to High(LFiles) do
    begin
      LChild := FTree.AddChild(ANode, ExtractFileName(LFiles[I]));
      LChildInfo := NodeInfo(LChild, FTree);
      LChildInfo.Kind := 1;
      if IsImageFile(LFiles[I]) then
      begin
        LChildInfo.Kind := 2;
        LChildInfo.ImagePath := LFiles[I];
      end;
      try
        LChildInfo.SizeBytes := TFile.GetSize(LFiles[I]);
        LChildInfo.Modified := TFile.GetLastWriteTime(LFiles[I]);
        FTree.CellText[LChild, ColModified] :=
          FormatDateTime('yyyy-mm-dd hh:nn', LChildInfo.Modified);
      except
        LChildInfo.SizeBytes := 0;
        LChildInfo.Modified := 0;
      end;
      LChildInfo.SparkSeed := Length(LFiles[I]);
      LChildInfo.DirPath := '';
      LChild.CheckType := ctCheckBox;
      FTree.CellText[LChild, ColStatus] := 'READY';
      FTree.CellText[LChild, ColRating] := '0';
      FTree.CellText[LChild, ColProgress] := '0';
      FTree.CellText[LChild, ColSize] := FormatSize(LChildInfo.SizeBytes);
    end;
  finally
    FTree.EndUpdate;
  end;
end;

procedure TForm1.LoadFolderTree(const ADir: string);
var
  LWatch: TStopwatch;
begin
  if ADir = '' then
    Exit;
  LWatch := TStopwatch.StartNew;
  FThumbLock.Enter;
  try
    FThumbCache.Clear;
  finally
    FThumbLock.Leave;
  end;
  FTree.BeginUpdate;
  try
    FTree.Clear;
    BuildFolderNode(ADir, nil);
  finally
    FTree.EndUpdate;
  end;
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

procedure TForm1.LoadFolderClick(Sender: TObject);
var
  LDir: string;
begin
  LDir := '';
  if not SelectDirectory('Select a folder to browse', '', LDir) then
    Exit;
  LoadFolderTree(LDir);
end;

{ -------------------------------------------------------------------------- }
{ Quick actions                                                               }
{ -------------------------------------------------------------------------- }

procedure TForm1.Add50Click(Sender: TObject);
begin
  LoadDemoData;
end;

procedure TForm1.DeleteSelectedClick(Sender: TObject);
var
  LWatch: TStopwatch;
begin
  LWatch := TStopwatch.StartNew;
  FTree.DeleteSelectedNodes; // plays the active delete effect
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

procedure TForm1.ClearClick(Sender: TObject);
var
  LWatch: TStopwatch;
begin
  LWatch := TStopwatch.StartNew;
  FTree.Clear; // plays the clear effect
  FThumbLock.Enter;
  try
    FThumbCache.Clear;
  finally
    FThumbLock.Leave;
  end;
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

procedure TForm1.ExpandAllClick(Sender: TObject);
var
  LWatch: TStopwatch;
begin
  LWatch := TStopwatch.StartNew;
  FTree.FullExpand;
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

procedure TForm1.CollapseAllClick(Sender: TObject);
var
  LWatch: TStopwatch;
begin
  LWatch := TStopwatch.StartNew;
  FTree.FullCollapse;
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

procedure TForm1.NextBookmarkClick(Sender: TObject);
begin
  FTree.JumpToNextBookmark(False);
end;

procedure TForm1.BenchmarkClick(Sender: TObject);
var
  LWatch: TStopwatch;
  I: Integer;
  LNode: PVirtualNode;
  LInfo: PNodeInfo;
begin
  { 50,000 flat rows added under a single batching BeginUpdate: the build
    time in ms lands in the status bar. }
  LWatch := TStopwatch.StartNew;
  FTree.BeginUpdate;
  try
    FTree.Clear;
    FTree.AutoSort := False; // flat bulk load, sorting would dominate the time
    for I := 1 to 50000 do
    begin
      LNode := FTree.AddChild(nil, Format('Row %d', [I]));
      LInfo := NodeInfo(LNode, FTree);
      LInfo.Kind := 1;
      LInfo.SizeBytes := Int64(I) * 37;
      LInfo.Modified := 0;
      LInfo.SparkSeed := I;
      LInfo.ImagePath := '';
      LInfo.DirPath := '';
      if I mod 3 = 0 then
        LNode.CheckType := ctCheckBox;
      FTree.CellText[LNode, ColStatus] := StatusChoices[I mod 4];
      FTree.CellText[LNode, ColRating] := IntToStr(I mod 6);
      FTree.CellText[LNode, ColProgress] := IntToStr(I mod 101);
      FTree.CellText[LNode, ColSize] := FormatSize(LInfo.SizeBytes);
    end;
    FTree.AutoSort := True;
  finally
    FTree.EndUpdate;
  end;
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

{ -------------------------------------------------------------------------- }
{ Filter and find                                                             }
{ -------------------------------------------------------------------------- }

procedure TForm1.FilterChange(Sender: TObject);
begin
  { Live filter: branches without matches fold away (vsFiltered), matched
    substrings and cell borders stay highlighted in aqua and the scrollbar
    gains proportional match ticks. }
  FTree.FilterText := FFilterEdit.Text;
  UpdateStatus;
end;

procedure TForm1.FindNextClick(Sender: TObject);
var
  LNeedle: string;
  LNode, LStart, LFirst: PVirtualNode;

  { Case-insensitive substring over every visible column; hidden columns are
    skipped so the find matches exactly what the user can read. }
  function NodeMatches(ANode: PVirtualNode): Boolean;
  var
    LColumn: Integer;
  begin
    if FTree.Columns.Count = 0 then
      Exit(ContainsText(FTree.CellText[ANode, ColName], LNeedle));
    for LColumn := 0 to FTree.Columns.Count - 1 do
      if (coVisible in FTree.Columns[LColumn].Options) and
         ContainsText(FTree.CellText[ANode, LColumn], LNeedle) then
        Exit(True);
    Result := False;
  end;

begin
  { Jump-search: walks every node of the tree - collapsed matches included -
    through GetNext with wrap-around, testing the start node last so a tree
    with a single match still finds it. A hit inside a collapsed branch
    reveals its ancestors: ScrollIntoView expands the whole parent chain and
    centers the row. Non-matching rows stay fully visible: FilterText is
    never touched by this search. }
  LNeedle := FFindEdit.Text;
  if LNeedle = '' then
    Exit;
  LStart := FTree.FocusedNode;
  if LStart = nil then
    LStart := FTree.GetFirst;
  if LStart = nil then
    Exit;

  LFirst := FTree.GetNext(LStart);
  if LFirst = nil then
    LFirst := FTree.GetFirst; // wrap around
  LNode := LFirst;
  repeat
    if (LNode = LStart) and (LNode <> LFirst) then
      Break; // full circle completed without another match
    if NodeMatches(LNode) then
    begin
      FTree.FocusedNode := LNode;
      FTree.ScrollIntoView(LNode, True);
      FFindStartNode := LNode;
      UpdateStatus;
      Exit;
    end;
    LNode := FTree.GetNext(LNode);
    if LNode = nil then
      LNode := FTree.GetFirst; // wrap around
  until False;

  { Every node except the start node has been tested; the start node itself
    is the last candidate so pressing Next on the only existing match still
    reports success and keeps the focus where it is. }
  if NodeMatches(LStart) then
  begin
    FTree.FocusedNode := LStart;
    FTree.ScrollIntoView(LStart, True);
    UpdateStatus;
  end;
end;

procedure TForm1.FindEditKeyDown(Sender: TObject; var Key: Word;
  var KeyChar: WideChar; Shift: TShiftState);
begin
  { Enter in the find box continues the search exactly like the Next button;
    the key is swallowed so the platform beep stays away. }
  if Key = vkReturn then
  begin
    FindNextClick(Sender);
    Key := 0;
  end;
end;

procedure TForm1.TreeChange(Sender: TObject; ANode: PVirtualNode);
begin
  UpdateStatus;
end;

procedure TForm1.TreeEdited(Sender: TObject; ANode: PVirtualNode; AColumn: Integer);
begin
  UpdateStatus;
end;

procedure TForm1.TreeGetHint(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; var AHintText: string; var AAllow: Boolean);
begin
  { Sample OnGetHint wiring: header cells get their caption repeated with the }
  { column index, vetoed for the Status column so its cells stay silent.      }
  { Everything else keeps the built-in text (cell / tick captions).           }
  AAllow := True;
  if ANode = nil then
  begin
    if (AColumn >= 0) and (AColumn < FTree.Columns.Count) then
      AHintText := Format('Column %d: %s', [AColumn, FTree.Columns[AColumn].Text],
        TFormatSettings.Invariant);
    Exit;
  end;
  if AColumn = ColStatus then
    AAllow := False;
end;

{ -------------------------------------------------------------------------- }
{ External context menu (OnNodeContextPopup)                                 }
{ -------------------------------------------------------------------------- }

procedure TForm1.TreeContextPopup(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; const ALocalPos, AScreenPos: TPointF;
  var AHandled: Boolean);
begin
  { Header right clicks stay with the built-in column-visibility menu;
    row and free-area right clicks open the standard TPopupMenu at the
    exact cursor position the tree resolved. }
  if ANode = nil then
  begin
    if AColumn >= 0 then
      AHandled := False
    else
    begin
      FContextMenu.Popup(AScreenPos.X, AScreenPos.Y);
      AHandled := True;
    end;
    Exit;
  end;
  FContextMenu.Popup(AScreenPos.X, AScreenPos.Y);
  AHandled := True;
end;

procedure TForm1.ContextAddSubNode(Sender: TObject);
var
  LParent: PVirtualNode;
begin
  { Adds a child below the row that was right-clicked; without a context
    row the selection anchor (focused node) is used instead. }
  LParent := FTree.ContextNode;
  if LParent = nil then
    LParent := FTree.FocusedNode;
  if LParent <> nil then
  begin
    FTree.AddChild(LParent, 'New sub-node');
    FTree.Expanded[LParent] := True;
  end;
end;

procedure TForm1.ContextEditCell(Sender: TObject);
var
  LNode: PVirtualNode;
begin
  { Opens the inline editor on the clicked row, exactly like F2. }
  LNode := FTree.ContextNode;
  if LNode <> nil then
    FTree.EditNode(LNode, FTree.ContextColumn);
end;

procedure TForm1.ContextToggleBookmark(Sender: TObject);
var
  LNode: PVirtualNode;
begin
  { Pins / unpins the clicked row; the aqua frame + dot appear at once. }
  LNode := FTree.ContextNode;
  if LNode <> nil then
    FTree.ToggleBookmark(LNode);
end;

procedure TForm1.ContextDeleteSelected(Sender: TObject);
begin
  { Same action as the toolbar button; the context row was focused by the }
  { tree before the popup opened, so the selection is already right.     }
  DeleteSelectedClick(Sender);
end;

{ -------------------------------------------------------------------------- }
{ Tree events - worker-thread side                                            }
{ -------------------------------------------------------------------------- }
{ These handlers run on the worker thread while a frame renders. They read
  only pre-stored node records (Caption / SubTexts / GetNodeInfo payload)
  and the thread-safe cached ISkImage entries; they never create, read or
  write FMX controls and never block. }

procedure TForm1.TreeGetText(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; ATextType: TTextType; var ACellText: string);
var
  LInfo: PNodeInfo;
begin
  { The stored text already covers most columns; the raw size is derived
    from the payload so the footer can total the exact byte values. }
  if (AColumn = ColSize) and (ACellText = '') then
  begin
    LInfo := NodeInfo(ANode, FTree);
    if (LInfo <> nil) and (LInfo.SizeBytes > 0) then
      ACellText := FormatSize(LInfo.SizeBytes);
  end;
end;

procedure TForm1.TreeGetSparkline(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; var AValues: TArray<Single>);
var
  LInfo: PNodeInfo;
  I, LSeed: Integer;
begin
  { Leave AValues empty when the cell already holds explicit samples (e.g.
    '8|15|12|19|25' or '0|0|0|0|0') so DrawSparklineCell parses the text. }
  if Trim(FTree.CellText[ANode, AColumn]) <> '' then
    Exit;

  { Deterministic pseudo activity history for rows without cell text;
    remove the code below if empty cells should render no sparkline. }
  LInfo := NodeInfo(ANode, FTree);
  if LInfo <> nil then
    LSeed := LInfo.SparkSeed
  else
    LSeed := 0;
  SetLength(AValues, 24);
  for I := 0 to High(AValues) do
    AValues[I] := 10 + ((LSeed * 7919 + I * 104729) mod 40);
end;


procedure TForm1.TreeDrawNodeIcon(Sender: TObject; const ACanvas: ISkCanvas;
  ANode: PVirtualNode; const ARect: TRectF; var ADefaultDraw: Boolean);
var
  LInfo: PNodeInfo;
  LImage: ISkImage;
  LScale, LW, LH: Single;
begin
  { Lazy thumbnail decode for image-file rows. OnDrawNodeIcon runs per
    painted (i.e. visible) row only, so off-screen files are never decoded;
    every decoded ISkImage is cached by its full path. The cache is shared
    with the UI thread, so every access runs behind FThumbLock. }
  LInfo := NodeInfo(ANode, FTree);
  if (LInfo = nil) or (LInfo.ImagePath = '') then
    Exit; // keep the built-in folder / document vector glyph

  LImage := nil;
  FThumbLock.Enter;
  try
    if not FThumbCache.TryGetValue(LInfo.ImagePath, LImage) then
    begin
      try
        LImage := TSkImage.MakeFromEncodedFile(LInfo.ImagePath);
      except
        LImage := nil;
      end;
      FThumbCache.Add(LInfo.ImagePath, LImage);
    end;
  finally
    FThumbLock.Leave;
  end;
  if LImage = nil then
    Exit;

  { Aspect-fit into the icon rectangle. }
  LW := ARect.Width;
  LH := ARect.Height;
  if (LImage.Width > 0) and (LImage.Height > 0) then
  begin
    LScale := Min(LW / LImage.Width, LH / LImage.Height);
    LW := LImage.Width * LScale;
    LH := LImage.Height * LScale;
  end;
  ACanvas.DrawImageRect(LImage,
    RectF(ARect.Left + (ARect.Width - LW) / 2,
          ARect.Top + (ARect.Height - LH) / 2,
          ARect.Left + (ARect.Width - LW) / 2 + LW,
          ARect.Top + (ARect.Height - LH) / 2 + LH),
    TSkSamplingOptions.High);
  ADefaultDraw := False;
end;

procedure TForm1.TreeCompareNodes(Sender: TObject; ANode1, ANode2: PVirtualNode;
  AColumn: Integer; var AResult: Integer);
var
  LInfo1, LInfo2: PNodeInfo;
begin
  { Numeric sorting for the value columns (raw bytes / digits), text
    comparison for everything else. }
  case AColumn of
    ColSize:
      begin
        LInfo1 := NodeInfo(ANode1, FTree);
        LInfo2 := NodeInfo(ANode2, FTree);
        if (LInfo1 <> nil) and (LInfo2 <> nil) then
          AResult := CompareValue(LInfo1.SizeBytes, LInfo2.SizeBytes)
        else
          AResult := 0;
      end;
    ColRating:
      AResult := CompareValue(StrToIntDef(FTree.CellText[ANode1, ColRating], 0),
        StrToIntDef(FTree.CellText[ANode2, ColRating], 0));
    ColProgress:
      AResult := CompareValue(StrToIntDef(FTree.CellText[ANode1, ColProgress], 0),
        StrToIntDef(FTree.CellText[ANode2, ColProgress], 0));
  else
    AResult := CompareText(FTree.CellText[ANode1, AColumn],
      FTree.CellText[ANode2, AColumn]);
  end;
end;

procedure TForm1.TreeGetFooterText(Sender: TObject; AColumn: Integer;
  var AText: string);
var
  LNode: PVirtualNode;
  LInfo: PNodeInfo;
  LSum, LCount: Int64;
  LValue: Integer;
  LTotalBytes: Int64;
begin
  { Per-column footer: node / visible counts, selection count, average
    rating and progress, total size. Runs on the worker thread, so it also
    reads only stored node data. }
  case AColumn of
    ColName:
      AText := Format('%d nodes, %d visible', [FTree.NodeCount, FTree.VisibleCount]);
    ColStatus:
      AText := Format('%d selected', [FTree.SelectedCount]);
    ColRating:
      begin
        LSum := 0;
        LCount := 0;
        LNode := FTree.GetFirst;
        while LNode <> nil do
        begin
          if TryStrToInt(FTree.CellText[LNode, ColRating], LValue) then
          begin
            Inc(LSum, LValue);
            Inc(LCount);
          end;
          LNode := FTree.GetNext(LNode);
        end;
        if LCount > 0 then
          AText := Format('avg %.1f', [LSum / LCount], TFormatSettings.Invariant)
        else
          AText := '-';
      end;
    ColProgress:
      begin
        LSum := 0;
        LCount := 0;
        LNode := FTree.GetFirst;
        while LNode <> nil do
        begin
          if TryStrToInt(FTree.CellText[LNode, ColProgress], LValue) then
          begin
            Inc(LSum, LValue);
            Inc(LCount);
          end;
          LNode := FTree.GetNext(LNode);
        end;
        if LCount > 0 then
          AText := Format('avg %d%%', [Round(LSum / LCount)])
        else
          AText := '-';
      end;
    ColSize:
      begin
        LTotalBytes := 0;
        LNode := FTree.GetFirst;
        while LNode <> nil do
        begin
          LInfo := NodeInfo(LNode, FTree);
          if LInfo <> nil then
            Inc(LTotalBytes, LInfo.SizeBytes);
          LNode := FTree.GetNext(LNode);
        end;
        AText := FormatSize(LTotalBytes);
      end;
  else
    AText := '';
  end;
end;

procedure TForm1.TreeFilterNode(Sender: TObject; ANode: PVirtualNode;
  const AText: string; var AInclude: Boolean);
begin
  { AText is the active FilterText of the tree. Case-insensitive substring
    over the main column text; branches whose children match are kept anyway
    (the tree handles that in MatchSubtree), so the handler only answers
    for the node itself. }
  AInclude := ContainsText(FTree.CellText[ANode, ColName], AText);
end;

procedure TForm1.TreeInitChildren(Sender: TObject; ANode: PVirtualNode;
  var AChildCount: Integer);
begin
  { Lazy folder loading: the folder row's children are materialized the
    first time the node is expanded. }
  FolderChildren(ANode);
end;

{ -------------------------------------------------------------------------- }
{ Tree events - UI-thread side                                                }
{ -------------------------------------------------------------------------- }

procedure TForm1.TreeGetCellItems(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; var AItems: TStringList);
var
  I: Integer;
begin
  { Choices of the Status dropdown; AItems[0] highlight follows the current
    cell text automatically. }
  if AColumn <> ColStatus then
    Exit;
  AItems.Clear;
  for I := 0 to High(StatusChoices) do
    AItems.Add(StatusChoices[I]);
end;

procedure TForm1.TreeCellPick(Sender: TObject; ANode: PVirtualNode; AColumn: Integer;
  const AItems: TStringList; AIndex: Integer; var AAccept: Boolean);
begin
  { Validation: every offered status is accepted; an unknown pick is vetoed. }
  AAccept := (AIndex >= 0) and (AIndex < AItems.Count);
end;

procedure TForm1.TreeCellRating(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; ARating: Integer);
begin
  { The new value is already stored as the cell text when this fires; the
    footer averages refresh with the next frame. }
  UpdateStatus;
end;

procedure TForm1.TreeCellProgressClick(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; APercentage: Integer; var AAccept: Boolean);
begin
  { Interactive progress: the clicked position becomes the new value. }
  AAccept := (APercentage >= 0) and (APercentage <= 100);
  if AAccept then
    FTree.CellText[ANode, AColumn] := IntToStr(APercentage);
end;

procedure TForm1.TreeCellButtonClick(Sender: TObject; ANode: PVirtualNode;
  AColumn: Integer; const AButton: string);
begin
  { Toolbar actions: 'mark' toggles the row bookmark, 'del' removes the row
    with the active delete effect. }
  if AButton = 'mark' then
    FTree.ToggleBookmark(ANode)
  else if AButton = 'del' then
    FTree.DeleteNode(ANode);
  UpdateStatus;
end;

{ -------------------------------------------------------------------------- }
{ Inspector handlers                                                          }
{ -------------------------------------------------------------------------- }
{ Every combo mirrors the enum order of uSkVirtualTree; index 0 is the
  constructor default unless the tree starts elsewhere. The shared track and
  checkbox handlers dispatch through the Sender.Tag constants declared at
  the top of the unit. }

procedure TForm1.DeleteEffectChanged(Sender: TObject);
const
  Effects: array[0..5] of TSkiaTreeDeleteEffect = (deDustDisintegrate, deNone,
    deFadeOut, deSlideAway, dePixelSandFall, deShatter);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.DeleteEffect := Effects[FComboDelete.ItemIndex];
end;

procedure TForm1.ClearEffectChanged(Sender: TObject);
const
  Effects: array[0..5] of TSkiaTreeClearEffect = (cePixelSandFall, ceNone,
    ceFadeOut, ceSlideAway, ceShatter, ceDustDisintegrate);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ClearEffect := Effects[FComboClear.ItemIndex];
end;

procedure TForm1.AddEffectChanged(Sender: TObject);
const
  Effects: array[0..3] of TSkiaTreeAddNodeEffect = (aePopScale, aeNone,
    aeFadeIn, aeSlideIn);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.AddNodeEffect := Effects[FComboAdd.ItemIndex];
end;

procedure TForm1.ExpandEffectChanged(Sender: TObject);
const
  Effects: array[0..2] of TSkiaTreeExpandEffect = (eeSmoothSlide, eeNone,
    eeFadeSlide);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ExpandEffect := Effects[FComboExpand.ItemIndex];
end;

procedure TForm1.ScrollModeChanged(Sender: TObject);
const
  Modes: array[0..2] of TSkiaTreeScrollMode = (smSmooth, smInstant, smElastic);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ScrollMode := Modes[FComboScroll.ItemIndex];
end;

procedure TForm1.FPSComboChanged(Sender: TObject);
const
  Presets: array[0..4] of Integer = (30, 60, 120, 144, 240);
begin
  if (FTree = nil) or (FComboFPS.ItemIndex < 0) then
    Exit;
  FTree.TargetFPS := Presets[FComboFPS.ItemIndex];
  FTrackFPS.Value := FTree.TargetFPS;
  FLabelFPS.Text := 'TargetFPS: ' + IntToStr(FTree.TargetFPS);
end;

procedure TForm1.FPSTrackChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  { Live display of the exact value; the combo deselects whenever the slider
    sits between two presets. }
  FTree.TargetFPS := Round(FTrackFPS.Value);
  FLabelFPS.Text := 'TargetFPS: ' + IntToStr(Round(FTrackFPS.Value));
end;

procedure TForm1.ParticleCountChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ParticleMaxCount := Round(FTrackCount.Value);
  FLabelCount.Text := Format('Particles: %d', [FTree.Effects.ParticleMaxCount],
    TFormatSettings.Invariant);
end;

procedure TForm1.ParticleSizeChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ParticleSize := Round(FTrackSize.Value);
  FLabelSize.Text := Format('Particle Size: %d', [FTree.Effects.ParticleSize],
    TFormatSettings.Invariant);
end;

procedure TForm1.ParticleGravityChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  { Slider 0..100 maps to gravity 0..5000 px/s^2 (default 2400 ~ slider 48). }
  FTree.Effects.ParticleGravity := Round(FTrackGravity.Value) * 50;
  FLabelGravity.Text := Format('Gravity: %d', [Round(FTree.Effects.ParticleGravity)],
    TFormatSettings.Invariant);
end;

procedure TForm1.ParticleDurationChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  { Slider 10..150 maps to 0.1..1.5 s (default 0.30 ~ slider 30). }
  FTree.Effects.AnimDuration := FTrackDuration.Value / 100;
  FLabelDuration.Text := Format('Duration: %.2f s', [FTree.Effects.AnimDuration],
    TFormatSettings.Invariant);
end;

procedure TForm1.ParticleRotateClick(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ParticleRotation := FCheckRotate.IsChecked;
end;

procedure TForm1.ThemeChanged(Sender: TObject);
const
  Themes: array[0..2] of TSkiaTreeTheme = (sttDark, sttLight, sttCustom);
begin
  if FTree = nil then
    Exit;
  FTree.Theme := Themes[FComboTheme.ItemIndex];
  if FComboTheme.ItemIndex = 2 then
    ApplyCyberPreset;
end;

procedure TForm1.ApplyCyberPreset;
begin
  { Custom "Cyber / Yutani" preset: editing any color switches the theme to
  sttCustom automatically, so the preset is applied color by color after
  selecting sttCustom (which is a no-op switch). The hot colors follow the
  cyan accent so the HotTrackParts demo glows in the same hue. }
  FTree.Theme := sttCustom;
  FTree.Colors.BeginUpdateColors;
  try
    FTree.Colors.Accent := $FF00E5FF;
    FTree.Colors.ArrowColor := $FF5A6C7E;
    FTree.Colors.ArrowExpandedColor := $FF00E5FF;
    FTree.Colors.ArrowHotColor := $FF00E5FF;
    FTree.Colors.Background := $FF0A0E14;
    FTree.Colors.CellHotBackground := $2600E5FF;
    FTree.Colors.CellHotBorder := $B300E5FF;
    FTree.Colors.CellHotText := $FFBFFAFF;
    FTree.Colors.CheckMark := $FF00E5FF;
    FTree.Colors.FocusBorderColor := $FF00E5FF;
    FTree.Colors.FooterHotBackground := $2600E5FF;
    FTree.Colors.FooterHotBorder := $8C00E5FF;
    FTree.Colors.FooterHotText := $FFBFFAFF;
    FTree.Colors.GridLine := $FF16222E;
    FTree.Colors.HeaderBackground := $FF0D131C;
    FTree.Colors.HeaderBorder := $FF1E3A4F;
    FTree.Colors.HeaderHot := $FF16222E;
    FTree.Colors.HeaderHotBackground := $2600E5FF;
    FTree.Colors.HeaderHotBorder := $8C00E5FF;
    FTree.Colors.HeaderHotText := $FFBFFAFF;
    FTree.Colors.HeaderText := $FF7FE7FF;
    FTree.Colors.HintBackground := $FF0A1622;
    FTree.Colors.HintBorder := 0;
    FTree.Colors.HintText := $FFBFFAFF;
    FTree.Colors.Row := $FF0F1923;
    FTree.Colors.RowAlternate := $FF12202C;
    FTree.Colors.RowHot := $FF1A2C3C;
    FTree.Colors.RowHotBackground := $3300E5FF;
    FTree.Colors.RowHotBorder := $8C00E5FF;
    FTree.Colors.RowHotText := $FFBFFAFF;
    FTree.Colors.RowSelected := $FF123B4A;
    FTree.Colors.ScrollBar := $FF41586B;
    FTree.Colors.ScrollBarHot := $FF6FA3B8;
    FTree.Colors.Text := $FFC9E7F2;
    FTree.Colors.TextDisabled := $FF5C707E;
    FTree.Colors.TreeLine := $FF234456;
    FTree.Colors.HotTrackColor := $6600E5FF;
  finally
    FTree.Colors.EndUpdateColors;
  end;
end;

procedure TForm1.HotColorChanged(Sender: TObject);
const
  Colors: array[0..3] of TAlphaColor = (HotAqua, HotAmber, HotEmerald,
    HotMagenta);
  { Opaque text tint of each preset for the per-element hot fonts. }
  TextColors: array[0..3] of TAlphaColor = ($FF9FF7FF, $FFFFE29A, $FF9FFFC5,
    $FFFFB0E0);
  { Opacities of the per-element background / border colors. }
  AlphaBackground = $33;
  AlphaBackgroundSoft = $26;
  AlphaBorder = $8C;
  AlphaBorderStrong = $B3;
var
  LIndex: Integer;

  { Recombines the preset hue with a new alpha channel. }
  function Tint(const AColor: TAlphaColor; AAlpha: Byte): TAlphaColor;
  begin
    Result := (Cardinal(AAlpha) shl 24) or (AColor and $00FFFFFF);
  end;

begin
  if FTree = nil then
    Exit;
  LIndex := FComboHotColor.ItemIndex;
  if LIndex < 0 then
    Exit;
  { The preset tints the shared HotTrackColor (expander / check washes) and
    every per-element hot color so borders, fonts and optional backgrounds
    follow the chosen hue. }
  FTree.Colors.BeginUpdateColors;
  try
    FTree.Colors.HotTrackColor := Colors[LIndex];
    FTree.Colors.RowHotBackground := Tint(Colors[LIndex], AlphaBackground);
    FTree.Colors.RowHotBorder := Tint(Colors[LIndex], AlphaBorder);
    FTree.Colors.RowHotText := TextColors[LIndex];
    FTree.Colors.CellHotBackground := Tint(Colors[LIndex], AlphaBackgroundSoft);
    FTree.Colors.CellHotBorder := Tint(Colors[LIndex], AlphaBorderStrong);
    FTree.Colors.CellHotText := TextColors[LIndex];
    FTree.Colors.HeaderHotBackground := Tint(Colors[LIndex], AlphaBackgroundSoft);
    FTree.Colors.HeaderHotBorder := Tint(Colors[LIndex], AlphaBorder);
    FTree.Colors.HeaderHotText := TextColors[LIndex];
    FTree.Colors.FooterHotBackground := Tint(Colors[LIndex], AlphaBackgroundSoft);
    FTree.Colors.FooterHotBorder := Tint(Colors[LIndex], AlphaBorder);
    FTree.Colors.FooterHotText := TextColors[LIndex];
  finally
    FTree.Colors.EndUpdateColors;
  end;
end;

procedure TForm1.HotPartClick(Sender: TObject);
var
  LParts: TSkHotTrackParts;
  LPart: TSkHotTrackPart;
  LControl: TCheckBox;
  LIndex: Integer;
begin
  if FTree = nil then
    Exit;
  { Every part checkbox carries its TSkHotTrackPart ordinal in Tag; the
    shared handler rebuilds HotTrackParts from the current IsChecked states
    so toggling one part never disturbs the others. }
  LParts := [];
  for LPart := Low(TSkHotTrackPart) to High(TSkHotTrackPart) do
  begin
    LIndex := tagHtpFirst + Ord(LPart);
    LControl := nil;
    case LPart of
      htpRowBackground: LControl := FCheckHtpRowBg;
      htpRowBorder: LControl := FCheckHtpRowBorder;
      htpRowFont: LControl := FCheckHtpRowFont;
      htpCellBackground: LControl := FCheckHtpCellBg;
      htpCellBorder: LControl := FCheckHtpCellBorder;
      htpCellFont: LControl := FCheckHtpCellFont;
      htpHeaderBackground: LControl := FCheckHtpHeaderBg;
      htpHeaderBorder: LControl := FCheckHtpHeaderBorder;
      htpHeaderFont: LControl := FCheckHtpHeaderFont;
      htpFooterBackground: LControl := FCheckHtpFooterBg;
      htpFooterBorder: LControl := FCheckHtpFooterBorder;
      htpFooterFont: LControl := FCheckHtpFooterFont;
      htpExpander: LControl := FCheckHtpExpander;
      htpCheck: LControl := FCheckHtpCheck;
    end;
    if (LControl <> nil) and LControl.IsChecked then
      Include(LParts, LPart);
  end;
  FTree.HotTrackParts := LParts;
end;

procedure TForm1.LinesChanged(Sender: TObject);
const
  Styles: array[0..2] of TSkiaTreeLineStyle = (tlsSolid, tlsDotted, tlsNone);
begin
  if FTree = nil then
    Exit;
  FTree.TreeLineStyle := Styles[FComboLines.ItemIndex];
end;

procedure TForm1.FixedChanged(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.FixedColumns := FComboFixed.ItemIndex; // '0'..'3'
end;

{ Filter mode combo: 'Highlight only' keeps every row visible and only
  tints the matches, 'Hide non-matching' collapses the tree to the hits
  (plus their ancestors so the path to a match stays navigable). }
procedure TForm1.FilterModeChanged(Sender: TObject);
const
  Modes: array[0..1] of TSkFilterMode = (fmHighlight, fmHideNonMatching);
begin
  if FTree = nil then
    Exit;
  FTree.FilterMode := Modes[FComboFilterMode.ItemIndex];
end;

procedure TForm1.LayoutTrackChange(Sender: TObject);
begin
  if (FTree = nil) or not (Sender is TTrackBar) then
    Exit;
  { One handler for every layout slider; Tag selects the target property.
    Integer sliders are scaled to their real ranges. }
  case TTrackBar(Sender).Tag of
    tagLineWidth:
      begin
        FTree.TreeLineWidth := TTrackBar(Sender).Value / 10; // 0.5..4.0
        FLabelLineWidth.Text := Format('TreeLineWidth (0.5..4): %.1f',
          [FTree.TreeLineWidth], TFormatSettings.Invariant);
      end;
    tagIndent:
      begin
        FTree.IndentWidth := Round(TTrackBar(Sender).Value); // 8..40
        FLabelIndent.Text := Format('IndentWidth (8..40): %d',
          [Round(FTree.IndentWidth)], TFormatSettings.Invariant);
      end;
    tagArrow:
      begin
        FTree.ArrowSize := Round(TTrackBar(Sender).Value); // 6..20
        FLabelArrow.Text := Format('ArrowSize (6..20): %d',
          [Round(FTree.ArrowSize)], TFormatSettings.Invariant);
      end;
    tagNodeHeight:
      begin
        FTree.DefaultNodeHeight := Round(TTrackBar(Sender).Value); // 18..48
        FLabelNodeHeight.Text := Format('NodeHeight (18..48): %d',
          [Round(FTree.DefaultNodeHeight)], TFormatSettings.Invariant);
      end;
    tagHeaderHeight:
      begin
        FTree.HeaderHeight := Round(TTrackBar(Sender).Value); // 22..52
        FLabelHeaderHeight.Text := Format('HeaderHeight (22..52): %d',
          [Round(FTree.HeaderHeight)], TFormatSettings.Invariant);
      end;
    tagFooterHeight:
      begin
        FTree.FooterHeight := Round(TTrackBar(Sender).Value); // 20..48
        FLabelFooterHeight.Text := Format('FooterHeight (20..48): %d',
          [Round(FTree.FooterHeight)], TFormatSettings.Invariant);
      end;
    tagRadius:
      begin
        FTree.SelectionBorderRadius := Round(TTrackBar(Sender).Value); // 0..14
        FLabelRadius.Text := Format('SelectionRadius (0..14): %d',
          [Round(FTree.SelectionBorderRadius)], TFormatSettings.Invariant);
      end;
    tagFontSize:
      begin
        FTree.FontSize := Round(TTrackBar(Sender).Value); // 9..20
        FLabelFontSize.Text := Format('FontSize (9..20): %d',
          [Round(FTree.FontSize)], TFormatSettings.Invariant);
      end;
  end;
end;

procedure TForm1.LayoutCheckClick(Sender: TObject);
var
  LChecked: Boolean;
begin
  if (FTree = nil) or not (Sender is TCheckBox) then
    Exit;
  LChecked := TCheckBox(Sender).IsChecked;
  case TCheckBox(Sender).Tag of
    tagHeaderVisible: FTree.HeaderVisible := LChecked;
    tagShowFooter: FTree.ShowFooter := LChecked;
    tagGridLines: FTree.ShowGridLines := LChecked;
    tagTreeLines: FTree.ShowTreeLines := LChecked;
    tagIcons: FTree.ShowIcons := LChecked;
    tagScrollBars: FTree.ShowScrollBars := LChecked;
    tagMulti: FTree.MultiSelect := LChecked;
    tagSort: FTree.AutoSort := LChecked;
    tagKeyDel: FTree.AllowKeyDelete := LChecked;
    tagReadOnly: FTree.ReadOnly := LChecked;
    tagHotTrack: FTree.HotTrack := LChecked;
    tagExpanders:
      begin
        { Raster '+' / '-' pair drawn on a TSkSurface and encoded to PNG, then
          loaded through LoadExpandImagesFromStream exactly as a custom image
          pair would be shipped by an application. }
        if LChecked then
          ApplyExpandImages
        else
          FTree.ClearExpandImages; // back to the built-in vector chevrons
      end;
  end;
end;

procedure TForm1.CheckTypeChanged(Sender: TObject);
const
  Types: array[0..3] of TCheckType = (ctNone, ctCheckBox, ctTriStateCheckBox,
    ctRadioButton);
var
  LNode: PVirtualNode;
  LSibling: PVirtualNode;
begin
  if FTree = nil then
    Exit;
  { Applies the chosen check type live to the focused node. Radio buttons
    make sense for a sibling group, so every sibling of the focused node
    gets the radio type as well - one group per parent. }
  LNode := FTree.FocusedNode;
  if LNode = nil then
    Exit;
  case Types[FComboCheckType.ItemIndex] of
    ctNone:
      begin
        LNode.CheckType := ctNone;
        FTree.InvalidateNode(LNode);
      end;
    ctCheckBox, ctTriStateCheckBox:
      begin
        LNode.CheckType := Types[FComboCheckType.ItemIndex];
        FTree.InvalidateNode(LNode);
      end;
    ctRadioButton:
      begin
        LSibling := LNode.Parent;
        if LSibling <> nil then
          LSibling := LSibling.FirstChild
        else
          LSibling := FTree.GetFirst;
        while LSibling <> nil do
        begin
          LSibling.CheckType := ctRadioButton;
          LSibling := LSibling.NextSibling;
        end;
        FTree.InvalidateNode(LNode);
      end;
  end;
end;

procedure TForm1.NodeStateClick(Sender: TObject);
var
  LNode: PVirtualNode;
begin
  if (FTree = nil) or not (Sender is TCheckBox) then
    Exit;
  LNode := FTree.FocusedNode;
  if LNode = nil then
    Exit;
  { Toggles vsMultiline / vsDisabled on the focused row for live testing. }
  case TCheckBox(Sender).Tag of
    tagMultiline:
      if TCheckBox(Sender).IsChecked then
        Include(LNode.States, vsMultiline)
      else
        Exclude(LNode.States, vsMultiline);
    tagDisabled:
      if TCheckBox(Sender).IsChecked then
        Include(LNode.States, vsDisabled)
      else
        Exclude(LNode.States, vsDisabled);
  end;
  FTree.InvalidateNode(LNode);
end;

procedure TForm1.HintEffectChanged(Sender: TObject);
const
  Effects: array[0..3] of TSkiaTreeAddNodeEffect = (aeSlideIn, aeNone,
    aeFadeIn, aePopScale);
begin
  if (FTree = nil) or (FComboHintEffect.ItemIndex < 0) then
    Exit;
  FTree.HintEffect := Effects[FComboHintEffect.ItemIndex];
end;

procedure TForm1.HintDelayChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  { Live display of the exact dwell time; the slider covers 0.0..1.5 s in }
  { 0.05 s steps (slider 0..30). }
  FTree.HintDelay := FTrackHintDelay.Value / 20;
  FLabelHintDelay.Text := Format('HintDelay: %.2f s', [FTree.HintDelay],
    TFormatSettings.Invariant);
end;

procedure TForm1.HintOptionClick(Sender: TObject);
var
  LOptions: TSkHintOptions;
begin
  if (FTree = nil) or not (Sender is TCheckBox) then
    Exit;
  { Both checkboxes rebuild the option set so toggling one never disturbs }
  { the other. }
  LOptions := [];
  if FCheckShowHints.IsChecked then
    Include(LOptions, hoShowHints);
  if FCheckTruncHints.IsChecked then
    Include(LOptions, hoTruncatedOnly);
  Include(LOptions, hoHeaderHints);
  Include(LOptions, hoTrackTicks);
  FTree.HintOptions := LOptions;
end;

procedure TForm1.ActionClick(Sender: TObject);
var
  LNode, LRelative: PVirtualNode;
  LWatch: TStopwatch;
begin
  if (FTree = nil) or not (Sender is TControl) then
    Exit;
  LWatch := TStopwatch.StartNew;
  case TControl(Sender).Tag of
    tagAddRoot:
      begin
        { A fresh root node: plays the active AddNodeEffect (slide-in etc.)
          on a top level row. }
        LNode := FTree.AddChild(nil, Format('Root Item %d', [FTree.RootNode.ChildCount + 1]));
        FTree.FocusedNode := LNode;
      end;
    tagAddSub:
      begin
        { Sub-node under the focused parent: expands it first so the new
          child is visible and its add animation (aeSlideIn vertical part)
          can be watched. }
        LNode := FTree.FocusedNode;
        if LNode = nil then
          LNode := FTree.GetFirst;
        if LNode <> nil then
        begin
          FTree.Expanded[LNode] := True;
          LNode := FTree.AddChild(LNode, Format('Sub Item %d', [LNode.ChildCount + 1]));
          FTree.FocusedNode := LNode;
          FTree.ScrollIntoView(LNode, False);
        end;
      end;
    tagInsertBefore, tagInsertAfter:
      begin
        LRelative := FTree.FocusedNode;
        if LRelative = nil then
          LRelative := FTree.GetFirst;
        if LRelative <> nil then
        begin
          if TControl(Sender).Tag = tagInsertBefore then
            LNode := FTree.InsertNode(LRelative, amInsertBefore)
          else
            LNode := FTree.InsertNode(LRelative, amInsertAfter);
          FTree.CellText[LNode, ColName] := 'Inserted ' + IntToStr(LNode.Index);
          FTree.FocusedNode := LNode;
        end;
      end;
    tagDeleteChildren:
      begin
        LNode := FTree.FocusedNode;
        if LNode <> nil then
          FTree.DeleteChildren(LNode);
      end;
    tagDeleteSelected:
      FTree.DeleteSelectedNodes; // plays the active delete effect
    tagSelectAll:
      FTree.SelectAll;
    tagClearSelection:
      FTree.ClearSelection;
    tagEditFocused:
      begin
        LNode := FTree.FocusedNode;
        if LNode <> nil then
          FTree.EditNode(LNode, ColName);
      end;
    tagAddBookmark:
      begin
        { Bookmark the focused row without toggling it off again - handy to
          build a marker cluster on purpose. }
        LNode := FTree.FocusedNode;
        if (LNode <> nil) and not (vsBookmarked in LNode.States) then
        begin
          Include(LNode.States, vsBookmarked);
          FTree.InvalidateNode(LNode);
        end;
      end;
    tagToggleBookmark:
      FTree.ToggleBookmark(FTree.FocusedNode);
    tagPrevBookmark:
      FTree.JumpToNextBookmark(True);
    tagNextBookmark:
      FTree.JumpToNextBookmark(False);
    tagClearBookmarks:
      FTree.ClearBookmarks;
    tagClearFilter:
      begin
        FFilterEdit.Text := '';
        FTree.ClearFilter;
      end;
  end;
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
end;

{ Renders one '+' or '-' expander glyph onto a transparent raster surface
  and returns the encoded PNG stream. }
function TForm1.MakeExpanderPng(const AGlyph: Char): TStream;
const
  Size = 20;
var
  LSurface: ISkSurface;
  LPaint: ISkPaint;
begin
  LSurface := TSkSurface.MakeRaster(Size, Size);
  LPaint := TSkPaint.Create;
  LPaint.AntiAlias := True;
  LPaint.Style := TSkPaintStyle.Stroke;
  LPaint.StrokeWidth := 2.2;
  LPaint.Color := $FFD8DAE3;
  LSurface.Canvas.DrawLine(PointF(5, Size / 2), PointF(Size - 5, Size / 2), LPaint);
  if AGlyph = '+' then
    LSurface.Canvas.DrawLine(PointF(Size / 2, 5), PointF(Size / 2, Size - 5), LPaint);
  Result := TMemoryStream.Create;
  LSurface.MakeImageSnapshot.EncodeToStream(Result, TSkEncodedImageFormat.PNG);
  Result.Position := 0;
end;

procedure TForm1.ApplyExpandImages;
var
  LClosed, LOpen: TStream;
begin
  { Loads the rasterized '+' / '-' pair through LoadExpandImagesFromStream
    exactly as a custom image pair would be shipped by an application. }
  LClosed := MakeExpanderPng('+');
  LOpen := MakeExpanderPng('-');
  try
    FTree.LoadExpandImagesFromStream(LClosed, LOpen);
  finally
    LClosed.Free;
    LOpen.Free;
  end;
end;

end.
