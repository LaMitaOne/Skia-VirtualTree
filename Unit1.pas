unit Unit1;

{*******************************************************************************
  TSkVirtualTree showcase demo
*******************************************************************************}
{ A complete demonstration of the TSkVirtualTree TreeGrid: typed columns
  (combo, rating, progress, sparkline, toolbar), effects and particle tuning,
  themes, hot-track colors, bookmarks, live filtering plus a separate find /
  jump control, a real folder browser with lazily decoded image thumbnails,
  a benchmark of 50,000 nodes and a status bar. The entire UI is built in
  code inside FormCreate; the .fmx file stays a minimal form shell. }

interface

uses
  System.SysUtils, System.Types, System.UITypes, System.Classes,
  System.Math, System.StrUtils, System.IOUtils, System.Diagnostics,
  System.Generics.Collections, System.Skia,
  FMX.Types, FMX.Controls, FMX.Forms, FMX.Graphics, FMX.Dialogs,
  FMX.StdCtrls, FMX.Edit, FMX.Controls.Presentation, FMX.ListBox,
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
    FFindStartNode: PVirtualNode;
    FLastOpMs: Int64;
    FFilterEdit: TEdit;
    FFindEdit: TEdit;
    FStatusLabel: TLabel;
    FComboDelete: TComboBox;
    FComboClear: TComboBox;
    FComboAdd: TComboBox;
    FComboExpand: TComboBox;
    FComboScroll: TComboBox;
    FComboTheme: TComboBox;
    FComboHotColor: TComboBox;
    FComboLines: TComboBox;
    FComboFixed: TComboBox;
    FComboTreeLines: TComboBox;
    FComboHeader: TComboBox;
    FComboGrid: TComboBox;
    FComboIcons: TComboBox;
    FComboFooter: TComboBox;
    FComboMulti: TComboBox;
    FComboSort: TComboBox;
    FComboKeyDel: TComboBox;
    FComboReadOnly: TComboBox;
    FComboHot: TComboBox;
    FTrackCount: TTrackBar;
    FTrackSize: TTrackBar;
    FTrackGravity: TTrackBar;
    FTrackDuration: TTrackBar;
    FCheckRotate: TCheckBox;
    FCheckExpanders: TCheckBox;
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
    function MakeExpanderPng(const AGlyph: Char): TStream;
    { UI-thread actions }
    procedure Add50Click(Sender: TObject);
    procedure AddChildClick(Sender: TObject);
    procedure DeleteSelectedClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    procedure ExpandAllClick(Sender: TObject);
    procedure CollapseAllClick(Sender: TObject);
    procedure BookmarkClick(Sender: TObject);
    procedure NextBookmarkClick(Sender: TObject);
    procedure BenchmarkClick(Sender: TObject);
    procedure LoadFolderClick(Sender: TObject);
    { Filter and find }
    procedure FilterChange(Sender: TObject);
    procedure FindNextClick(Sender: TObject);
    { Inspector handlers }
    procedure DeleteEffectChanged(Sender: TObject);
    procedure ClearEffectChanged(Sender: TObject);
    procedure AddEffectChanged(Sender: TObject);
    procedure ExpandEffectChanged(Sender: TObject);
    procedure ScrollModeChanged(Sender: TObject);
    procedure ParticleCountChange(Sender: TObject);
    procedure ParticleSizeChange(Sender: TObject);
    procedure ParticleGravityChange(Sender: TObject);
    procedure ParticleDurationChange(Sender: TObject);
    procedure ParticleRotateClick(Sender: TObject);
    procedure ThemeChanged(Sender: TObject);
    procedure HotColorChanged(Sender: TObject);
    procedure LinesChanged(Sender: TObject);
    procedure FixedChanged(Sender: TObject);
    procedure ExpandersClick(Sender: TObject);
    procedure LayoutComboChanged(Sender: TObject);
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
    procedure TreeChange(Sender: TObject; ANode: PVirtualNode);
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

  { Hot-track color presets of the inspector. }
  HotAqua = $6600FFFF;
  HotAmber = $66FFC107;
  HotEmerald = $6600E676;
  HotMagenta = $66FF00A8;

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

  FThumbCache := TDictionary<string, ISkImage>.Create;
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
  { The tree frees its nodes itself; the caches hold pure interfaces. }
  FThumbCache.Free;
end;

procedure TForm1.FormResize(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.Width := Max(240, ClientWidth - 284);
  FTree.Height := Max(160, ClientHeight - 76);
  if FStatusLabel <> nil then
  begin
    FStatusLabel.Position.Y := ClientHeight - 30;
    FStatusLabel.Width := Max(240, ClientWidth - 284);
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
  MakeBtn('Add Child', 76, AddChildClick);
  MakeBtn('Delete Selected', 108, DeleteSelectedClick);
  MakeBtn('Clear', 56, ClearClick);
  MakeBtn('Expand All', 84, ExpandAllClick);
  MakeBtn('Collapse All', 90, CollapseAllClick);
  MakeBtn('Toggle Bookmark', 112, BookmarkClick);
  MakeBtn('Next Bookmark', 100, NextBookmarkClick);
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

  { Find / jump: locates the next matching visible row via ScrollIntoView
    without hiding non-matching nodes - a separate mechanism from the filter. }
  MakeLabel('Find:', 30);
  FFindEdit := TEdit.Create(Self);
  FFindEdit.Parent := Self;
  FFindEdit.Position.X := LLeft;
  FFindEdit.Position.Y := 8;
  FFindEdit.Width := 130;
  FFindEdit.Height := 26;
  FFindEdit.TextPrompt := 'jump to row...';
  LLeft := LLeft + 136;
  MakeBtn('Next', 56, FindNextClick);
end;

{ -------------------------------------------------------------------------- }
{ Tree                                                                        }
{ -------------------------------------------------------------------------- }

procedure TForm1.BuildTree;
begin
  FTree := TSkiaVirtualTree.Create(Self);
  FTree.Parent := Self;
  FTree.Position.X := 8;
  FTree.Position.Y := 40;
  FTree.Width := Max(240, ClientWidth - 284);
  FTree.Height := Max(160, ClientHeight - 76);
FTree.Anchors := [TAnchorKind.akLeft, TAnchorKind.akTop,
  TAnchorKind.akRight, TAnchorKind.akBottom];


  FTree.MultiSelect := True;
  FTree.AutoSort := True;
  FTree.AllowKeyDelete := True;
  FTree.HotTrack := True;
  FTree.Colors.HotTrackColor := $6600FFFF;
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
end;

{ -------------------------------------------------------------------------- }
{ Inspector panel                                                            }
{ -------------------------------------------------------------------------- }

procedure TForm1.BuildInspector;
var
  LX, LY: Single;
  LLabel: TLabel;

  procedure AddLabel(const AText: string; AWidth: Integer);
  begin
    LLabel := TLabel.Create(Self);
    LLabel.Parent := Self;
    LLabel.Position.X := LX;
    LLabel.Position.Y := LY + 3;
    LLabel.Width := AWidth;
    LLabel.Height := 18;
    LLabel.Text := AText;
    LLabel.StyledSettings := [];
    LLabel.FontColor := TAlphaColors.White;
    LX := LX + AWidth + 4;
  end;

  function AddCombo(AOnChange: TNotifyEvent; AItems: array of string;
    ADefault: Integer): TComboBox;
  var
    I: Integer;
  begin
    Result := TComboBox.Create(Self);
    Result.Parent := Self;
    Result.Position.X := LX;
    Result.Position.Y := LY;
    Result.Width := 122;
    Result.Height := 22;
    for I := 0 to High(AItems) do
      Result.Items.Add(AItems[I]);
    Result.ItemIndex := ADefault;
    Result.OnChange := AOnChange;
    LX := LX + 130;
  end;

  function AddTrack(AOnChange: TNotifyEvent; AMin, AMax, ADefault: Integer;
    AWidth: Integer): TTrackBar;
  begin
    Result := TTrackBar.Create(Self);
    Result.Parent := Self;
    Result.Position.X := LX;
    Result.Position.Y := LY;
    Result.Width := AWidth;
    Result.Min := AMin;
    Result.Max := AMax;
    Result.Value := ADefault;
    Result.OnChange := AOnChange;
    LX := LX + AWidth + 8;
  end;

begin
  { Right-hand panel binding the exact effects / theme / behavior properties
    of uSkVirtualTree. Every combo mirrors the published enum order used by
    the tree; index 0 is always the constructor default. The panel is a
    276 px column: label + combo per row, two compact pairs where they fit. }
  LX := ClientWidth - 276;
  LY := 40;

  { Row 1: delete and clear effects. }
  AddLabel('Delete:', 42);
  FComboDelete := AddCombo(DeleteEffectChanged, ['Dust Disintegrate', 'None',
    'Fade Out', 'Slide Away', 'Pixel Sand Fall', 'Shatter'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Clear:', 36);
  FComboClear := AddCombo(ClearEffectChanged, ['Pixel Sand Fall', 'None',
    'Fade Out', 'Slide Away', 'Shatter'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;

  { Row 2: add and expand effects. }
  AddLabel('Add:', 30);
  FComboAdd := AddCombo(AddEffectChanged, ['Pop Scale', 'None', 'Fade In',
    'Slide In'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Expand:', 48);
  FComboExpand := AddCombo(ExpandEffectChanged, ['Smooth Slide', 'None',
    'Fade Slide'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;

  { Row 3: scroll mode and theme. }
  AddLabel('Scroll:', 40);
  FComboScroll := AddCombo(ScrollModeChanged, ['Smooth', 'Instant', 'Elastic'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Theme:', 40);
  FComboTheme := AddCombo(ThemeChanged, ['Dark', 'Light', 'Custom Cyber'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;

  { Row 4: hot-track color preset and tree-line style. }
  AddLabel('Hot Color:', 58);
  FComboHotColor := AddCombo(HotColorChanged, ['Aqua', 'Amber', 'Emerald',
    'Magenta'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Tree Lines:', 66);
  FComboLines := AddCombo(LinesChanged, ['Solid', 'Dotted', 'None'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;

  { Row 5: fixed columns and the custom expander images toggle. }
  AddLabel('Fixed Cols:', 68);
  FComboFixed := AddCombo(FixedChanged, ['0', '1'], 1);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Expanders:', 62);
  FCheckExpanders := TCheckBox.Create(Self);
  FCheckExpanders.Parent := Self;
  FCheckExpanders.Position.X := LX;
  FCheckExpanders.Position.Y := LY;
  FCheckExpanders.Width := 150;
  FCheckExpanders.Height := 22;
  FCheckExpanders.Text := 'custom +/- images';
  FCheckExpanders.IsChecked := False;
  FCheckExpanders.OnClick := ExpandersClick;
  LY := LY + 30;
  LX := ClientWidth - 276;

  { Behavior switches: two Yes/No combos per row. }
  AddLabel('Hot Track:', 62);
  FComboHot := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Multi Sel:', 58);
  FComboMulti := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Auto Sort:', 62);
  FComboSort := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Key Delete:', 72);
  FComboKeyDel := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Read Only:', 62);
  FComboReadOnly := AddCombo(LayoutComboChanged, ['Yes', 'No'], 1);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Grid Lines:', 70);
  FComboGrid := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Show Icons:', 74);
  FComboIcons := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Tree Lines:', 66);
  FComboTreeLines := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Footer:', 44);
  FComboFooter := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 26;
  LX := ClientWidth - 276;
  AddLabel('Header:', 50);
  FComboHeader := AddCombo(LayoutComboChanged, ['Yes', 'No'], 0);
  LY := LY + 30;
  LX := ClientWidth - 276;

  { Particle controls: budget 100..10000, size 1..8, gravity, duration
    (0.1..1.5 s), rotation toggle. }
  AddLabel('Particles (100..10000):', 150);
  FTrackCount := AddTrack(ParticleCountChange, 100, 10000, 10000, 268);
  LY := LY + 32;
  LX := ClientWidth - 276;

  AddLabel('Particle Size (1..8):', 120);
  FTrackSize := AddTrack(ParticleSizeChange, 1, 8, 2, 268);
  LY := LY + 32;
  LX := ClientWidth - 276;

  AddLabel('Gravity:', 50);
  FTrackGravity := AddTrack(ParticleGravityChange, 0, 100, 25, 120);
  FCheckRotate := TCheckBox.Create(Self);
  FCheckRotate.Parent := Self;
  FCheckRotate.Position.X := LX + 8;
  FCheckRotate.Position.Y := LY;
  FCheckRotate.Width := 130;
  FCheckRotate.Height := 22;
  FCheckRotate.Text := 'Rotation';
  FCheckRotate.IsChecked := True;
  FCheckRotate.OnClick := ParticleRotateClick;
  LY := LY + 32;
  LX := ClientWidth - 276;

  AddLabel('Duration (0.1..1.5s):', 122);
  FTrackDuration := AddTrack(ParticleDurationChange, 10, 150, 30, 268);
  LY := LY + 32;
  LX := ClientWidth - 276;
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
  FStatusLabel.Width := Max(240, ClientWidth - 284);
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
  FThumbCache.Clear;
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

procedure TForm1.AddChildClick(Sender: TObject);
var
  LParent: PVirtualNode;
  LWatch: TStopwatch;
begin
  LWatch := TStopwatch.StartNew;
  LParent := FTree.FocusedNode;
  if LParent = nil then
    LParent := FTree.GetFirst;
  if LParent = nil then
    Exit;
  FTree.AddChild(LParent, Format('New Item %d', [LParent.ChildCount + 1]));
  FTree.Expanded[LParent] := True;
  FLastOpMs := LWatch.ElapsedMilliseconds;
  UpdateStatus;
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
  FThumbCache.Clear;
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

procedure TForm1.BookmarkClick(Sender: TObject);
begin
  FTree.ToggleBookmark(FTree.FocusedNode);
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
  LNode: PVirtualNode;
begin
  { Jump-search: finds the next visible row whose text contains the needle
    and scrolls it into view. Non-matching rows stay fully visible - this
    never touches FilterText. The search continues from the focused row and
    wraps around at the end. }
  LNeedle := FFindEdit.Text;
  if LNeedle = '' then
    Exit;
  FFindStartNode := FTree.FocusedNode;
  if FFindStartNode = nil then
    FFindStartNode := FTree.GetFirst;
  if FFindStartNode = nil then
    Exit;

  LNode := FTree.GetNext(FFindStartNode);
  if LNode = nil then
    LNode := FTree.GetFirst; // wrap around
  while LNode <> FFindStartNode do
  begin
    if FTree.IsVisible(LNode) and
       ContainsText(FTree.CellText[LNode, ColName], LNeedle) then
    begin
      FTree.FocusedNode := LNode;
      FTree.ScrollIntoView(LNode, False);
      FFindStartNode := LNode;
      UpdateStatus;
      Exit;
    end;
    LNode := FTree.GetNext(LNode);
    if LNode = nil then
      LNode := FTree.GetFirst; // wrap around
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

{ -------------------------------------------------------------------------- }
{ Tree events - worker-thread side                                            }
{ -------------------------------------------------------------------------- }
{ These six handlers run on the worker thread while a frame renders. They
  read only pre-stored node records (Caption / SubTexts / GetNodeInfo payload)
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
  { Deterministic pseudo activity history; the pipe-separated cell text
    stays as fallback when this handler is not assigned. }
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
    every decoded ISkImage is cached by its full path. }
  LInfo := NodeInfo(ANode, FTree);
  if (LInfo = nil) or (LInfo.ImagePath = '') then
    Exit; // keep the built-in folder / document vector glyph

  if not FThumbCache.TryGetValue(LInfo.ImagePath, LImage) then
  begin
    try
      LImage := TSkImage.MakeFromEncodedFile(LInfo.ImagePath);
    except
      LImage := nil;
    end;
    FThumbCache.Add(LInfo.ImagePath, LImage);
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
  { Case-insensitive substring over the main column text; branches whose
    children match are kept anyway (the tree handles that via
    AChildrenMatched), so the handler only answers for the node itself. }
  AInclude := ContainsText(ANode.Caption, AText);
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
  constructor default. The OnGetCellItems sample below keeps the exact
  event signature required by the tree. }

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
  Effects: array[0..4] of TSkiaTreeClearEffect = (cePixelSandFall, ceNone,
    ceFadeOut, ceSlideAway, ceShatter);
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

procedure TForm1.ParticleCountChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ParticleMaxCount := Round(FTrackCount.Value);
end;

procedure TForm1.ParticleSizeChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  FTree.Effects.ParticleSize := Round(FTrackSize.Value);
end;

procedure TForm1.ParticleGravityChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  { Slider 0..100 maps to gravity 0..5000 px/s^2 (default 2400 ~ slider 48). }
  FTree.Effects.ParticleGravity := Round(FTrackGravity.Value) * 50;
end;

procedure TForm1.ParticleDurationChange(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  { Slider 10..150 maps to 0.1..1.5 s (default 0.30 ~ slider 30). }
  FTree.Effects.AnimDuration := FTrackDuration.Value / 100;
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
  selecting sttCustom (which is a no-op switch). }
  FTree.Theme := sttCustom;
  FTree.Colors.BeginUpdateColors;
  try
    FTree.Colors.Accent := $FF00E5FF;
    FTree.Colors.ArrowColor := $FF5A6C7E;
    FTree.Colors.ArrowExpandedColor := $FF00E5FF;
    FTree.Colors.ArrowHotColor := $FF00E5FF;
    FTree.Colors.Background := $FF0A0E14;
    FTree.Colors.CheckMark := $FF00E5FF;
    FTree.Colors.FocusBorderColor := $FF00E5FF;
    FTree.Colors.GridLine := $FF16222E;
    FTree.Colors.HeaderBackground := $FF0D131C;
    FTree.Colors.HeaderBorder := $FF1E3A4F;
    FTree.Colors.HeaderHot := $FF16222E;
    FTree.Colors.HeaderText := $FF7FE7FF;
    FTree.Colors.Row := $FF0F1923;
    FTree.Colors.RowAlternate := $FF12202C;
    FTree.Colors.RowHot := $FF1A2C3C;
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
begin
  if FTree = nil then
    Exit;
  FTree.Colors.HotTrackColor := Colors[FComboHotColor.ItemIndex];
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
  FTree.FixedColumns := FComboFixed.ItemIndex; // '0' or '1'
end;

procedure TForm1.ExpandersClick(Sender: TObject);
var
  LClosed, LOpen: TStream;
begin
  if FTree = nil then
    Exit;
  if FCheckExpanders.IsChecked then
  begin
    { Raster '+' / '-' pair drawn on a TSkSurface and encoded to PNG, then
      loaded through LoadExpandImagesFromStream exactly as a custom image
      pair would be shipped by an application. }
    LClosed := MakeExpanderPng('+');
    LOpen := MakeExpanderPng('-');
    try
      FTree.LoadExpandImagesFromStream(LClosed, LOpen);
    finally
      LClosed.Free;
      LOpen.Free;
    end;
  end
  else
    FTree.ClearExpandImages; // back to the built-in vector chevrons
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

procedure TForm1.LayoutComboChanged(Sender: TObject);
begin
  if FTree = nil then
    Exit;
  { Yes/No combos in fixed order; ItemIndex 0 = Yes. }
  FTree.HotTrack := FComboHot.ItemIndex = 0;
  FTree.MultiSelect := FComboMulti.ItemIndex = 0;
  FTree.AutoSort := FComboSort.ItemIndex = 0;
  FTree.AllowKeyDelete := FComboKeyDel.ItemIndex = 0;
  FTree.ReadOnly := FComboReadOnly.ItemIndex = 0;
  FTree.ShowGridLines := FComboGrid.ItemIndex = 0;
  FTree.ShowIcons := FComboIcons.ItemIndex = 0;
  FTree.ShowTreeLines := FComboTreeLines.ItemIndex = 0;
  FTree.ShowFooter := FComboFooter.ItemIndex = 0;
  FTree.HeaderVisible := FComboHeader.ItemIndex = 0;
end;

end.
