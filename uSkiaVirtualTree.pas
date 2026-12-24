{******************************************************************************}
{                                                                              }
{  uSkiaVirtualTree v0.61                                                        }
{                                                                              }
{  A modern, high-performance virtualized TreeGrid control for FireMonkey,     }
{  rendered 100% with Skia (Skia4Delphi / FMX.Skia, RAD Studio 11.2+/12/13).   }
{  Now built on TSkiaCustomThreadedBase: all logic and painting run on a       }
{  background thread while the UI thread only blits the finished frame.        }
{                                                                              }
{  Key Features:                                                               }
{  - Threaded Architecture: inherits TSkiaCustomThreadedBase; structure,        }
{    animations and painting happen on the worker thread behind FTreeLock,     }
{    the main thread only composites the pre-rendered snapshot.                }
{  - True 0% Idle CPU: the worker parks on a kernel event whenever nothing     }
{    needs to change; VisualChanged/RequestRender wakes it for one burst       }
{    of frames and it goes back to sleep the moment everything has settled.    }
{  - Physically Accurate Delete Animations: multi-delete captures every row    }
{    separately, spawns additive pixel-sand per row, and lets the rows below   }
{    glide up with per-node slide offsets (rows above never move a pixel).     }
  {  - High-Resolution 2x2 Text-Grain Particles: SKTREE_MAX_PARTICLES = 10000;   }
{    the captured rows are sampled on a 2x2 grid, background-colored pixels    }
{    are skipped, and every remaining letter pixel becomes its own 2x2 sand    }
{    grain with a left-to-right delay wave, per-particle life and alpha fade.  }
{  - Automatic Header Sorting: coAllowSort + AutoSort; clicking a header       }
{    toggles sdAscending/sdDescending and SortTree reindexes siblings           }
{    sequentially (original bug fixed).                                        }
{  - Full Theme/Arrow/Image Configurability: new arrow colors and ArrowSize,   }
{    optional ISkImage expand icons (crossfade/rotation), HeaderFont,           }
{    TreeLineStyle/TreeLineWidth, IndentWidth, SelectionBorderRadius and        }
{    FocusBorderColor.                                                         }
{  - Zero-Boilerplate Out-of-the-Box Usage: Drop on form, call AddChild(nil,   }
{    'Text') and CellText[Node, Col] - no mandatory OnGetText or pointer setup }
{  - True Virtualization: lightweight PVirtualNode records + O(1) visible-row  }
{    indexing for 100,000+ nodes, lazy-loading (OnInitChildren), custom         }
{    per-node user data (NodeDataSize / GetNodeData)                            }
{  - Multi-Column Header: interactive resizing, auto-fit double-click,          }
{    drag-reordering, sorting glyphs, alignment options, resize cursor          }
{  - Rich Interaction & Editing: single/multi-select, full keyboard             }
{    navigation, incremental search, checkboxes/radios, drag & drop and         }
{    inline cell editing (F2 / double-click) kept strictly on the main thread   }
{  - Typed Columns: CellType per column renders built-in combo pickers          }
{    (coDropDown), star ratings (coRating, MaxRating), progress bars            }
{    (coProgress), sparklines (coSparkline) and button toolbars                 }
{    (coToolbar) - all pure-Skia, themed, keyboard-accessible and with          }
{    dedicated events (OnGetCellItems, OnCellPick, OnCellRating, ...)           }
{  - Bookmarks & Match Markers: Ctrl+B toggles a bookmark on the focused        }
{    row (vsBookmarked), bookmarked rows carry an aqua gutter dot and every      }
{    visible bookmark and FilterText match appears as a proportional aqua tick  }
{    inside the vertical scrollbar track, even while scrolled far offscreen.   }
{    Hovering the track fans closely spaced ticks apart around the cursor       }
{    (14 px pitch, hairline leaders back to their true positions) so each one   }
{    can be hovered for its caption and clicked to jump to its row; F3 /        }
{    Shift+F3 cycles bookmarks or, without any, the active matches.             }
{  - Match Highlighting & Type-Ahead: while a FilterText is active or a         }
{    printable-character type-ahead is running (resetting after 0.7 s of        }
{    idle typing, searching across every visible column), all matching          }
{    substrings are highlighted with translucent aqua rounded rects and any      }
{    cell containing a match gets a 1 px aqua inner border.                     }
{  - Custom Skia Hints: cell / header / footer / scrollbar-tick tooltips        }
{    rendered by the tree itself (rounded panel, word-wrapped text, subtle      }
{    shadow) with the add-node effect engine reused for the fade / slide /      }
{    pop-scale reveal; HintOptions selects what shows hints (truncated cells   }
{    only, headers, footers, tick captions), HintDelay times the hover dwell   }
{    and OnGetHint can override or veto every text.                            }
{                                                                              }
{  Threading contract: every frame is produced on the worker thread while      }
{  the tree holds FTreeLock. The data and paint callbacks - OnGetText,           }
{  OnDrawNode, OnBeforeCellPaint, OnAfterCellPaint, OnPaintText, OnGetNodeIcon, }
{  OnDrawNodeIcon, OnFilterNode, OnGetCellItems, OnGetSparkline and              }
{  OnGetFooterText - are invoked under FTreeLock as well (on the worker thread  }
{  while a frame is rendered, on the calling thread for explicit filter and     }
{  popup requests), and so are the typed-column value queries (progress and     }
{  rating cells read their value from the cell text, toolbar buttons come from   }
{  the column definition). These callbacks must never create, access or free    }
{  FMX controls directly and must not block; marshal any UI work to the main    }
{  thread (TThread.Queue) instead. All interaction events - editing, clicks,   }
{  rating picks, progress clicks, toolbar buttons, drag & drop and scrolling -   }
{  always fire on the UI thread and may touch controls.                         }
{                                                                              }
{  Author:  Lara Miriam Tamy Reschke                                           }
{                                                                              }
{******************************************************************************}


unit uSkiaVirtualTree;
{$R-}
{$Q-}

{ Framework switch: identical to uSkiaCustomThreadedBase. The tree builds }
{ against FireMonkey by default; defining SKTREE_VCL or FRAMEWORK_VCL in  }
{ the project options compiles it for the VCL instead. Only the thin host }
{ layer (input overrides, cursor, clipboard, inline editor) follows the   }
{ switch - rendering, layout, effects, hot tracking and hints are shared. }
{$IF Defined(SKTREE_VCL) or Defined(FRAMEWORK_VCL)}
  {$DEFINE SKVT_VCL}
{$ELSE}
  {$DEFINE SKVT_FMX}
{$IFEND}

interface

uses
  System.SysUtils, System.Types, System.UITypes, System.Classes, System.Math,
  System.StrUtils, System.Diagnostics, System.Generics.Collections,
  System.Generics.Defaults, System.SyncObjs, System.Skia,
  {$IFDEF SKVT_VCL}
    Winapi.Windows, Winapi.Messages, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls,
    Vcl.Clipbrd, Vcl.Graphics,
  {$ELSE}
    FMX.Types, FMX.Controls, FMX.Forms, FMX.Graphics, FMX.Edit, FMX.Platform,
    FMX.Skia,
  {$ENDIF}
  uSkiaCustomThreadedBase;

const
  { Default metrics used by the tree. All of them can be overridden at }
  { runtime through the corresponding published properties.             }
  SKTREE_DEFAULT_NODE_HEIGHT = 26;   // default row height in px
  SKTREE_HEADER_HEIGHT = 30;   // default header height in px
  SKTREE_INDENT = 18;   // indent per hierarchy level in px
  SKTREE_TOGGLE_AREA = 18;   // width of the expander hit area
  SKTREE_TOGGLE_SIZE = 10;   // visual size of the expander chevron
  SKTREE_CHECK_AREA = 22;   // width of the checkbox hit area
  SKTREE_CHECK_SIZE = 15;   // visual size of the checkbox
  SKTREE_CELL_HPADDING = 8;    // horizontal text padding inside cells
  SKTREE_ROW_RADIUS = 5;    // corner radius of row backgrounds
  SKTREE_ROW_VGAP = 2;    // vertical gap between rows
  SKTREE_SCROLLBAR_WIDTH = 12;   // overlay scrollbar width (hot)
  SKTREE_SCROLLBAR_MIN_THUMB = 28;   // minimal thumb length in px
  SKTREE_WHEEL_STEP = 72;   // pixels per mouse wheel notch
  SKTREE_DRAG_THRESHOLD = 5;    // mouse movement until a drag starts
  SKTREE_SEARCH_TIMEOUT = 0.7;  // seconds until type-ahead resets and the badge fades
  { Scrollbar track markers: bookmarks and active FilterText matches are drawn  }
  { as proportional ticks inside the vertical scrollbar track. Hovering fans    }
  { the cluster of closely spaced ticks apart around its fixed midpoint so    }
  { every one of them can be hit individually without the positions wobbling  }
  { with the exact cursor position.                                           }
  SKTREE_TICK_FAN_RANGE = 36.0; // cursor capture radius around a hovered tick
  SKTREE_TICK_FAN_PITCH = 7.5;  // minimum pitch between fanned ticks
  { Two ticks belong to the same cluster while their true track positions }
  { are no further apart than this; the cluster then fans around its own  }
  { fixed midpoint instead of the cursor.                                 }
  SKTREE_TICK_CLUSTER_GAP = 20.0; // max true-distance of cluster neighbours
  { High-resolution sand: one 2x2 grain per text/icon pixel. Background-    }
  { matched pixels are skipped so the whole budget is spent on real ink.     }
  SKTREE_MAX_PARTICLES = 10000; // hard safety cap for particle effects
  SKTREE_PARTICLE_STEP = 2;    // sampling grid in px (2x2 grains)
  SKTREE_BG_MATCH_TOLERANCE = 18;   // RGB distance treated as "background"
  { Per-row floor for the particle budget when a batch deletes/clears many }
  { visible rows: keeps multi-row deletes sharp even with dozens of rows.  }
  SKTREE_MIN_PARTICLES_ROW = 120;  // grains guaranteed per visible row
  { Dust disintegration tuning: moderate launch speeds, strong air drag,  }
  { subtle cross-drift and a thermal float so grains vanish near origin. }
  { Brightened by SKTREE_DUST_BRIGHTEN right at spawn so dust reads as    }
  { glowing ash drifting off the row instead of dim letter pixels.       }
  SKTREE_DUST_DRAG = 1.5;  // exponential velocity damping /s
  SKTREE_DUST_DRIFT_FREQ = 3.0;  // Hz of the sinusoidal cross-drift
  SKTREE_DUST_DRIFT_AMP = 14.0; // px/s cross-drift amplitude
  { How much dust grains are lightened toward white at spawn time.       }
  SKTREE_DUST_BRIGHTEN = 0.22; // 0..1 lerp of the sampled ink color
  SKTREE_ICON_SIZE = 16;   // visual size of the node icons in px
  SKTREE_ICON_AREA = 20;   // width of the icon hit/paint area in px
  SKTREE_DOUBLECLICK_MS = 450;  // double click detection window in ms
  SKTREE_TARGET_FPS = 120;  // worker thread frame rate while awake
  { Custom Skia hints: the tooltip panel geometry and animation tuning. The }
  { reveal reuses the add-node effect enum, so only the metrics live here.  }
  SKTREE_HINT_RADIUS = 6;   // corner radius of the hint panel in px
  SKTREE_HINT_PAD_X = 8;    // horizontal text padding inside the panel
  SKTREE_HINT_PAD_Y = 5;    // vertical text padding inside the panel
  SKTREE_HINT_LINE_GAP = 2; // extra gap between wrapped text lines
  SKTREE_HINT_OFFSET = 14;  // distance of the panel from the hover target
  { Framework-neutral virtual key codes. The values are identical to the }
  { FMX vk* constants and the Windows VK_* codes, so the shared keyboard  }
  { pipeline (navigation, editing, delete, copy, search) compiles and    }
  { behaves the same under both frameworks.                              }
  SKVT_VK_UP = 38;
  SKVT_VK_DOWN = 40;
  SKVT_VK_LEFT = 37;
  SKVT_VK_RIGHT = 39;
  SKVT_VK_HOME = 36;
  SKVT_VK_END = 35;
  SKVT_VK_PRIOR = 33;
  SKVT_VK_NEXT = 34;
  SKVT_VK_SPACE = 32;
  SKVT_VK_RETURN = 13;
  SKVT_VK_ESCAPE = 27;
  SKVT_VK_F2 = 113;
  SKVT_VK_F3 = 114;
  SKVT_VK_DELETE = 46;
  SKVT_VK_A = 65;
  SKVT_VK_B = 66;
  SKVT_VK_C = 67;
  { Framework cursor mapping: FMX exposes the horizontal resize cursor as }
  { crHSplit, the VCL as crSizeWE; everything else is named identically.  }
  {$IFDEF SKVT_VCL}
  SKVT_CURSOR_DEFAULT = crDefault;
  SKVT_CURSOR_SIZEWE = crSizeWE;
  SKVT_CURSOR_HAND = crHandPoint;
  SKVT_CURSOR_IBEAM = crIBeam;
  {$ELSE}
  SKVT_CURSOR_DEFAULT = crDefault;
  SKVT_CURSOR_SIZEWE = crHSplit;
  SKVT_CURSOR_HAND = crHandPoint;
  SKVT_CURSOR_IBEAM = crIBeam;
  {$ENDIF}

type
  { ------------------------------------------------------------------------ }
  { Node, check and layout types                                             }
  { ------------------------------------------------------------------------ }

  TVirtualNodeState = (vsInitialized, vsChecking, vsExpanded, vsSelected, vsDisabled, vsVisible, vsHasChildren, vsMultiline, vsFiltered,
    { vsBookmarked marks rows pinned by the user (Ctrl+B / ToggleBookmark). }
    vsBookmarked,
    { Internal: vsMatched is set by ApplyFilterInternal on every node whose own }
    { text matches the active FilterText; it drives the match highlighting and  }
    { the marker ticks in the scrollbar track. It is not part of the public   }
    { node contract and must not be set from application code.                }
    vsMatched);

  TVirtualNodeStates = set of TVirtualNodeState;

  TCheckType = (ctNone, ctTriStateCheckBox, ctCheckBox, ctRadioButton);

  TCheckState = (csUnchecked, csChecked, csMixed);
  /// <summary>
  /// Slim node record. Instances are allocated as one memory block of
  /// SizeOf(TVirtualNode) + Tree.NodeDataSize bytes; the user data therefore
  /// sits directly behind the record and is returned by GetNodeData.
  /// All fields are public plain data - the control works with PVirtualNode
  /// exclusively, no object overhead per node.
  /// </summary>
  PVirtualNode = ^TVirtualNode;

  TVirtualNode = record
  public
    Index: Integer;            // 0-based position inside the parent's child chain
    ChildCount: Integer;      // number of direct children
    NodeHeight: Single;        // row height in px (variable per node)
    States: TVirtualNodeStates;
    CheckType: TCheckType;
    CheckState: TCheckState;
    Parent: PVirtualNode;      // nil only for the internal root node
    FirstChild: PVirtualNode;
    LastChild: PVirtualNode;
    PrevSibling: PVirtualNode;
    NextSibling: PVirtualNode;
    TotalCount: Integer;       // this node + all descendants (any depth)
    TotalHeight: Single;      // this node + all *visible* descendants
    // Built-in text storage: Caption is the text of the main column,
    // SubTexts holds the texts of the additional columns (Column - 1).
    // Both are only allocated on demand, so plain AddChild(nil) nodes keep
    // their zero-overhead behaviour.
    Caption: string;
    SubTexts: TArray<string>;
    // Internal animation values - do not modify from application code:
    AnimProgress: Single;      // 0..1 progress of add-in effects (1 = settled)
    ExpandProgress: Single;    // 0..1 progress of the expander rotation anim
    OffsetY: Single;           // transient slide-in offset (add effect)
    SlideOffsetY: Single;      // per-node glide-up offset after deletes
  end;
  { ------------------------------------------------------------------------ }
  { Effects / themes / interaction enums                                     }
  { ------------------------------------------------------------------------ }

  TSkiaTreeScrollMode = (smInstant, smSmooth, smElastic);

  { How an active FilterText treats non-matching nodes: fmHighlight keeps the }
  { whole tree visible and only decorates matches (substring highlights, cell }
  { borders, scrollbar ticks), while fmHideNonMatching additionally folds     }
  { non-matching branches away through the vsFiltered flag.                   }
  TSkFilterMode = (fmHighlight, fmHideNonMatching);

  TSkiaTreeClearEffect = (ceNone, ceFadeOut, ceSlideAway, cePixelSandFall, ceShatter, ceDustDisintegrate);

  TSkiaTreeDeleteEffect = (deNone, deDustDisintegrate, deFadeOut, deSlideAway, dePixelSandFall, deShatter);

  TSkiaTreeAddNodeEffect = (aeNone, aeFadeIn, aeSlideIn, aePopScale);

  TSkiaTreeExpandEffect = (eeNone, eeSmoothSlide, eeFadeSlide);

  TSkiaTreeTheme = (sttDark, sttLight, sttCustom);
  { Tree-line rendering style; TreeLineWidth controls the stroke weight. }

  TSkiaTreeLineStyle = (tlsNone, tlsSolid, tlsDotted);
  { Built-in cell renderers. A column with a CellType other than sctText no }
  { longer paints its text through DrawCellText but through the dedicated  }
  { painter below; the cell text still carries the underlying value       }
  { (combo caption, "45" for 45%, the rating as plain digits, the          }
  { sparkline samples separated by '|').                                  }
  TSkCellType = (sctText, sctDropDown, sctRating, sctProgress, sctSparkline, sctToolbar);
  { A single button of a coToolbar cell. Caption is drawn inside the       }
  { button (ellipsized); ID is reported back through OnCellButtonClick and }
  { must be unique within its column.                                     }
  TSkCellToolbarItem = record
    Caption: string;
    ID: string;
  end;

  TSortDirection = (sdNone, sdAscending, sdDescending);

  TSkNodeAttachMode = (amInsertBefore, amInsertAfter, amAddChildFirst, amAddChildLast);

  TSkDropMode = (dmNowhere, dmAbove, dmOnNode, dmBelow);

  TTextType = (ttNormal, ttStatic);

  TSkCellPaintMode = (cpmPaint, cpmEraseBackground);
  { The five trailing members select the built-in cell renderer; they were }
  { appended after coAllowSort so every previously persisted Options set     }
  { keeps streaming unchanged. At most one should be set per column; the   }
  { CellType property mirrors them and vice versa.                          }
  TSkColumnOption = (coVisible, coDraggable, coResizable, coShowDropMark, coAutoSpring, coAllowSort, coDropDown, coRating, coProgress, coSparkline, coToolbar);

  TSkColumnOptions = set of TSkColumnOption;
  { Granular hot tracking: every element can independently highlight its }
  { background, its 1 px border and/or its font while hovered, so a      }
  { preset can show a hot border + hot font without washing a            }
  { translucent fill over the row text.                                  }
  TSkHotTrackPart = (htpRowBackground, htpRowBorder, htpRowFont, htpCellBackground, htpCellBorder, htpCellFont, htpHeaderBackground, htpHeaderBorder, htpHeaderFont, htpFooterBackground, htpFooterBorder, htpFooterFont, htpExpander, htpCheck);
  TSkHotTrackParts = set of TSkHotTrackPart;
  { Custom Skia hints: what the tree shows tooltips for and how they behave. }
  { hoShowHints is the master switch; hoTruncatedOnly limits data cells to  }
  { text that does not fit; hoHeaderHints / hoFooterHints enable the header }
  { and footer bands; hoFollowCursor keeps the panel glued to the cursor;   }
  { hoTrackTicks reuses the hint renderer for the scrollbar tick captions.  }
  TSkHintOption = (hoShowHints, hoTruncatedOnly, hoHeaderHints, hoFooterHints, hoFollowCursor, hoTrackTicks);

  TSkHintOptions = set of TSkHintOption;
  { Internal state of the overlay scrollbars (which one, if any, is active). }
  TSkScrollbarDragKind = (bkNone, bkVertical, bkHorizontal);
  { ------------------------------------------------------------------------ }
  { Forward declarations                                                      }
  { ------------------------------------------------------------------------ }

  TSkiaVirtualTree = class;

  TSkiaTreeColumn = class;

  TSkiaTreeColumns = class;
  { ------------------------------------------------------------------------ }
  { Event types                                                               }
  { ------------------------------------------------------------------------ }

  TSkiaTreeInitNodeEvent = procedure(Sender: TObject; AParent, ANode: PVirtualNode; var AUserData: Pointer) of object;

  TSkiaTreeFreeNodeEvent = procedure(Sender: TObject; ANode: PVirtualNode) of object;

  TSkiaTreeGetTextEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; ATextType: TTextType; var ACellText: string) of object;

  TSkiaTreeMeasureItemEvent = procedure(Sender: TObject; ANode: PVirtualNode; var ANodeHeight: Single) of object;

  TSkiaTreeCellPaintEvent = procedure(Sender: TObject; const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; ACellPaintMode: TSkCellPaintMode; const ACellRect: TRectF; var AContentRect: TRectF) of object;

  TSkiaTreePaintTextEvent = procedure(Sender: TObject; const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellText: string; var ATextRect: TRectF; var ACustomDraw: Boolean) of object;

  TSkiaTreeNodeEvent = procedure(Sender: TObject; ANode: PVirtualNode) of object;

  TSkiaTreeChangeEvent = procedure(Sender: TObject; ANode: PVirtualNode) of object;

  TSkiaTreeHotChangeEvent = procedure(Sender: TObject; AOldNode, ANewNode: PVirtualNode) of object;

  TSkiaTreeCheckChangeEvent = procedure(Sender: TObject; ANode: PVirtualNode; ANewState: TCheckState) of object;

  TSkiaTreeNodeActionEvent = procedure(Sender: TObject; ANode: PVirtualNode; var AAllowed: Boolean) of object;

  TSkiaTreeCompareEvent = procedure(Sender: TObject; ANode1, ANode2: PVirtualNode; AColumn: Integer; var AResult: Integer) of object;

  TSkiaTreeHeaderClickEvent = procedure(Sender: TObject; AColumn: Integer; AButton: TMouseButton; AShift: TShiftState; const APoint: TPointF) of object;

  TSkiaTreeColumnEvent = procedure(Sender: TObject; AColumn: Integer) of object;

  TSkiaTreeColumnMovedEvent = procedure(Sender: TObject; AOldIndex, ANewIndex: Integer) of object;

  TSkiaTreeEditingEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; var AAllowed: Boolean) of object;

  TSkiaTreeCreateEditorEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; var AEditor: TEdit) of object;

  TSkiaTreeNewTextEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; const ANewText: string; var AAccept: Boolean) of object;

  TSkiaTreeEditedEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer) of object;

  TSkiaTreeDragAllowedEvent = procedure(Sender: TObject; ANode: PVirtualNode; var AAllowed: Boolean) of object;

  TSkiaTreeDragOverEvent = procedure(Sender: TObject; ANode, ATargetNode: PVirtualNode; const APoint: TPointF; var AAccept: Boolean) of object;

  TSkiaTreeDragDropEvent = procedure(Sender: TObject; ANode, ATargetNode: PVirtualNode; const APoint: TPointF; ADropMode: TSkDropMode) of object;

  TSkiaTreeNodeMovedEvent = procedure(Sender: TObject; ANode, ATargetNode: PVirtualNode; ADropMode: TSkDropMode) of object;

  TSkiaTreeSearchEvent = procedure(Sender: TObject; const ASearchText: string; var ANode: PVirtualNode; var AHandled: Boolean) of object;

  TSkiaTreeScrollEvent = procedure(Sender: TObject; const AOffsetX, AOffsetY: Single) of object;

  TSkiaTreePaintEvent = procedure(Sender: TObject; const ACanvas: ISkCanvas; const ADest: TRectF) of object;
  { Lazy loading: fired the first time a node marked with vsHasChildren but }
  { without children is expanded, so the app can add its children then.     }
  TSkiaTreeInitChildrenEvent = procedure(Sender: TObject; ANode: PVirtualNode; var AChildCount: Integer) of object;
  { ---- cell-type events -------------------------------------------------- }

  { Fill the item list of a coDropDown cell. Populate AItems with the       }
  { choices; AItems[0] is highlighted as the currently selected entry when }
  { it equals the cell text.                                                }
  TSkiaTreeGetCellItemsEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; var AItems: TStringList) of object;
  { A combo item was picked (mouse or keyboard). Set AAccept to False to   }
  { veto; when left True the tree stores AItems[AIndex] as the new cell    }
  { text (OnNewText / OnEdited fire afterwards as usual).                   }
  TSkiaTreeCellPickEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; const AItems: TStringList; AIndex: Integer; var AAccept: Boolean) of object;
  { Fired before the dropdown popup opens so the app can cancel it.        }
  TSkiaTreeCellDropDownEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; var AAllowed: Boolean) of object;
  { Rating changed through a click or the 0..MaxRating keys. The new       }
  { value is already stored in the cell text when this fires.              }
  TSkiaTreeCellRatingEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; ARating: Integer) of object;
  { Progress bar / percentage clicked. APercentage is the position the    }
  { user clicked (0..100). Set AAccept to False to ignore the click.        }
  TSkiaTreeCellProgressEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; APercentage: Integer; var AAccept: Boolean) of object;
  { Fill the samples of a sparkline cell. Values are used verbatim; the    }
  { painter normalizes min..max to the cell height.                         }
  TSkiaTreeGetSparklineEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; var AValues: TArray<Single>) of object;
  { A toolbar cell button was clicked. AButton carries the item ID.        }
  TSkiaTreeCellButtonClickEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; const AButton: string) of object;
  { Hover state of a toolbar button changed (for status-bar hints etc.).   }
  TSkiaTreeCellButtonHotEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; const AButton: string) of object;
  { Custom hints: supply or veto the tooltip text of a hover target.        }
  { AColumn >= 0 marks a data cell (or the tick of that node's row);        }
  { ANode = nil marks the header / footer cell of AColumn. Leave AHintText  }
  { empty and AAllow True to keep the built-in text.                        }
  TSkGetHintEvent = procedure(Sender: TObject; ANode: PVirtualNode; AColumn: Integer; var AHintText: string; var AAllow: Boolean) of object;
  { Filtering: return True to keep the node. When AChildrenMatched is True  }
  { the node is kept anyway so matches deeper in the subtree stay visible.  }
  TSkiaTreeFilterEvent = procedure(Sender: TObject; ANode: PVirtualNode; const AText: string; var AInclude: Boolean) of object;
  { Context popup hook: fired on a right click before any built-in reaction.
    ANode / AColumn name the hit row and column (ANode = nil and AColumn = -1
    on the free area, ANode = nil with AColumn >= 0 on a column header).
    ALocalPos is the press position in control coordinates, AScreenPos the
    same point on screen for Popup(X, Y). Set AHandled to True to consume the
    click; on headers the built-in column-visibility menu only opens when the
    handler leaves AHandled False, so the caller decides per click which }
  { menu appears. }
  TSkNodeContextPopupEvent = procedure(Sender: TObject; ANode: PVirtualNode;
    AColumn: Integer; const ALocalPos, AScreenPos: TPointF;
    var AHandled: Boolean) of object;
  { Per-column footer text, queried for every visible column's footer cell. }
  TSkiaTreeFooterTextEvent = procedure(Sender: TObject; AColumn: Integer; var AText: string) of object;
  { Icon kind resolved per node before the built-in vector icons are drawn. }
  TSkNodeIconKind = (nikNone, nikFolder, nikFolderOpen, nikDocument, nikCustom);
  { Allows overriding / replacing the built-in node icon. If ADrawDefault is
    kept True the tree draws its own vector icon afterwards; set it to False
    when the handler painted a fully custom icon. }
  TSkiaTreeGetNodeIconEvent = procedure(Sender: TObject; ANode: PVirtualNode; var AIconKind: TSkNodeIconKind) of object;
  { Low-level icon painting hook: draw the icon for ANode into ARect. }
  TSkiaTreeDrawNodeIconEvent = procedure(Sender: TObject; const ACanvas: ISkCanvas; ANode: PVirtualNode; const ARect: TRectF; var ADefaultDraw: Boolean) of object;
  { Per-cell custom draw pipeline. ADrawing provides the cell rectangle; set }
  { ADefaultDraw to False to take over the whole cell rendering.            }
  TSkiaTreeDrawNodeEvent = procedure(Sender: TObject; const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellRect: TRectF; var ADefaultDraw: Boolean) of object;
  { ------------------------------------------------------------------------ }
  { TSkiaTreeColors - theme colors (published as Colors sub-object)            }
  { ------------------------------------------------------------------------ }

  /// <summary>
  /// All colors used when painting the tree. Modify individual properties to
  /// build a custom theme; Theme switches to sttCustom automatically then.
  /// </summary>
  TSkiaTreeColors = class(TPersistent)
  private
    FOwner: TSkiaVirtualTree;
    FUpdating: Integer;
    FPresetting: Boolean;
    FBackground: TAlphaColor;
    FRow: TAlphaColor;
    FRowAlternate: TAlphaColor;
    FRowHot: TAlphaColor;
    FRowSelected: TAlphaColor;
    FText: TAlphaColor;
    FTextDisabled: TAlphaColor;
    FHeaderBackground: TAlphaColor;
    FHeaderBorder: TAlphaColor;
    FHeaderText: TAlphaColor;
    FHeaderHot: TAlphaColor;
    FGridLine: TAlphaColor;
    FTreeLine: TAlphaColor;
    FAccent: TAlphaColor;
    FCheckMark: TAlphaColor;
    FScrollBar: TAlphaColor;
    FScrollBarHot: TAlphaColor;
    FArrowColor: TAlphaColor;
    FArrowExpandedColor: TAlphaColor;
    FArrowHotColor: TAlphaColor;
    FFocusBorderColor: TAlphaColor;
    FHotTrackColor: TAlphaColor;
    { Separate hot colors per element. HotTrackColor stays as the shared }
    { preset/fallback these were derived from.                           }
    FRowHotBackground: TAlphaColor;
    FRowHotBorder: TAlphaColor;
    FRowHotText: TAlphaColor;
    FCellHotBackground: TAlphaColor;
    FCellHotBorder: TAlphaColor;
    FCellHotText: TAlphaColor;
    FHeaderHotBackground: TAlphaColor;
    FHeaderHotBorder: TAlphaColor;
    FHeaderHotText: TAlphaColor;
    FFooterHotBackground: TAlphaColor;
    FFooterHotBorder: TAlphaColor;
    FFooterHotText: TAlphaColor;
    { Hint panel colors. HintBorder = 0 is the sentinel for "use the active }
    { hot border color of the hovered area" (CellHotBorder etc.).           }
    FHintBackground: TAlphaColor;
    FHintBorder: TAlphaColor;
    FHintText: TAlphaColor;
    procedure SetColor(var AField: TAlphaColor; const AValue: TAlphaColor);
    procedure SetAccent(const AValue: TAlphaColor);
    procedure SetArrowColor(const AValue: TAlphaColor);
    procedure SetArrowExpandedColor(const AValue: TAlphaColor);
    procedure SetArrowHotColor(const AValue: TAlphaColor);
    procedure SetBackground(const AValue: TAlphaColor);
    procedure SetCellHotBackground(const AValue: TAlphaColor);
    procedure SetCellHotBorder(const AValue: TAlphaColor);
    procedure SetCellHotText(const AValue: TAlphaColor);
    procedure SetCheckMark(const AValue: TAlphaColor);
    procedure SetFocusBorderColor(const AValue: TAlphaColor);
    procedure SetFooterHotBackground(const AValue: TAlphaColor);
    procedure SetFooterHotBorder(const AValue: TAlphaColor);
    procedure SetFooterHotText(const AValue: TAlphaColor);
    procedure SetGridLine(const AValue: TAlphaColor);
    procedure SetHeaderBackground(const AValue: TAlphaColor);
    procedure SetHeaderBorder(const AValue: TAlphaColor);
    procedure SetHeaderHot(const AValue: TAlphaColor);
    procedure SetHeaderHotBackground(const AValue: TAlphaColor);
    procedure SetHeaderHotBorder(const AValue: TAlphaColor);
    procedure SetHeaderHotText(const AValue: TAlphaColor);
    procedure SetHeaderText(const AValue: TAlphaColor);
    procedure SetHintBackground(const AValue: TAlphaColor);
    procedure SetHintBorder(const AValue: TAlphaColor);
    procedure SetHintText(const AValue: TAlphaColor);
    procedure SetHotTrackColor(const AValue: TAlphaColor);
    procedure SetRow(const AValue: TAlphaColor);
    procedure SetRowAlternate(const AValue: TAlphaColor);
    procedure SetRowHot(const AValue: TAlphaColor);
    procedure SetRowHotBackground(const AValue: TAlphaColor);
    procedure SetRowHotBorder(const AValue: TAlphaColor);
    procedure SetRowHotText(const AValue: TAlphaColor);
    procedure SetRowSelected(const AValue: TAlphaColor);
    procedure SetScrollBar(const AValue: TAlphaColor);
    procedure SetScrollBarHot(const AValue: TAlphaColor);
    procedure SetText(const AValue: TAlphaColor);
    procedure SetTextDisabled(const AValue: TAlphaColor);
    procedure SetTreeLine(const AValue: TAlphaColor);
  protected
    procedure Changed;
  public
    constructor Create(AOwner: TSkiaVirtualTree);
    procedure BeginUpdateColors;
    procedure EndUpdateColors;
    procedure Assign(ASource: TPersistent); override;
    property OwnerTree: TSkiaVirtualTree read FOwner;
  published
    property Accent: TAlphaColor read FAccent write SetAccent default $FF5B8CFF;
    property ArrowColor: TAlphaColor read FArrowColor write SetArrowColor default $FF9CA3B4;
    property ArrowExpandedColor: TAlphaColor read FArrowExpandedColor write SetArrowExpandedColor default $FFD8DAE3;
    property ArrowHotColor: TAlphaColor read FArrowHotColor write SetArrowHotColor default $FF5B8CFF;
    property Background: TAlphaColor read FBackground write SetBackground default $FF17171F;
    property CheckMark: TAlphaColor read FCheckMark write SetCheckMark default $FF5B8CFF;
    property FocusBorderColor: TAlphaColor read FFocusBorderColor write SetFocusBorderColor default $FF5B8CFF;
    property GridLine: TAlphaColor read FGridLine write SetGridLine default $FF38384A;
    property HeaderBackground: TAlphaColor read FHeaderBackground write SetHeaderBackground default $FF121218;
    property HeaderBorder: TAlphaColor read FHeaderBorder write SetHeaderBorder default $FF33333F;
    property HeaderHot: TAlphaColor read FHeaderHot write SetHeaderHot default $FF262631;
    property HeaderText: TAlphaColor read FHeaderText write SetHeaderText default $FFB9BCC9;
    { Hint panel colors. HintBorder defaults to 0, the sentinel that makes  }
    { the hint frame follow the active hot border color of the hovered area }
    { (CellHotBorder for cells / ticks, HeaderHotBorder / FooterHotBorder   }
    { for the bands, RowHotBorder / HotTrackColor as fallback).             }
    property HintBackground: TAlphaColor read FHintBackground write SetHintBackground default $FF20202A;
    property HintBorder: TAlphaColor read FHintBorder write SetHintBorder default 0;
    property HintText: TAlphaColor read FHintText write SetHintText default $FFF2F4FF;
    { Translucent highlight of hot-tracked elements: hovered cells, the row
      accent bar, header/footer hover, the visibility menu selection and the
      scrollbar thumb. Alpha carries the translucency, so keep it < $FF. }
    property HotTrackColor: TAlphaColor read FHotTrackColor write SetHotTrackColor default $6600FFFF;
    { Per-element hot colors used by the HotTrackParts rendering. Backgrounds
      stay translucent, borders and fonts are opaque tints of the accent. }
    property RowHotBackground: TAlphaColor read FRowHotBackground write SetRowHotBackground default $3300FFFF;
    property RowHotBorder: TAlphaColor read FRowHotBorder write SetRowHotBorder default $8C00FFFF;
    property RowHotText: TAlphaColor read FRowHotText write SetRowHotText default $FF9FF7FF;
    property CellHotBackground: TAlphaColor read FCellHotBackground write SetCellHotBackground default $2600FFFF;
    property CellHotBorder: TAlphaColor read FCellHotBorder write SetCellHotBorder default $B300FFFF;
    property CellHotText: TAlphaColor read FCellHotText write SetCellHotText default $FF9FF7FF;
    property HeaderHotBackground: TAlphaColor read FHeaderHotBackground write SetHeaderHotBackground default $2600FFFF;
    property HeaderHotBorder: TAlphaColor read FHeaderHotBorder write SetHeaderHotBorder default $8C00FFFF;
    property HeaderHotText: TAlphaColor read FHeaderHotText write SetHeaderHotText default $FF9FF7FF;
    property FooterHotBackground: TAlphaColor read FFooterHotBackground write SetFooterHotBackground default $2600FFFF;
    property FooterHotBorder: TAlphaColor read FFooterHotBorder write SetFooterHotBorder default $8C00FFFF;
    property FooterHotText: TAlphaColor read FFooterHotText write SetFooterHotText default $FF9FF7FF;
    property Row: TAlphaColor read FRow write SetRow default $FF1D1D27;
    property RowAlternate: TAlphaColor read FRowAlternate write SetRowAlternate default $FF21212C;
    property RowHot: TAlphaColor read FRowHot write SetRowHot default $FF292936;
    property RowSelected: TAlphaColor read FRowSelected write SetRowSelected default $FF2E3A55;
    property ScrollBar: TAlphaColor read FScrollBar write SetScrollBar default $FF8A8A99;
    property ScrollBarHot: TAlphaColor read FScrollBarHot write SetScrollBarHot default $FFB0B0BC;
    property Text: TAlphaColor read FText write SetText default $FFD8DAE3;
    property TextDisabled: TAlphaColor read FTextDisabled write SetTextDisabled default $FF6B6E7B;
    property TreeLine: TAlphaColor read FTreeLine write SetTreeLine default $FF3A3A49;
  end;
  { ------------------------------------------------------------------------ }
  { TSkiaTreeEffectsOptions - animation configuration                           }
  { ------------------------------------------------------------------------ }

  /// <summary>
  /// Configures every visual effect of the tree: scroll physics, clear/delete
  /// particle effects, add-in animation and expand/collapse animation.
  /// </summary>
  TSkiaTreeEffectsOptions = class(TPersistent)
  private
    FOwner: TSkiaVirtualTree;
    FScrollMode: TSkiaTreeScrollMode;
    FClearEffect: TSkiaTreeClearEffect;
    FDeleteEffect: TSkiaTreeDeleteEffect;
    FAddNodeEffect: TSkiaTreeAddNodeEffect;
    FExpandEffect: TSkiaTreeExpandEffect;
    FAnimDuration: Single;
    FParticleSize: Integer;
    FParticleGravity: Single;
    FParticleMaxCount: Integer;
    FParticleRotation: Boolean;
    procedure SetAddNodeEffect(const AValue: TSkiaTreeAddNodeEffect);
    procedure SetAnimDuration(const AValue: Single);
    procedure SetClearEffect(const AValue: TSkiaTreeClearEffect);
    procedure SetDeleteEffect(const AValue: TSkiaTreeDeleteEffect);
    procedure SetExpandEffect(const AValue: TSkiaTreeExpandEffect);
    procedure SetParticleGravity(const AValue: Single);
    procedure SetParticleMaxCount(const AValue: Integer);
    procedure SetParticleRotation(const AValue: Boolean);
    procedure SetParticleSize(const AValue: Integer);
    procedure SetScrollMode(const AValue: TSkiaTreeScrollMode);
  protected
    procedure Changed;
  public
    constructor Create(AOwner: TSkiaVirtualTree);
    procedure Assign(ASource: TPersistent); override;
    property OwnerTree: TSkiaVirtualTree read FOwner;
  published
    property AddNodeEffect: TSkiaTreeAddNodeEffect read FAddNodeEffect write SetAddNodeEffect default aePopScale;
    property AnimDuration: Single read FAnimDuration write SetAnimDuration;
    property ClearEffect: TSkiaTreeClearEffect read FClearEffect write SetClearEffect default cePixelSandFall;
    property DeleteEffect: TSkiaTreeDeleteEffect read FDeleteEffect write SetDeleteEffect default deDustDisintegrate;
    property ExpandEffect: TSkiaTreeExpandEffect read FExpandEffect write SetExpandEffect default eeSmoothSlide;
    property ParticleGravity: Single read FParticleGravity write SetParticleGravity;
    property ParticleMaxCount: Integer read FParticleMaxCount write SetParticleMaxCount default 10000;
    property ParticleRotation: Boolean read FParticleRotation write SetParticleRotation default True;
    property ParticleSize: Integer read FParticleSize write SetParticleSize default 3;
    property ScrollMode: TSkiaTreeScrollMode read FScrollMode write SetScrollMode default smSmooth;
  end;
  { ------------------------------------------------------------------------ }
  { TSkiaTreeColumn / TSkiaTreeColumns                                           }
  { ------------------------------------------------------------------------ }

  /// <summary>
  /// A single column of the tree. Column 0 (MainColumn by default) shows the
  /// hierarchy: expander, checkbox and the indented node text.
  /// </summary>
  TSkiaTreeColumn = class(TCollectionItem)
  private
    FText: string;
    FWidth: Single;
    FMinWidth: Single;
    FMaxWidth: Single;
    FAlignment: TAlignment;
    FOptions: TSkColumnOptions;
    FImageIndex: Integer;
    FSortDirection: TSortDirection;
    FCellType: TSkCellType;
    FMaxRating: Integer;
    FShowProgressText: Boolean;
    FToolbarItems: TArray<TSkCellToolbarItem>;
    procedure SetAlignment(const AValue: TAlignment);
    procedure SetCellType(const AValue: TSkCellType);
    procedure SetImageIndex(const AValue: Integer);
    procedure SetMaxRating(const AValue: Integer);
    procedure SetMaxWidth(const AValue: Single);
    procedure SetMinWidth(const AValue: Single);
    procedure SetOptions(const AValue: TSkColumnOptions);
    procedure SetShowProgressText(const AValue: Boolean);
    procedure SetSortDirection(const AValue: TSortDirection);
    procedure SetText(const AValue: string);
    procedure SetToolbarItems(const AValue: TArray<TSkCellToolbarItem>);
    procedure SetWidth(const AValue: Single);
    function GetTree: TSkiaVirtualTree;
  protected
    function GetDisplayName: string; override;
    procedure Changed(AllItems: Boolean);
  public
    constructor Create(ACollection: TCollection); override;
    procedure Assign(ASource: TPersistent); override;
    { Effective cell type honouring the mirror flags in Options: a column }
    { whose Options contain exactly one coCellXXX flag renders as that   }
    { cell type without touching CellType itself.                        }
    function EffectiveCellType: TSkCellType;
    { Copies the toolbar buttons for this column.                         }
    procedure SetToolbar(const ACaptionsAndIDs: array of string);
    property Tree: TSkiaVirtualTree read GetTree;
    property ToolbarItems: TArray<TSkCellToolbarItem> read FToolbarItems;
  published
    property Alignment: TAlignment read FAlignment write SetAlignment default taLeftJustify;
    { Built-in cell renderer; sctText (default) keeps the classic text cell. }
    property CellType: TSkCellType read FCellType write SetCellType default sctText;
    property ImageIndex: Integer read FImageIndex write SetImageIndex default -1;
    { Highest star index for sctRating cells (1..10). Keys 0..MaxRating set }
    { the rating, 0 clears it.                                              }
    property MaxRating: Integer read FMaxRating write SetMaxRating default 5;
    property MaxWidth: Single read FMaxWidth write SetMaxWidth;
    property MinWidth: Single read FMinWidth write SetMinWidth;
    property Options: TSkColumnOptions read FOptions write SetOptions default[coVisible, coDraggable, coResizable, coShowDropMark, coAllowSort];
    property SortDirection: TSortDirection read FSortDirection write SetSortDirection default sdNone;
    { sctProgress cells additionally draw the numeric value. }
    property ShowProgressText: Boolean read FShowProgressText write SetShowProgressText default True;
    property Text: string read FText write SetText;
    property Width: Single read FWidth write SetWidth;
  end;

  TSkiaTreeColumns = class(TCollection)
  private
    FOwner: TSkiaVirtualTree;
    function GetColumn(AIndex: Integer): TSkiaTreeColumn;
    procedure SetColumn(AIndex: Integer; const AValue: TSkiaTreeColumn);
  protected
    function GetOwner: TPersistent; override;
    procedure Update(AItem: TCollectionItem); override;
  public
    constructor Create(AOwner: TSkiaVirtualTree);
    function Add: TSkiaTreeColumn;
    function Insert(AIndex: Integer): TSkiaTreeColumn;
    function ColumnAtX(const AX: Single; out AColumnLeft: Single): Integer;
    function LeftOfColumn(const AIndex: Integer): Single;
    function TotalWidth: Single;
    function VisibleCount: Integer;
    property Items[AIndex: Integer]: TSkiaTreeColumn read GetColumn write SetColumn; default;
    property OwnerTree: TSkiaVirtualTree read FOwner;
  end;
  { ------------------------------------------------------------------------ }
  { TSkiaVirtualTree                                                            }
  { ------------------------------------------------------------------------ }

  /// <summary>
  /// Virtual tree/grid control rendered entirely with Skia on a background
  /// thread (TSkiaCustomThreadedBase). Content is fully virtual: the control
  /// only ever materializes the rows currently visible and asks the
  /// application for data through the OnGetText callback.
  /// </summary>
  TSkiaVirtualTree = class(TSkiaCustomThreadedBase)
  private
    type
    { Animation state of an expand/collapse operation. Both directions share }
    { the record: AnchorY is the content-space Y where the animated subtree }
    { begins; rows at/below the anchor are shifted while the anim runs.      }
      TSkiaTreeExpandAnim = record
        Active, Expanding: Boolean;
        Node: PVirtualNode;
        AnchorY: Single;
        Height: Single;
        Progress, Duration: Single;
        Image: ISkImage; // collapse: snapshot of the vanishing subtree
      end;
    { Full-image overlay used by the fade / slide-away delete & clear effects. }
      TSkiaTreeOverlayAnim = record
        Active: Boolean;
        Slide: Boolean;         // True = slide out horizontally, False = fade
        Image: ISkImage;
        Rect: TRectF;
        RemovedHeight: Single;  // rows below glide up by this amount
        Progress, Duration: Single;
      end;
    { A single falling pixel-grain of the sand/shatter effects. The Dust   }
    { fields only carry meaning for the deDustDisintegrate mode, where the }
    { grain flies outward with air drag instead of falling down.            }
      TSkiaTreeParticle = record
        X, Y: Single;         // current position (control coords)
        VX, VY: Single;        // velocity in px/s
        SrcX, SrcY: Single;    // origin in the snapshot atlas
        Size: Single;          // grain size in px
        Rotation: Single;     // current rotation in degrees
        RotSpeed: Single;     // degrees per second
        Color: TAlphaColor;   // color sampled via PeekPixels
        Life, MaxLife: Single; // remaining / total life in seconds
        Delay: Single;        // seconds until the grain starts moving
        Settled: Boolean;      // True once it piled up at the bottom edge
        Dust: Boolean;         // True = omnidirectional dust disintegration
        BaseSize: Single;      // un-shrunk size (dust shrinks as it ages)
        CrossPhase: Single;   // phase offset of the sinusoidal cross-drift
        FloatAccel: Single;    // per-grain thermal float (-15..+15 px/s^2)
      end;
    { One proportional marker inside the vertical scrollbar track: a bookmark }
    { tick, a FilterText match tick, or both at once. TrueY is the proportional }
    { track position of the row; DrawY is the position after the fisheye        }
    { fan-out (identical to TrueY while the cursor is not near the track).      }
      TSkTrackTick = record
        Node: PVirtualNode;
        TrueY: Single;
        DrawY: Single;
        IsBookmark: Boolean;
        IsMatch: Boolean;
      end;

      TSkEditorState = (tesNone, tesEditing, tesCommitting, tesCancelling);
    { One hover target of the custom hint system. htNone means "no hint". }
      TSkHintTarget = (htNone, htCell, htHeader, htFooter, htTrackTick);
    { Live state of the custom hint: target identity, anchored panel text, }
    { reveal progress and the stamps driving delay + fade.                 }
      TSkHintState = record
        Target: TSkHintTarget;
        Node: PVirtualNode;        // htCell / htTrackTick row (nil otherwise)
        Column: Integer;           // htCell / htHeader / htFooter column
        Anchor: TPointF;           // panel anchor in control coordinates
        Text: string;              // word-wrapped caption lines (#10 separated)
        BorderColor: TAlphaColor;  // resolved frame color of the hovered area
        StartStamp: Double;        // FAnimClock when the hover started
        RevealStamp: Double;       // FAnimClock when the delay expired (-1 = pending)
        Shown: Boolean;            // panel is currently visible
      end;
  private
    // --- structure ---------------------------------------------------------
    FRoot: PVirtualNode;
    FNodeDataSize: Integer;
    FDefaultNodeHeight: Single;
    FUpdateCount: Integer;
    FStructureDirty: Boolean;
    FDeleteAnimPending: Boolean;  // next StructureChanged applies slide offsets
    FVisibleNodes: TList<PVirtualNode>;
    FVisibleY: TList<Single>;    // top Y of each visible row + total sentinel
    FVisibleLevels: TList<Integer>;
    // --- columns & header --------------------------------------------------
    FColumns: TSkiaTreeColumns;
    FMainColumn: Integer;
    FHeaderHeight: Single;
    FHeaderVisible: Boolean;
    FAutoSort: Boolean;
    FHeaderHotIndex: Integer;
    FHeaderPressedIndex: Integer;
    FHeaderResizeIndex: Integer;
    FHeaderResizeStartX: Single;
    FHeaderResizeStartWidth: Single;
    FHeaderDragIndex: Integer;
    FHeaderDragStart: TPointF;
    FHeaderInsertIndex: Integer;
    // --- custom hints ---------------------------------------------------------
    FHintOptions: TSkHintOptions;
    FHintEffect: TSkiaTreeAddNodeEffect;
    FHintDelay: Single;
    FHintAnimDuration: Single;
    FHintMaxWidth: Single;
    FHint: TSkHintState;
    // --- footer --------------------------------------------------------------
    FShowFooter: Boolean;
    FFooterHeight: Single;
    FFixedColumns: Integer;
    // --- filtering -----------------------------------------------------------
    FFilterText: string;
    FFilterMode: TSkFilterMode;
    // --- hot tracking ---------------------------------------------------------
    FHotTrack: Boolean;
    FHotTrackParts: TSkHotTrackParts; // which visual parts respond to hover
    FHotColumnIndex: Integer;      // column whose cell is hot (-1 = none)
    FHotInToggle: Boolean;         // cursor over an expander
    FHotInCheck: Boolean;          // cursor over a check glyph
    FHotHeaderIndex: Integer;      // header column under the cursor
    FHotFooter: Boolean;           // cursor inside the footer band
    FHotFooterColumn: Integer;     // footer column under the cursor
    FHotResizeIndex: Integer;      // column whose resize divider is hot
    FHotScrollbar: TSkScrollbarDragKind; // scrollbar segment under the cursor
    // --- header visibility popup (pure Skia, no FMX menu) ----------------------
    FMenuVisible: Boolean;
    FMenuAnchor: TPointF;
    FMenuHotIndex: Integer;        // menu entry under the cursor (-1 = none)
    // --- cell-type state ------------------------------------------------------
    // Dropdown combo popup (pure Skia like the header menu; drawn last).
    FComboVisible: Boolean;
    FComboNode: PVirtualNode;      // cell that opened the popup
    FComboColumn: Integer;
    FComboItems: TStringList;      // choices supplied by OnGetCellItems
    FComboHotIndex: Integer;       // entry under the cursor / keyboard cursor
    FComboWasCaptured: Boolean;    // the opening click must not pick at once
    // Interactive sub-cell hot state (rating star, toolbar button).
    FHotCellPartIndex: Integer;    // star / button index under the cursor (-1 = none)
    // --- context popup ---------------------------------------------------------
    // Row / column of the last right click handed to OnNodeContextPopup; menu
    // click handlers read them back through ContextNode / ContextColumn.
    FContextNode: PVirtualNode;
    FContextColumn: Integer;
    // --- options -----------------------------------------------------------
    FTheme: TSkiaTreeTheme;
    FColors: TSkiaTreeColors;
    FEffects: TSkiaTreeEffectsOptions;
    FMultiSelect: Boolean;
    FReadOnly: Boolean;
    FShowTreeLines: Boolean;
    FTreeLineStyle: TSkiaTreeLineStyle;
    FTreeLineWidth: Single;
    FIndentWidth: Single;
    FSelectionBorderRadius: Single;
    FArrowSize: Single;
    FShowGridLines: Boolean;
    FShowScrollBars: Boolean;
    FShowIcons: Boolean;
    FAllowKeyDelete: Boolean;
    FFontName: string;
    FFontSize: Single;
    FHeaderFont: TFont;
    // --- selection / focus / hot -------------------------------------------
    FSelectedList: TList<PVirtualNode>;
    FAnchorNode: PVirtualNode;
    FFocusedNode: PVirtualNode;
    FHotNode: PVirtualNode;
    FHotColumn: Integer;
    FLastMouseDownStamp: Int64;
    FLastClickNode: PVirtualNode;
    FLastClickColumn: Integer;
    FMouseCapture: Boolean;
    // --- scroll ------------------------------------------------------------
    FScrollX, FScrollY: Single;
    FTargetScrollX, FTargetScrollY: Single;
    FScrollVelX, FScrollVelY: Single;
    FBarDragKind: TSkScrollbarDragKind;
    FBarDragStart: Single;
    FBarDragScrollStart: Single;
    FHoverBarKind: TSkScrollbarDragKind;
    FScrollbarAlpha: Single;
    FScrollbarUseStamp: Double;
    FLastMousePos: TPointF;
    FMouseIsDown: Boolean;
    FMouseDownPos: TPointF;
    FPossibleDrag: Boolean;
    // --- bookmark / match markers ---------------------------------------------
    FTrackTicks: TList<TSkTrackTick>; // proportional ticks of the current frame
    FMarkerFan: Single;           // eased 0..1 fisheye fan-out of the ticks
    FMarkerFanTarget: Single;     // fan target driven by cursor proximity
    FHotTrackTickIndex: Integer; // tick under the cursor (-1 = none)
    // --- animation ---------------------------------------------------------
    FAnimClock: Double;
    FExpandAnim: TSkiaTreeExpandAnim;
    // One overlay record per deleted row: a batch delete fades/slides every
    // visible row simultaneously instead of overwriting the previous one.
    FOverlayAnims: TList<TSkiaTreeOverlayAnim>;
    FParticles: TList<TSkiaTreeParticle>;
    FSlideAnimCount: Integer;      // nodes with a pending SlideOffsetY > 0
    // --- expand/collapse images ---------------------------------------------
    FExpandImageClosed: ISkImage;
    FExpandImageOpen: ISkImage;
    // --- inline editor -----------------------------------------------------
    FEditor: TEdit;
    FEditorState: TSkEditorState;
    FEditingNode: PVirtualNode;
    FEditingColumn: Integer;
    // --- drag & drop -------------------------------------------------------
    FDragNode: PVirtualNode;
    FDragActive: Boolean;
    FDragAccepted: Boolean;
    FDragStartPos: TPointF;
    FDragImage: ISkImage;
    FDragTargetNode: PVirtualNode;
    FDropMode: TSkDropMode;
    FExternalDrag: Boolean;
    // --- incremental search -------------------------------------------------
    FSearchText: string;
    FSearchStamp: Double;
    // --- threading ------------------------------------------------------------
    FTreeLock: TCriticalSection;   // guards structure + animations + paint data
    FNeedsRepaint: Boolean;        // a frame is required before the worker sleeps
    FFollowupFrames: Integer;      // render cycles still owed after a state change
    FSleepPending: Boolean;
    FRenderParked: Boolean;        // worker currently waiting on FWakeEvent
    FWakeEvent: TEvent;            // sleeps the worker when nothing is animated
    FShuttingDown: Boolean;        // destructor is running
    // --- cached skia objects -------------------------------------------------
    FPaintFill: ISkPaint;
    FPaintStroke: ISkPaint;
    FPaintImage: ISkPaint;
    FFont: ISkFont;
    FSkHeaderFont: ISkFont;
    FFontAscent: Single;
    FFontDescent: Single;
    FFontLineHeight: Single;
    FHeaderFontAscent: Single;
    FHeaderFontDescent: Single;
    FHeaderFontLineHeight: Single;
    FDrawOpacity: Single;
    // --- events ---------------------------------------------------------------
    FSleepQueued: Boolean;
    FOnInitNode: TSkiaTreeInitNodeEvent;
    FOnFreeNode: TSkiaTreeFreeNodeEvent;
    FOnGetText: TSkiaTreeGetTextEvent;
    FOnMeasureItem: TSkiaTreeMeasureItemEvent;
    FOnBeforeCellPaint: TSkiaTreeCellPaintEvent;
    FOnAfterCellPaint: TSkiaTreeCellPaintEvent;
    FOnPaintText: TSkiaTreePaintTextEvent;
    FOnDrawNode: TSkiaTreeDrawNodeEvent;
    FOnGetNodeIcon: TSkiaTreeGetNodeIconEvent;
    FOnDrawNodeIcon: TSkiaTreeDrawNodeIconEvent;
    FOnChange: TSkiaTreeChangeEvent;
    FOnHotChange: TSkiaTreeHotChangeEvent;
    FOnChecking: TSkiaTreeNodeActionEvent;
    FOnChecked: TSkiaTreeCheckChangeEvent;
    FOnExpanding: TSkiaTreeNodeActionEvent;
    FOnCollapsing: TSkiaTreeNodeActionEvent;
    FOnExpanded: TSkiaTreeNodeEvent;
    FOnCollapsed: TSkiaTreeNodeEvent;
    FOnCompareNodes: TSkiaTreeCompareEvent;
    FOnHeaderClick: TSkiaTreeHeaderClickEvent;
    FOnHeaderDblClick: TSkiaTreeHeaderClickEvent;
    FOnColumnResized: TSkiaTreeColumnEvent;
    FOnColumnMoved: TSkiaTreeColumnMovedEvent;
    FOnEditing: TSkiaTreeEditingEvent;
    FOnCreateEditor: TSkiaTreeCreateEditorEvent;
    FOnNewText: TSkiaTreeNewTextEvent;
    FOnEdited: TSkiaTreeEditedEvent;
    FOnDragAllowed: TSkiaTreeDragAllowedEvent;
    FOnNodeDragOver: TSkiaTreeDragOverEvent;
    FOnNodeDragDrop: TSkiaTreeDragDropEvent;
    FOnNodeMoved: TSkiaTreeNodeMovedEvent;
    FOnIncrementalSearch: TSkiaTreeSearchEvent;
    FOnScroll: TSkiaTreeScrollEvent;
    FOnBeforeDraw: TSkiaTreePaintEvent;
    FOnAfterDraw: TSkiaTreePaintEvent;
    // --- new feature events -----------------------------------------------------
    FOnInitChildren: TSkiaTreeInitChildrenEvent;
    FOnFilterNode: TSkiaTreeFilterEvent;
    FOnGetFooterText: TSkiaTreeFooterTextEvent;
    // --- cell-type events ---------------------------------------------------
    FOnGetCellItems: TSkiaTreeGetCellItemsEvent;
    FOnCellPick: TSkiaTreeCellPickEvent;
    FOnCellDropDown: TSkiaTreeCellDropDownEvent;
    FOnCellRating: TSkiaTreeCellRatingEvent;
    FOnCellProgressClick: TSkiaTreeCellProgressEvent;
    FOnGetSparkline: TSkiaTreeGetSparklineEvent;
    FOnCellButtonClick: TSkiaTreeCellButtonClickEvent;
    FOnCellButtonHot: TSkiaTreeCellButtonHotEvent;
    FOnGetHint: TSkGetHintEvent;
    FOnNodeContextPopup: TSkNodeContextPopupEvent;
    // --- private getters / setters -------------------------------------------
    function GetExpanded(ANode: PVirtualNode): Boolean;
    function GetNodeCheckState(ANode: PVirtualNode): TCheckState;
    function GetNodeCount: Integer;
    function GetNodeHeightOf(ANode: PVirtualNode): Single;
    function GetSelected(ANode: PVirtualNode): Boolean;
    function GetTopNode: PVirtualNode;
    function GetVisibleNodeCount: Integer;
    function GetSelectedCount: Integer;
    function IsEditorActive: Boolean;
    procedure SetAllowKeyDelete(const AValue: Boolean);
    procedure SetArrowSize(const AValue: Single);
    procedure SetAutoSort(const AValue: Boolean);
    procedure SetColors(const AValue: TSkiaTreeColors);
    procedure SetColumns(const AValue: TSkiaTreeColumns);
    procedure SetDefaultNodeHeight(const AValue: Single);
    procedure SetEffects(const AValue: TSkiaTreeEffectsOptions);
    procedure SetExpanded(ANode: PVirtualNode; const AValue: Boolean);
    procedure SetFFontName(const AValue: string);
    procedure SetFFontSize(const AValue: Single);
    procedure SetFocusedNode(const AValue: PVirtualNode);
    procedure SetHeaderHeight(const AValue: Single);
    procedure SetHeaderVisible(const AValue: Boolean);
    procedure SetMainColumn(const AValue: Integer);
    procedure SetMultiSelect(const AValue: Boolean);
    procedure SetNodeCheckState(ANode: PVirtualNode; const AValue: TCheckState);
    procedure SetNodeHeightOf(ANode: PVirtualNode; const AValue: Single);
    procedure SetReadOnly(const AValue: Boolean);
    procedure SetSelected(ANode: PVirtualNode; const AValue: Boolean);
    procedure SetShowGridLines(const AValue: Boolean);
    procedure SetShowIcons(const AValue: Boolean);
    procedure SetHotTrackParts(const AValue: TSkHotTrackParts);
    procedure SetHintOptions(const AValue: TSkHintOptions);
    procedure SetHintEffect(const AValue: TSkiaTreeAddNodeEffect);
    procedure SetHintDelay(const AValue: Single);
    procedure SetHintAnimDuration(const AValue: Single);
    procedure SetHintMaxWidth(const AValue: Single);
    procedure SetShowScrollBars(const AValue: Boolean);
    procedure SetShowTreeLines(const AValue: Boolean);
    procedure SetIndentWidth(const AValue: Single);
    procedure SetSelectionBorderRadius(const AValue: Single);
    procedure SetTheme(const AValue: TSkiaTreeTheme);
    procedure SetTopNode(const AValue: PVirtualNode);
    procedure SetTreeLineWidth(const AValue: Single);
    procedure SetTreeLineStyle(const AValue: TSkiaTreeLineStyle);
    procedure SetHeaderFont(const AValue: TFont);
    procedure HeaderFontChanged(Sender: TObject);
    // --- private implementation helpers ---------------------------------------
    function ContentHeight: Single;
    function ContentWidth: Single;
    function AnimationsActive: Boolean;
    function CompareNodes(ANode1, ANode2: PVirtualNode; const AColumn: Integer): Integer;
    function FindSearchMatch(const AText: string): PVirtualNode;
    function GetHitInfo(const AX, AY: Single; out ANode: PVirtualNode; out AColumn: Integer; out AInToggle, AInCheck: Boolean): Boolean;
    function GetStoredNodeText(ANode: PVirtualNode; AColumn: Integer): string;
    function HasAsParent(ANode, ACandidate: PVirtualNode): Boolean;
    function IsLastVisibleChild(ANode: PVirtualNode): Boolean;
    function ResolveNodeIcon(ANode: PVirtualNode): TSkNodeIconKind;
    function HeaderHitTest(const AX: Single; out AColumnIndex: Integer; out AOnEdge: Boolean): Boolean;
    function HitTestScrollbar(const AX, AY: Single): TSkScrollbarDragKind;
    function MaxScrollX: Single;
    function MaxScrollY: Single;
    function NowStamp: Int64;
    function RowIndexAtY(const AY: Single): Integer;
    function SortSiblings(AHead: PVirtualNode; const AColumn: Integer; const ADescending: Boolean): PVirtualNode;
    function StampToSeconds(const AStamp: Int64): Double;
    function TextWidth(const AText: string): Single;
    function UpdateDropTarget(const AX, AY: Single): PVirtualNode;
    function ViewHeight: Single;
    function VisibleIndexOf(ANode: PVirtualNode): Integer;
    procedure AddToSelection(ANode: PVirtualNode);
    function AllocateNode: PVirtualNode;
    procedure AllocateFonts;
    procedure ApplyAddNodeEffect(ANode: PVirtualNode);
    procedure ApplyThemePreset(ATheme: TSkiaTreeTheme);
    procedure BeginEditInternal(ANode: PVirtualNode; AColumn: Integer);
    procedure ClearAnimations;
    procedure ClearDragState;
    procedure CommitEditor(const ACancel: Boolean);
    procedure EditorExit(Sender: TObject);
    { Editor key handling is split per framework: FMX delivers a KeyChar }
    { alongside the key code, VCL only the key code. Both delegate to the }
    { shared EditorKeyDownCore below.                                     }
    {$IFDEF SKVT_FMX}
    procedure EditorKeyDown(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
    {$ELSE}
    procedure EditorKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    {$ENDIF}
    procedure EditorKeyDownCore(var Key: Word);
    { Places the inline editor; coordinates are rounded for the VCL. }
    procedure SetEditorBounds(const ALeft, ATop, AWidth, AHeight: Single);
    procedure EndDrag(const AAccept: Boolean);
    procedure EnsureFonts;
    procedure FreeSubtree(var ANode: PVirtualNode);
    procedure LinkNode(ANode, AParent: PVirtualNode; const AAsFirst: Boolean);
    procedure MarkScrollbarUse;
    procedure PlaceEditor;
    procedure PropagateCheckDown(ANode: PVirtualNode; const AState: TCheckState);
    procedure RecordOldRowYs(const AMap: TDictionary<PVirtualNode, Single>);
    procedure ApplySlideOffsets(const AMap: TDictionary<PVirtualNode, Single>);
    procedure ClearSlideOffsets;
    procedure RemoveFromSelection(ANode: PVirtualNode);
    procedure ScrollTargetChanged;
    procedure SearchKeyPressed(const AKeyChar: Char);
    procedure SetCheckStateInternal(ANode: PVirtualNode; const AState: TCheckState; const APropagate: Boolean);
    procedure SetScrollPos(const AX, AY: Single);
    procedure SpawnParticles(const ASurface: ISkSurface; const ARegion: TRectF; const AEffect: TSkiaTreeDeleteEffect; const ABudget: Integer);
    procedure StructureChanged;
    procedure TryBeginDrag(const AX, AY: Single);
    function RenderNodeImage(ANode: PVirtualNode): ISkImage;
    procedure UnlinkNode(ANode: PVirtualNode);
    procedure InitNewNode(ANode, AParent: PVirtualNode);
    procedure SetNodeCaption(ANode: PVirtualNode; const ACaption: string);
    procedure SetNodeSubText(ANode: PVirtualNode; AColumn: Integer; const AText: string);
    procedure ReindexChildren(AParent: PVirtualNode);
    procedure DetachNodeState(ANode: PVirtualNode);
    function ContentTop: Single;
    procedure UpdateCheckUp(ANode: PVirtualNode);
    procedure UpdateDragState(const AX, AY: Single);
    procedure VisualChanged;
    procedure RequestRender;
    { Asks the UI thread to blit the current back buffer: directly when }
    { called on the main thread, queued via TThread.Queue otherwise.     }
    procedure QueueRedraw;
    procedure ScheduleSleep;
    function CaptureRegionSurface(const ARegion: TRectF): ISkSurface;
    procedure StartOverlayImage(const ASurface: ISkSurface; const ARegion: TRectF; const ASlide: Boolean; const ARemovedHeight: Single);
    procedure StartDeleteVisuals(const ARegion: TRectF; const AEffect: TSkiaTreeDeleteEffect; const ASurface: ISkSurface; const ARemovedHeight: Single; const ABudget: Integer);
    procedure StepAnimations(const ADeltaSeconds: Double);
    procedure RebuildVisibleCache;
    // --- rendering helpers ------------------------------------------------------
    procedure PaintTree(const ACanvas: ISkCanvas; const ADest: TRectF);
    procedure DrawRowsRegion(const ACanvas: ISkCanvas);
    procedure DrawHeader(const ACanvas: ISkCanvas);
    procedure DrawRow(const ACanvas: ISkCanvas; const ARowIndex: Integer; const ARowRect: TRectF; const AAlphaMul, AOffsetX: Single);
    procedure DrawTreeLines(const ACanvas: ISkCanvas; ANode: PVirtualNode; const ARowRect: TRectF; const ABaseX, AClipRight: Single; const AAlphaMul: Single);
    procedure DrawNodeIcon(const ACanvas: ISkCanvas; ANode: PVirtualNode; const ARect: TRectF; const AAlphaMul: Single);
    procedure DrawIconGlyph(const ACanvas: ISkCanvas; const AKind: TSkNodeIconKind; const ARect: TRectF; const AColor: TAlphaColor; const AAlphaMul: Single);
    procedure DrawCellText(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellText: string; const ATextRect: TRectF; const AAlphaMul: Single; const ABold: Boolean = False);
    procedure DrawExpanderGlyph(const ACanvas: ISkCanvas; const ANode: PVirtualNode; const ACX, ACY: Single; const AAngle: Single; const AAlphaMul: Single);
    procedure DrawCheckGlyph(const ACanvas: ISkCanvas; const ARect: TRectF; ANode: PVirtualNode; const AAlphaMul: Single);
    procedure DrawSortGlyph(const ACanvas: ISkCanvas; const ACX, ACY, ASize: Single; const AAscending: Boolean; const AColor: TAlphaColor);
    procedure DrawOverlayImage(const ACanvas: ISkCanvas);
    procedure DrawParticles(const ACanvas: ISkCanvas);
    procedure DrawDropMark(const ACanvas: ISkCanvas);
    procedure DrawDragImage(const ACanvas: ISkCanvas);
    procedure DrawScrollbars(const ACanvas: ISkCanvas);
    procedure DrawSearchBadge(const ACanvas: ISkCanvas);
    procedure DrawDesignGhost(const ACanvas: ISkCanvas);
    procedure DrawFooter(const ACanvas: ISkCanvas);
    function FooterTop: Single;
    function FooterVisible: Boolean;
    function HitTestFooter(const AX, AY: Single; out AColumn: Integer): Boolean;
    procedure DrawHeaderMenu(const ACanvas: ISkCanvas);
    function HeaderMenuRect: TRectF;
    function HeaderMenuEntryAt(const AX, AY: Single): Integer;
    procedure CloseHeaderMenu;
    procedure CopySelectionToClipboard;
    procedure ApplyFilterInternal;
    function GetFiltered(ANode: PVirtualNode): Boolean;
    procedure SetFilterText(const AValue: string);
    procedure SetFilterMode(const AValue: TSkFilterMode);
    procedure SetShowFooter(const AValue: Boolean);
    procedure SetFooterHeight(const AValue: Single);
    procedure SetHotTrack(const AValue: Boolean);
    procedure SetFixedColumns(const AValue: Integer);
    function GetFixedColumnOffset: Single;
    { Screen X of a visible column's left edge honouring FixedColumns: the }
    { first FixedColumns visible columns stay pinned, everything else      }
    { scrolls by FScrollX underneath the pinned block.                    }
    function ColumnScreenLeft(const AIndex: Integer): Single;
    { Visible-index of AIndex among the visible columns (0-based); -1 when }
    { the column is not visible.                                          }
    function VisibleIndexOfColumn(const AIndex: Integer): Integer;
    { Index of the visible column occupying screen X (with pinning), -1   }
    { when the position is unoccupied.                                    }
    function ColumnAtScreenX(const AX: Single): Integer;
    { ---- cell-type pipeline ---------------------------------------------- }
    { Effective cell type of a column incl. the coCellXXX mirror flags.   }
    class function CellTypeOf(const AColumn: TSkiaTreeColumn): TSkCellType; static;
    { Layout of the interactive part inside a cell: combo button, star    }
    { row, toolbar buttons. Returns the hit part index at AX, AY or -1.    }
    function CellComboButtonRect(const ACellRect: TRectF): TRectF;
    function RatingStarRects(const ACellRect: TRectF; AColumn: Integer): TArray<TRectF>;
    function ToolbarButtonRects(const ACellRect: TRectF; AColumn: Integer): TArray<TRectF>;
    function ComboPopupRect: TRectF;
    function ComboEntryAt(const AX, AY: Single): Integer;
    procedure OpenComboPopup(ANode: PVirtualNode; AColumn: Integer);
    procedure CloseComboPopup(const ACommit: Boolean);
    procedure CommitComboPick(AIndex: Integer);
    procedure DrawCellByType(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellType: TSkCellType; const AText: string; const ACellRect, AContentRect: TRectF; const AAlphaMul: Single);
    procedure DrawComboCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const ACellRect: TRectF; const AAlphaMul: Single);
    procedure DrawRatingCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const ACellRect: TRectF; const AAlphaMul: Single);
    procedure DrawProgressCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const AContentRect: TRectF; const AAlphaMul: Single);
    procedure DrawSparklineCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const AContentRect: TRectF; const AAlphaMul: Single);
    procedure DrawToolbarCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellRect: TRectF; const AAlphaMul: Single);
    procedure DrawComboPopup(const ACanvas: ISkCanvas);
    { Hit helpers shared by MouseDown/MouseMove: return the star / button }
    { index under the cursor or the progress percentage at X, -1 = miss.  }
    function RatingHitPart(ANode: PVirtualNode; AColumn: Integer; const AX, AY: Single): Integer;
    function ToolbarHitPart(ANode: PVirtualNode; AColumn: Integer; const AX, AY: Single): Integer;
    function ProgressPercentAt(ANode: PVirtualNode; AColumn: Integer; const AX: Single): Integer;
    { Unified hot-part resolution for MouseMove: -1 when the cursor is not }
    { over an interactive sub-part (combo button, star, toolbar chip).       }
    function CellPartAt(ANode: PVirtualNode; AColumn: Integer; const AInToggle, AInCheck: Boolean; const AX, AY: Single): Integer;
    { Stores a new rating (1..MaxRating) as the cell text and fires         }
    { OnCellRating.                                                        }
    procedure ApplyCellRating(ANode: PVirtualNode; AColumn: Integer; ARating: Integer);
    function EllipsizeText(const AText: string; const AMaxWidth: Single): string;
    { ---- bookmarks & match markers ------------------------------------------ }
    { Text every cell is matched against while highlighting: the running }
    { type-ahead first, the active FilterText as fallback ('' = none).    }
    function ActiveMatchText: string;
    { True when ACellText contains the active match text (case-insensitive). }
    function CellTextHasActiveMatch(const AText: string): Boolean;
    { True when any visible row carries a bookmark (cheap F3 dispatch). }
    function HasAnyBookmark: Boolean;
    { Rebuilds FTrackTicks from all visible bookmarked / matched rows. }
    procedure CollectTrackTicks;
    { Fans ticks within SKTREE_TICK_FAN_RANGE of ACursorY apart so that each }
    { one is at least SKTREE_TICK_FAN_PITCH away from its neighbours; the    }
    { displacement is blended by the eased FMarkerFan. Fanned positions are }
    { clamped to the track bounds.                                          }
    procedure ApplyTrackTickFanout(const ACursorY: Single);
    { Index of the tick at the given position (rebuilds the fan for AY), -1 = miss. }
    function TrackTickAt(const AX, AY: Single): Integer;
    { Draws the marker lane, its ticks and the hairline leader lines. }
    procedure DrawTrackMarkers(const ACanvas: ISkCanvas; const AAlpha: Single);
    { Caption tooltip of the tick under the cursor. }
    procedure DrawTrackTickTooltip(const ACanvas: ISkCanvas);
    { Hover handling of the marker lane: fan target, hot tick, tooltip. }
    procedure UpdateTrackMarkerHover(const AX, AY: Single);
    { Paints translucent aqua rounded rects behind every occurrence of the }
    { active match text inside AText at the given baseline. }
    procedure DrawMatchSpans(const ACanvas: ISkCanvas; const AText: string; const AX, ABaselineY, AAlphaMul: Single; const ATextColor: TAlphaColor);
    { 1 px aqua inner border of a cell whose text contains an active match. }
    procedure DrawCellMatchBorder(const ACanvas: ISkCanvas; const ACellRect: TRectF; const AAlphaMul: Single);
    { Cycles the visible nodes matching the active search / filter text. }
    procedure JumpToNextSearchMatch(const ABackward: Boolean);
    { ---- custom hints ------------------------------------------------------- }
    { Resets the running hint (target change, click, wheel scroll, leave). The }
    { panel disappears without a fade so the next hover starts a fresh delay.  }
    procedure ResetHint;
    { Resolves the hover target under the cursor and restarts / keeps the hint }
    { delay timer accordingly. Runs inside MouseMove under FTreeLock.          }
    procedure UpdateHintHover(const AX, AY: Single);
    { Runs the delay + reveal animation of the hint on the worker thread. }
    procedure StepHint(const ADeltaSeconds: Double);
    { Draws the hint panel as the last overlay on top of everything. }
    procedure DrawHint(const ACanvas: ISkCanvas);
    { Wraps AText into lines of at most FHintMaxWidth and joins them with #10. }
    function WrapHintText(const AText: string): string;
    { ---- framework-shared pointer input pipeline ------------------------- }
    { The whole interaction logic lives in these framework-agnostic methods }
    { (Single coordinates, TShiftState, virtual key codes). The FMX mouse / }
    { key overrides and the VCL message handlers below are thin adapters    }
    { that only translate their framework events into these calls.          }
    procedure HandlePointerDown(Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure HandlePointerMove(Shift: TShiftState; X, Y: Single);
    procedure HandlePointerUp(Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure HandleWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
    procedure HandlePointerLeave;
    { Applies the shared keyboard logic (navigation, editing, delete, copy, }
    { incremental search) for a translated key. KeyChar feeds the printable }
    { character pipeline (FMX only; VCL passes #0 for non-printable keys).  }
    procedure HandleKeyDownShared(var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
    { Framework-independent cursor switch used by MouseMove / DoMouseLeave. }
    procedure SetTreeCursor(const ACursor: TCursor);
    { Converts a control-local position to screen coordinates for popup
      anchoring (LocalToScreen under FMX, ClientToScreen under the VCL). }
    function PointerToScreen(const ALocalPos: TPointF): TPointF;
    { Copies the selected rows to the clipboard through the framework service. }
    procedure CopyTextToClipboard(const AText: string);
    { ---- VCL host layer ---------------------------------------------------- }
    { The VCL delivers input through window messages instead of virtual }
    { TControl methods. These handlers translate the messages and forward }
    { everything into the shared pointer / key pipeline above.           }
    {$IFDEF SKVT_VCL}
    procedure WMLButtonDown(var Message: TWMLButtonDown); message WM_LBUTTONDOWN;
    procedure WMRButtonDown(var Message: TWMRButtonDown); message WM_RBUTTONDOWN;
    procedure WMMButtonDown(var Message: TWMMButtonDown); message WM_MBUTTONDOWN;
    procedure WMLButtonDblClk(var Message: TWMLButtonDown); message WM_LBUTTONDBLCLK;
    procedure WMMouseMove(var Message: TWMMouseMove); message WM_MOUSEMOVE;
    procedure WMLButtonUp(var Message: TWMLButtonUp); message WM_LBUTTONUP;
    procedure WMRButtonUp(var Message: TWMRButtonUp); message WM_RBUTTONUP;
    procedure WMMButtonUp(var Message: TWMMButtonUp); message WM_MBUTTONUP;
    procedure WMMouseWheel(var Message: TWMMouseWheel); message WM_MOUSEWHEEL;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
    procedure WMGetDlgCode(var Message: TWMGetDlgCode); message WM_GETDLGCODE;
    { VCL key override: translates VK_* codes into the shared pipeline. }
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    { VCL drag & drop hook of the external FMX-style integration. }
    procedure DragOver(Source: TObject; X, Y: Integer; State: TDragState; var Accept: Boolean); override;
    procedure DragDrop(Source: TObject; X, Y: Integer); override;
    {$ENDIF}
  protected
    // --- TSkiaCustomThreadedBase hooks ------------------------------------------
    procedure UpdateLogic(const DeltaTime: Double); override;
    procedure RenderEffect(const ACanvas: ISkCanvas; const ADest: TRectF; const ATime: Double); override;
    procedure Draw(const ACanvas: ISkCanvas; const ADest: TRectF; const AOpacity: Single); override;
    procedure Resize; override;
    procedure Loaded; override;
    // --- TControl overrides (FMX) ----------------------------------------------
    {$IFDEF SKVT_FMX}
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Single); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Single); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Single); override;
    procedure MouseWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean); override;
    procedure DoMouseLeave; override;
    procedure KeyDown(var Key: Word; var KeyChar: WideChar; Shift: TShiftState); override;
    procedure DragOver(const Data: TDragObject; const Point: TPointF; var Operation: TDragOperation); override;
    procedure DragDrop(const Data: TDragObject; const Point: TPointF); override;
    {$ENDIF}
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    { -- structure management ------------------------------------------------- }
    function AddChild(AParent: PVirtualNode): PVirtualNode; overload;
    function AddChild(AParent: PVirtualNode; const ACaption: string): PVirtualNode; overload;
    function AddChild(AParent: PVirtualNode; const ACaption: string; const ASubTexts: array of string): PVirtualNode; overload;
    function AddChildFirst(AParent: PVirtualNode): PVirtualNode; overload;
    function AddChildFirst(AParent: PVirtualNode; const ACaption: string): PVirtualNode; overload;
    function AddNode(AParent: PVirtualNode; const ACaption: string = ''): PVirtualNode;
    function InsertNode(ARelative: PVirtualNode; AMode: TSkNodeAttachMode): PVirtualNode;
    procedure DeleteNode(ANode: PVirtualNode);
    procedure DeleteChildren(ANode: PVirtualNode);
    procedure DeleteSelectedNodes;
    procedure Clear;
    function MoveNode(ANode, ATarget: PVirtualNode; AMode: TSkDropMode): Boolean;

    { -- navigation ------------------------------------------------------------ }
    function GetFirst: PVirtualNode;
    function GetLast: PVirtualNode;
    function GetNext(ANode: PVirtualNode): PVirtualNode;
    function GetPrevious(ANode: PVirtualNode): PVirtualNode;
    function GetFirstChild(AParent: PVirtualNode): PVirtualNode;
    function GetLastChild(AParent: PVirtualNode): PVirtualNode;
    function GetNextSibling(ANode: PVirtualNode): PVirtualNode;
    function GetPrevSibling(ANode: PVirtualNode): PVirtualNode;
    function GetLevel(ANode: PVirtualNode): Integer;
    function HasChildren(ANode: PVirtualNode): Boolean;
    function IsVisible(ANode: PVirtualNode): Boolean;

    { -- hit testing and geometry ---------------------------------------------- }
    function GetNodeAt(const AX, AY: Single): PVirtualNode;
    function GetColumnAt(const AX: Single): Integer;
    function NodeRect(ANode: PVirtualNode): TRectF;
    function CellRect(ANode: PVirtualNode; AColumn: Integer): TRectF;
    procedure ApplyFilter(const AFilterText: string);
    procedure ClearFilter;

    { -- node data and text ----------------------------------------------------- }
    function GetNodeData(ANode: PVirtualNode): Pointer;
    function GetNodeText(ANode: PVirtualNode; AColumn: Integer): string;
    function GetNodeText0(ANode: PVirtualNode): string;
    procedure SetNodeText0(ANode: PVirtualNode; const AValue: string);
    procedure SetCellText(ANode: PVirtualNode; AColumn: Integer; const AValue: string);

    { -- selection / focus ------------------------------------------------------ }
    procedure ClearSelection;
    procedure SelectAll;
    procedure SelectRange(AStartNode, AEndNode: PVirtualNode);
    procedure ScrollIntoView(ANode: PVirtualNode; const ACenter: Boolean = False);

    { -- expand / collapse ------------------------------------------------------- }
    procedure ExpandNode(ANode: PVirtualNode);
    procedure CollapseNode(ANode: PVirtualNode);
    procedure ToggleNode(ANode: PVirtualNode);
    procedure FullExpand;
    procedure FullCollapse;

    { -- checks ------------------------------------------------------------------- }
    procedure ToggleCheck(ANode: PVirtualNode);

    { -- bookmarks ------------------------------------------------------------------ }
    { Pins / unpins ANode. Bookmarked rows draw an aqua gutter dot and a }
    { proportional tick inside the vertical scrollbar track; the marker lane }
    { stays visible even while the scrollbar thumb itself has faded out. }
    procedure ToggleBookmark(ANode: PVirtualNode);
    { Removes every bookmark in the whole tree, including collapsed and }
    { filtered rows. }
    procedure ClearBookmarks;
    { Focuses the next (previous, when ABackward) visible bookmarked row and }
    { scrolls it smoothly into view; wraps around at the ends. }
    procedure JumpToNextBookmark(ABackward: Boolean = False);

    { -- sorting ------------------------------------------------------------------- }
    { Sorts by AColumn. With AAddToExisting the column becomes the primary key }
    { and previously sorted columns stay active as secondary keys (the       }
    { classic click / shift-click refinement flow).                          }
    procedure SortTree(AColumn: Integer; ADirection: TSortDirection; const ARecursive: Boolean = True; const AAddToExisting: Boolean = False);
    procedure AutoFitColumn(AColumn: Integer);

    { -- inline editing -------------------------------------------------------------- }
    procedure EditNode(ANode: PVirtualNode; AColumn: Integer);

    { -- expand images ---------------------------------------------------------------- }
    procedure LoadExpandImagesFromFile(const AClosedFile, AOpenFile: string);
    procedure LoadExpandImagesFromStream(AClosedStream, AOpenStream: TStream);
    { Resets both expand images back to the built-in vector chevrons. }
    procedure ClearExpandImages;

    { -- batching / invalidation ------------------------------------------------------- }
    procedure BeginUpdate;
    procedure EndUpdate;
    procedure InvalidateNode(ANode: PVirtualNode);

    { -- properties ---------------------------------------------------------------- }
    property RootNode: PVirtualNode read FRoot;
    property NodeCount: Integer read GetNodeCount;
    property VisibleCount: Integer read GetVisibleNodeCount;
    property SelectedCount: Integer read GetSelectedCount;
    property CheckState[ANode: PVirtualNode]: TCheckState read GetNodeCheckState write SetNodeCheckState;
    property Expanded[ANode: PVirtualNode]: Boolean read GetExpanded write SetExpanded;
    property NodeHeight[ANode: PVirtualNode]: Single read GetNodeHeightOf write SetNodeHeightOf;
    property Selected[ANode: PVirtualNode]: Boolean read GetSelected write SetSelected;
    property FocusedNode: PVirtualNode read FFocusedNode write SetFocusedNode;
    property TopNode: PVirtualNode read GetTopNode write SetTopNode;
    property OffsetX: Single read FScrollX;
    property OffsetY: Single read FScrollY;
    property DragNode: PVirtualNode read FDragNode;
    property IsEditing: Boolean read IsEditorActive;
    property SearchText: string read FSearchText;
    property NodeText[ANode: PVirtualNode]: string read GetNodeText0 write SetNodeText0;
    property CellText[ANode: PVirtualNode; AColumn: Integer]: string read GetNodeText write SetCellText;
    { True when the node is currently hidden by the active FilterText. }
    property Filtered[ANode: PVirtualNode]: Boolean read GetFiltered;
    { True while the coDropDown popup is open. Read-only at runtime. }
    property ComboPopupVisible: Boolean read FComboVisible;
    { Row / column of the last right click reported through OnNodeContextPopup;
      menu item click handlers use them instead of caching node pointers. The
      column is -1 when the click landed on the free area. }
    property ContextNode: PVirtualNode read FContextNode;
    property ContextColumn: Integer read FContextColumn;
  published
    { -- layout and options ------------------------------------------------------- }
    property Align;
    property AllowKeyDelete: Boolean read FAllowKeyDelete write SetAllowKeyDelete default True;
    // NOTE: default values are set in the constructor; Delphi does not allow
    // "default <float>" on Single properties, so these carry no default clause.
    property ArrowSize: Single read FArrowSize write SetArrowSize;
    property AutoSort: Boolean read FAutoSort write SetAutoSort default True;
    property Columns: TSkiaTreeColumns read FColumns write SetColumns;
    property Colors: TSkiaTreeColors read FColors write SetColors;
    property DefaultNodeHeight: Single read FDefaultNodeHeight write SetDefaultNodeHeight;
    property Effects: TSkiaTreeEffectsOptions read FEffects write SetEffects;
    property FontName: string read FFontName write SetFFontName;
    property FontSize: Single read FFontSize write SetFFontSize;
    property FooterHeight: Single read FFooterHeight write SetFooterHeight;
    property HeaderFont: TFont read FHeaderFont write SetHeaderFont;
    property HeaderHeight: Single read FHeaderHeight write SetHeaderHeight;
    property HeaderVisible: Boolean read FHeaderVisible write SetHeaderVisible default True;
    { Number of leading visible columns that stay pinned when scrolling
      horizontally (main column first). 0 disables pinning. }
    property FixedColumns: Integer read FFixedColumns write SetFixedColumns default 0;
    property HotTrack: Boolean read FHotTrack write SetHotTrack default True;
    { Selects which visual parts (background / border / font per element plus }
    { expander and check glyph) react to hovering while HotTrack is on. The   }
    { default highlights borders and fonts but never fills a background over  }
    { the hovered text.                                                       }
    property HotTrackParts: TSkHotTrackParts read FHotTrackParts write SetHotTrackParts
      default [htpCellBorder, htpCellFont, htpHeaderBorder, htpHeaderFont, htpFooterBorder, htpFooterFont, htpExpander, htpCheck];
    { Custom Skia hints: which hover targets show a tooltip panel. The default }
    { shows hints for truncated cells, headers and scrollbar tick captions.    }
    property HintOptions: TSkHintOptions read FHintOptions write SetHintOptions
      default [hoShowHints, hoTruncatedOnly, hoHeaderHints, hoTrackTicks];
    { Reveal animation of the hint panel; reuses the add-node effect enum. }
    property HintEffect: TSkiaTreeAddNodeEffect read FHintEffect write SetHintEffect default aeSlideIn;
    { Seconds the cursor must rest on a target before the hint appears. }
    property HintDelay: Single read FHintDelay write SetHintDelay;
    { Seconds the reveal animation takes to complete. }
    property HintAnimDuration: Single read FHintAnimDuration write SetHintAnimDuration;
    { Maximum panel width before the text wraps into multiple lines. }
    property HintMaxWidth: Single read FHintMaxWidth write SetHintMaxWidth;
    property IndentWidth: Single read FIndentWidth write SetIndentWidth;
    property MainColumn: Integer read FMainColumn write SetMainColumn default 0;
    property MultiSelect: Boolean read FMultiSelect write SetMultiSelect default False;
    property NodeDataSize: Integer read FNodeDataSize write FNodeDataSize default 0;
    property ReadOnly: Boolean read FReadOnly write SetReadOnly default False;
    property SelectionBorderRadius: Single read FSelectionBorderRadius write SetSelectionBorderRadius;
    property ShowGridLines: Boolean read FShowGridLines write SetShowGridLines default True;
    property ShowIcons: Boolean read FShowIcons write SetShowIcons default True;
    property ShowFooter: Boolean read FShowFooter write SetShowFooter default False;
    property ShowScrollBars: Boolean read FShowScrollBars write SetShowScrollBars default True;
    property ShowTreeLines: Boolean read FShowTreeLines write SetShowTreeLines default True;
    {$IFDEF SKVT_FMX}
    property TabOrder;
    {$ENDIF}
    property Theme: TSkiaTreeTheme read FTheme write SetTheme default sttDark;
    property TreeLineWidth: Single read FTreeLineWidth write SetTreeLineWidth;
    property TreeLineStyle: TSkiaTreeLineStyle read FTreeLineStyle write SetTreeLineStyle default tlsSolid;
    property Visible;
    { Current filter; setting it re-evaluates every node and rebuilds. }
    property FilterText: string read FFilterText write SetFilterText;
    { How the active FilterText treats non-matching nodes: hiding them }
    { (default) or highlighting matches while everything stays visible. }
    property FilterMode: TSkFilterMode read FFilterMode write SetFilterMode default fmHideNonMatching;

    { -- events --------------------------------------------------------------------- }
    property OnInitNode: TSkiaTreeInitNodeEvent read FOnInitNode write FOnInitNode;
    property OnFreeNode: TSkiaTreeFreeNodeEvent read FOnFreeNode write FOnFreeNode;
    property OnGetText: TSkiaTreeGetTextEvent read FOnGetText write FOnGetText;
    property OnMeasureItem: TSkiaTreeMeasureItemEvent read FOnMeasureItem write FOnMeasureItem;
    property OnBeforeCellPaint: TSkiaTreeCellPaintEvent read FOnBeforeCellPaint write FOnBeforeCellPaint;
    property OnAfterCellPaint: TSkiaTreeCellPaintEvent read FOnAfterCellPaint write FOnAfterCellPaint;
    property OnPaintText: TSkiaTreePaintTextEvent read FOnPaintText write FOnPaintText;
    property OnDrawNode: TSkiaTreeDrawNodeEvent read FOnDrawNode write FOnDrawNode;
    property OnGetNodeIcon: TSkiaTreeGetNodeIconEvent read FOnGetNodeIcon write FOnGetNodeIcon;
    property OnDrawNodeIcon: TSkiaTreeDrawNodeIconEvent read FOnDrawNodeIcon write FOnDrawNodeIcon;
    property OnChange: TSkiaTreeChangeEvent read FOnChange write FOnChange;
    property OnHotChange: TSkiaTreeHotChangeEvent read FOnHotChange write FOnHotChange;
    property OnChecking: TSkiaTreeNodeActionEvent read FOnChecking write FOnChecking;
    property OnChecked: TSkiaTreeCheckChangeEvent read FOnChecked write FOnChecked;
    property OnExpanding: TSkiaTreeNodeActionEvent read FOnExpanding write FOnExpanding;
    property OnCollapsing: TSkiaTreeNodeActionEvent read FOnCollapsing write FOnCollapsing;
    property OnExpanded: TSkiaTreeNodeEvent read FOnExpanded write FOnExpanded;
    property OnCollapsed: TSkiaTreeNodeEvent read FOnCollapsed write FOnCollapsed;
    property OnCompareNodes: TSkiaTreeCompareEvent read FOnCompareNodes write FOnCompareNodes;
    property OnHeaderClick: TSkiaTreeHeaderClickEvent read FOnHeaderClick write FOnHeaderClick;
    property OnHeaderDblClick: TSkiaTreeHeaderClickEvent read FOnHeaderDblClick write FOnHeaderDblClick;
    property OnColumnResized: TSkiaTreeColumnEvent read FOnColumnResized write FOnColumnResized;
    property OnColumnMoved: TSkiaTreeColumnMovedEvent read FOnColumnMoved write FOnColumnMoved;
    property OnEditing: TSkiaTreeEditingEvent read FOnEditing write FOnEditing;
    property OnCreateEditor: TSkiaTreeCreateEditorEvent read FOnCreateEditor write FOnCreateEditor;
    property OnNewText: TSkiaTreeNewTextEvent read FOnNewText write FOnNewText;
    property OnEdited: TSkiaTreeEditedEvent read FOnEdited write FOnEdited;
    property OnDragAllowed: TSkiaTreeDragAllowedEvent read FOnDragAllowed write FOnDragAllowed;
    property OnNodeDragOver: TSkiaTreeDragOverEvent read FOnNodeDragOver write FOnNodeDragOver;
    property OnNodeDragDrop: TSkiaTreeDragDropEvent read FOnNodeDragDrop write FOnNodeDragDrop;
    property OnNodeMoved: TSkiaTreeNodeMovedEvent read FOnNodeMoved write FOnNodeMoved;
    property OnIncrementalSearch: TSkiaTreeSearchEvent read FOnIncrementalSearch write FOnIncrementalSearch;
    property OnScroll: TSkiaTreeScrollEvent read FOnScroll write FOnScroll;
    property OnBeforeDraw: TSkiaTreePaintEvent read FOnBeforeDraw write FOnBeforeDraw;
    property OnAfterDraw: TSkiaTreePaintEvent read FOnAfterDraw write FOnAfterDraw;
    property OnInitChildren: TSkiaTreeInitChildrenEvent read FOnInitChildren write FOnInitChildren;
    property OnFilterNode: TSkiaTreeFilterEvent read FOnFilterNode write FOnFilterNode;
    property OnGetFooterText: TSkiaTreeFooterTextEvent read FOnGetFooterText write FOnGetFooterText;
    { -- cell-type events ------------------------------------------------------ }
    property OnGetCellItems: TSkiaTreeGetCellItemsEvent read FOnGetCellItems write FOnGetCellItems;
    property OnCellPick: TSkiaTreeCellPickEvent read FOnCellPick write FOnCellPick;
    property OnCellDropDown: TSkiaTreeCellDropDownEvent read FOnCellDropDown write FOnCellDropDown;
    property OnCellRating: TSkiaTreeCellRatingEvent read FOnCellRating write FOnCellRating;
    property OnCellProgressClick: TSkiaTreeCellProgressEvent read FOnCellProgressClick write FOnCellProgressClick;
    property OnGetSparkline: TSkiaTreeGetSparklineEvent read FOnGetSparkline write FOnGetSparkline;
    property OnCellButtonClick: TSkiaTreeCellButtonClickEvent read FOnCellButtonClick write FOnCellButtonClick;
    property OnCellButtonHot: TSkiaTreeCellButtonHotEvent read FOnCellButtonHot write FOnCellButtonHot;
    { Custom hints: override or veto the tooltip text of the hovered cell, }
    { header, footer or scrollbar tick (ANode = nil for header / footer).  }
    property OnGetHint: TSkGetHintEvent read FOnGetHint write FOnGetHint;
    { Right-click hook for caller-provided menus (TPopupMenu, skia-circlepopup,
      SkiaCubesPopup, ...). The tree never renders its own row popup; it only
      resolves the hit, focuses the row and hands the screen position over.
      On a column header the built-in visibility menu still opens when the
      handler leaves AHandled False. }
    property OnNodeContextPopup: TSkNodeContextPopupEvent read FOnNodeContextPopup write FOnNodeContextPopup;
  end;

implementation
{ The interface uses clause already covers every unit required by the }
{ implementation below. }

{ -------------------------------------------------------------------------- }
{ Local helpers                                                               }
{ -------------------------------------------------------------------------- }

{ Scales the alpha and rgb channels of a color by AMul (0..1). Used to fade }
{ complete rows or cells during the various node animations.                 }

function SkTMulColor(const AColor: TAlphaColor; const AMul: Single): TAlphaColor;
var
  LA, LR, LG, LB: Integer;
begin
  if AMul >= 0.999 then
    Exit(AColor);
  if AMul <= 0.001 then
    Exit(AColor and $FF000000);
  LA := Round(((AColor shr 24) and $FF) * AMul);
  LR := Round(((AColor shr 16) and $FF) * AMul);
  LG := Round(((AColor shr 8) and $FF) * AMul);
  LB := Round((AColor and $FF) * AMul);
  // Every channel must be widened to Cardinal before the shift: on 64-bit
  // targets Integer is still 32 bit, but (LA shl 24) in an untyped context
  // can end up sign-extended - the explicit casts keep the result exact.
  Result := (Cardinal(LA) shl 24) or (Cardinal(LR) shl 16) or (Cardinal(LG) shl 8) or Cardinal(LB);
end;
{ Linear interpolation between two colors (also interpolates alpha). }
function SkTLerpColor(const AColorA, AColorB: TAlphaColor; const AT: Single): TAlphaColor;
var
  LT: Single;
  LA, LR, LG, LB: Integer;
begin
  if AT <= 0 then
    Exit(AColorA);
  if AT >= 1 then
    Exit(AColorB);
  LT := AT;
  LA := Round(((AColorA shr 24) and $FF) * (1 - LT) + ((AColorB shr 24) and $FF) * LT);
  LR := Round(((AColorA shr 16) and $FF) * (1 - LT) + ((AColorB shr 16) and $FF) * LT);
  LG := Round(((AColorA shr 8) and $FF) * (1 - LT) + ((AColorB shr 8) and $FF) * LT);
  LB := Round((AColorA and $FF) * (1 - LT) + (AColorB and $FF) * LT);
  Result := (Cardinal(LA) shl 24) or (Cardinal(LR) shl 16) or (Cardinal(LG) shl 8) or Cardinal(LB);
end;
{ Scales only the alpha channel of a color by AMul (0..1), keeping hue and }
{ saturation intact - aqua stays aqua while it fades. Used by the aqua     }
{ bookmark / match markers, where SkTMulColor (which darkens the RGB part  }
{ as well) would turn the tint into a muddy teal.                          }
function SkTAlphaMul(const AColor: TAlphaColor; const AMul: Single): TAlphaColor;
var
  LA: Integer;
begin
  if AMul >= 0.999 then
    Exit(AColor);
  if AMul <= 0.001 then
    Exit(AColor and $00FFFFFF);
  LA := Round(((AColor shr 24) and $FF) * AMul);
  Result := (Cardinal(LA) shl 24) or (AColor and $00FFFFFF);
end;
{ Squared RGB distance between two colors; used to skip row-background }
{ pixels during particle sampling so only real ink becomes sand.         }
function SkTColorDist2(const A, B: TAlphaColor): Integer;
var
  DR, DG, DB: Integer;
begin
  DR := ((A shr 16) and $FF) - ((B shr 16) and $FF);
  DG := ((A shr 8) and $FF) - ((B shr 8) and $FF);
  DB := (A and $FF) - (B and $FF);
  Result := DR * DR + DG * DG + DB * DB;
end;
{ Unpacks a pixmap color into a plain TAlphaColor (platform format aware). }
function SkTPixmapColor(const APixmap: ISkPixmap; AX, AY: Integer): TAlphaColor;
begin
  Result := APixmap.Colors[AX, AY];
end;

function SkTEaseOutCubic(const AT: Single): Single;
begin
  if AT <= 0 then
    Exit(0);
  if AT >= 1 then
    Exit(1);
  Result := 1 - Power(1 - AT, 3);
end;

function SkTEaseInQuad(const AT: Single): Single;
begin
  if AT <= 0 then
    Exit(0);
  if AT >= 1 then
    Exit(1);
  Result := AT * AT;
end;
{ Small overshooting ease used by the "pop scale" add effect. }
function SkTEaseOutBack(const AT: Single): Single;
const
  LC1 = 1.70158;
  LC3 = LC1 + 1;
var
  LU: Single;
begin
  if AT <= 0 then
    Exit(0);
  if AT >= 1 then
    Exit(1);
  LU := AT - 1;
  Result := 1 + LC3 * LU * LU * LU + LC1 * LU * LU;
end;

function SkTOffsetRect(const ARect: TRectF; const ADX, ADY: Single): TRectF;
begin
  Result := RectF(ARect.Left + ADX, ARect.Top + ADY, ARect.Right + ADX, ARect.Bottom + ADY);
end;
{ -------------------------------------------------------------------------- }
{ TSkiaTreeColors                                                              }
{ -------------------------------------------------------------------------- }

constructor TSkiaTreeColors.Create(AOwner: TSkiaVirtualTree);
begin
  inherited Create;
  FOwner := AOwner;
  // Default = dark theme; values match the "sttDark" preset.
  FAccent := $FF5B8CFF;
  FArrowColor := $FF9CA3B4;
  FArrowExpandedColor := $FFD8DAE3;
  FArrowHotColor := $FF5B8CFF;
  FBackground := $FF17171F;
  FCheckMark := $FF5B8CFF;
  FFocusBorderColor := $FF5B8CFF;
  FGridLine := $FF38384A;
  FHeaderBackground := $FF121218;
  FHeaderBorder := $FF33333F;
  FHeaderHot := $FF262631;
  FHeaderText := $FFB9BCC9;
  FHotTrackColor := $6600FFFF;
  FRow := $FF1D1D27;
  FRowAlternate := $FF21212C;
  FRowHot := $FF292936;
  FRowSelected := $FF2E3A55;
  FScrollBar := $FF8A8A99;
  FScrollBarHot := $FFB0B0BC;
  FText := $FFD8DAE3;
  FTextDisabled := $FF6B6E7B;
  FTreeLine := $FF3A3A49;
  // Per-element hot colors derived from the aqua HotTrackColor of the dark
  // preset: backgrounds translucent, borders half opaque, fonts bright.
  FRowHotBackground := $3300FFFF;
  FRowHotBorder := $8C00FFFF;
  FRowHotText := $FF9FF7FF;
  FCellHotBackground := $2600FFFF;
  FCellHotBorder := $B300FFFF;
  FCellHotText := $FF9FF7FF;
  FHeaderHotBackground := $2600FFFF;
  FHeaderHotBorder := $8C00FFFF;
  FHeaderHotText := $FF9FF7FF;
  FFooterHotBackground := $2600FFFF;
  FFooterHotBorder := $8C00FFFF;
  FFooterHotText := $FF9FF7FF;
  // Hint panel defaults (dark theme); HintBorder = 0 is the sentinel for the
  // active hot border color of the hovered area.
  FHintBackground := $FF20202A;
  FHintBorder := 0;
  FHintText := $FFF2F4FF;
end;

procedure TSkiaTreeColors.Assign(ASource: TPersistent);
var
  LSource: TSkiaTreeColors;
begin
  if ASource is TSkiaTreeColors then
  begin
    LSource := TSkiaTreeColors(ASource);
    BeginUpdateColors;
    try
      Accent := LSource.Accent;
      ArrowColor := LSource.ArrowColor;
      ArrowExpandedColor := LSource.ArrowExpandedColor;
      ArrowHotColor := LSource.ArrowHotColor;
      Background := LSource.Background;
      CellHotBackground := LSource.CellHotBackground;
      CellHotBorder := LSource.CellHotBorder;
      CellHotText := LSource.CellHotText;
      CheckMark := LSource.CheckMark;
      FocusBorderColor := LSource.FocusBorderColor;
      FooterHotBackground := LSource.FooterHotBackground;
      FooterHotBorder := LSource.FooterHotBorder;
      FooterHotText := LSource.FooterHotText;
      GridLine := LSource.GridLine;
      HeaderBackground := LSource.HeaderBackground;
      HeaderBorder := LSource.HeaderBorder;
      HeaderHot := LSource.HeaderHot;
      HeaderHotBackground := LSource.HeaderHotBackground;
      HeaderHotBorder := LSource.HeaderHotBorder;
      HeaderHotText := LSource.HeaderHotText;
      HeaderText := LSource.HeaderText;
      HintBackground := LSource.HintBackground;
      HintBorder := LSource.HintBorder;
      HintText := LSource.HintText;
      HotTrackColor := LSource.HotTrackColor;
      Row := LSource.Row;
      RowAlternate := LSource.RowAlternate;
      RowHot := LSource.RowHot;
      RowHotBackground := LSource.RowHotBackground;
      RowHotBorder := LSource.RowHotBorder;
      RowHotText := LSource.RowHotText;
      RowSelected := LSource.RowSelected;
      ScrollBar := LSource.ScrollBar;
      ScrollBarHot := LSource.ScrollBarHot;
      Text := LSource.Text;
      TextDisabled := LSource.TextDisabled;
      TreeLine := LSource.TreeLine;
    finally
      EndUpdateColors;
    end;
  end
  else
    inherited Assign(ASource);
end;

procedure TSkiaTreeColors.BeginUpdateColors;
begin
  Inc(FUpdating);
end;

procedure TSkiaTreeColors.EndUpdateColors;
begin
  if FUpdating > 0 then
    Dec(FUpdating);
  if FUpdating = 0 then
    Changed;
end;

procedure TSkiaTreeColors.Changed;
begin
  if (FUpdating = 0) and (FOwner <> nil) then
  begin
    // Switching to "custom" only happens when the user edits a color, never
    // while a built-in preset is being applied.
    if (not FPresetting) and (FOwner.Theme <> sttCustom) then
      FOwner.Theme := sttCustom;
    FOwner.VisualChanged;
  end;
end;

procedure TSkiaTreeColors.SetColor(var AField: TAlphaColor; const AValue: TAlphaColor);
begin
  if AField <> AValue then
  begin
    AField := AValue;
    Changed;
  end;
end;

procedure TSkiaTreeColors.SetAccent(const AValue: TAlphaColor);
begin
  SetColor(FAccent, AValue);
end;

procedure TSkiaTreeColors.SetArrowColor(const AValue: TAlphaColor);
begin
  SetColor(FArrowColor, AValue);
end;

procedure TSkiaTreeColors.SetArrowExpandedColor(const AValue: TAlphaColor);
begin
  SetColor(FArrowExpandedColor, AValue);
end;

procedure TSkiaTreeColors.SetArrowHotColor(const AValue: TAlphaColor);
begin
  SetColor(FArrowHotColor, AValue);
end;

procedure TSkiaTreeColors.SetBackground(const AValue: TAlphaColor);
begin
  SetColor(FBackground, AValue);
end;

procedure TSkiaTreeColors.SetCellHotBackground(const AValue: TAlphaColor);
begin
  SetColor(FCellHotBackground, AValue);
end;

procedure TSkiaTreeColors.SetCellHotBorder(const AValue: TAlphaColor);
begin
  SetColor(FCellHotBorder, AValue);
end;

procedure TSkiaTreeColors.SetCellHotText(const AValue: TAlphaColor);
begin
  SetColor(FCellHotText, AValue);
end;

procedure TSkiaTreeColors.SetCheckMark(const AValue: TAlphaColor);
begin
  SetColor(FCheckMark, AValue);
end;

procedure TSkiaTreeColors.SetFocusBorderColor(const AValue: TAlphaColor);
begin
  SetColor(FFocusBorderColor, AValue);
end;

procedure TSkiaTreeColors.SetFooterHotBackground(const AValue: TAlphaColor);
begin
  SetColor(FFooterHotBackground, AValue);
end;

procedure TSkiaTreeColors.SetFooterHotBorder(const AValue: TAlphaColor);
begin
  SetColor(FFooterHotBorder, AValue);
end;

procedure TSkiaTreeColors.SetFooterHotText(const AValue: TAlphaColor);
begin
  SetColor(FFooterHotText, AValue);
end;

procedure TSkiaTreeColors.SetGridLine(const AValue: TAlphaColor);
begin
  SetColor(FGridLine, AValue);
end;

procedure TSkiaTreeColors.SetHeaderBackground(const AValue: TAlphaColor);
begin
  SetColor(FHeaderBackground, AValue);
end;

procedure TSkiaTreeColors.SetHeaderBorder(const AValue: TAlphaColor);
begin
  SetColor(FHeaderBorder, AValue);
end;

procedure TSkiaTreeColors.SetHeaderHot(const AValue: TAlphaColor);
begin
  SetColor(FHeaderHot, AValue);
end;

procedure TSkiaTreeColors.SetHeaderHotBackground(const AValue: TAlphaColor);
begin
  SetColor(FHeaderHotBackground, AValue);
end;

procedure TSkiaTreeColors.SetHeaderHotBorder(const AValue: TAlphaColor);
begin
  SetColor(FHeaderHotBorder, AValue);
end;

procedure TSkiaTreeColors.SetHeaderHotText(const AValue: TAlphaColor);
begin
  SetColor(FHeaderHotText, AValue);
end;

procedure TSkiaTreeColors.SetHeaderText(const AValue: TAlphaColor);
begin
  SetColor(FHeaderText, AValue);
end;

procedure TSkiaTreeColors.SetHintBackground(const AValue: TAlphaColor);
begin
  SetColor(FHintBackground, AValue);
end;

procedure TSkiaTreeColors.SetHintBorder(const AValue: TAlphaColor);
begin
  SetColor(FHintBorder, AValue);
end;

procedure TSkiaTreeColors.SetHintText(const AValue: TAlphaColor);
begin
  SetColor(FHintText, AValue);
end;

procedure TSkiaTreeColors.SetHotTrackColor(const AValue: TAlphaColor);
begin
  SetColor(FHotTrackColor, AValue);
end;

procedure TSkiaTreeColors.SetRow(const AValue: TAlphaColor);
begin
  SetColor(FRow, AValue);
end;

procedure TSkiaTreeColors.SetRowAlternate(const AValue: TAlphaColor);
begin
  SetColor(FRowAlternate, AValue);
end;

procedure TSkiaTreeColors.SetRowHot(const AValue: TAlphaColor);
begin
  SetColor(FRowHot, AValue);
end;

procedure TSkiaTreeColors.SetRowHotBackground(const AValue: TAlphaColor);
begin
  SetColor(FRowHotBackground, AValue);
end;

procedure TSkiaTreeColors.SetRowHotBorder(const AValue: TAlphaColor);
begin
  SetColor(FRowHotBorder, AValue);
end;

procedure TSkiaTreeColors.SetRowHotText(const AValue: TAlphaColor);
begin
  SetColor(FRowHotText, AValue);
end;

procedure TSkiaTreeColors.SetRowSelected(const AValue: TAlphaColor);
begin
  SetColor(FRowSelected, AValue);
end;

procedure TSkiaTreeColors.SetScrollBar(const AValue: TAlphaColor);
begin
  SetColor(FScrollBar, AValue);
end;

procedure TSkiaTreeColors.SetScrollBarHot(const AValue: TAlphaColor);
begin
  SetColor(FScrollBarHot, AValue);
end;

procedure TSkiaTreeColors.SetText(const AValue: TAlphaColor);
begin
  SetColor(FText, AValue);
end;

procedure TSkiaTreeColors.SetTextDisabled(const AValue: TAlphaColor);
begin
  SetColor(FTextDisabled, AValue);
end;

procedure TSkiaTreeColors.SetTreeLine(const AValue: TAlphaColor);
begin
  SetColor(FTreeLine, AValue);
end;
{ -------------------------------------------------------------------------- }
{ TSkiaTreeEffectsOptions                                                      }
{ -------------------------------------------------------------------------- }

constructor TSkiaTreeEffectsOptions.Create(AOwner: TSkiaVirtualTree);
begin
  inherited Create;
  FOwner := AOwner;
  FScrollMode := smSmooth;
  FClearEffect := cePixelSandFall;
  FDeleteEffect := deDustDisintegrate;
  FAddNodeEffect := aePopScale;
  FExpandEffect := eeSmoothSlide;
  FAnimDuration := 0.30;
  FParticleSize := 2;
  FParticleGravity := 2400;
  FParticleMaxCount := 10000;
  FParticleRotation := True;
end;

procedure TSkiaTreeEffectsOptions.Assign(ASource: TPersistent);
var
  LSource: TSkiaTreeEffectsOptions;
begin
  if ASource is TSkiaTreeEffectsOptions then
  begin
    LSource := TSkiaTreeEffectsOptions(ASource);
    AddNodeEffect := LSource.AddNodeEffect;
    AnimDuration := LSource.AnimDuration;
    ClearEffect := LSource.ClearEffect;
    DeleteEffect := LSource.DeleteEffect;
    ExpandEffect := LSource.ExpandEffect;
    ParticleGravity := LSource.ParticleGravity;
    ParticleMaxCount := LSource.ParticleMaxCount;
    ParticleRotation := LSource.ParticleRotation;
    ParticleSize := LSource.ParticleSize;
    ScrollMode := LSource.ScrollMode;
  end
  else
    inherited Assign(ASource);
end;

procedure TSkiaTreeEffectsOptions.Changed;
begin
  if FOwner <> nil then
    FOwner.VisualChanged;
end;

procedure TSkiaTreeEffectsOptions.SetAddNodeEffect(const AValue: TSkiaTreeAddNodeEffect);
begin
  if FAddNodeEffect <> AValue then
  begin
    FAddNodeEffect := AValue;
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetAnimDuration(const AValue: Single);
begin
  if not SameValue(FAnimDuration, AValue) then
  begin
    FAnimDuration := EnsureRange(AValue, 0.02, 4.0);
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetClearEffect(const AValue: TSkiaTreeClearEffect);
begin
  if FClearEffect <> AValue then
  begin
    FClearEffect := AValue;
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetDeleteEffect(const AValue: TSkiaTreeDeleteEffect);
begin
  if FDeleteEffect <> AValue then
  begin
    FDeleteEffect := AValue;
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetExpandEffect(const AValue: TSkiaTreeExpandEffect);
begin
  if FExpandEffect <> AValue then
  begin
    FExpandEffect := AValue;
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetParticleGravity(const AValue: Single);
begin
  if not SameValue(FParticleGravity, AValue) then
  begin
    FParticleGravity := EnsureRange(AValue, 0, 20000);
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetParticleMaxCount(const AValue: Integer);
begin
  if FParticleMaxCount <> AValue then
  begin
    FParticleMaxCount := EnsureRange(AValue, 100, SKTREE_MAX_PARTICLES);
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetParticleRotation(const AValue: Boolean);
begin
  if FParticleRotation <> AValue then
  begin
    FParticleRotation := AValue;
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetParticleSize(const AValue: Integer);
begin
  if FParticleSize <> AValue then
  begin
    FParticleSize := EnsureRange(AValue, 1, 8);
    Changed;
  end;
end;

procedure TSkiaTreeEffectsOptions.SetScrollMode(const AValue: TSkiaTreeScrollMode);
begin
  if FScrollMode <> AValue then
  begin
    FScrollMode := AValue;
    if FOwner <> nil then
      FOwner.VisualChanged;
  end;
end;
{ -------------------------------------------------------------------------- }
{ TSkiaTreeColumn                                                              }
{ -------------------------------------------------------------------------- }

constructor TSkiaTreeColumn.Create(ACollection: TCollection);
begin
  inherited Create(ACollection);
  FText := '';
  FWidth := 120;
  FMinWidth := 24;
  FMaxWidth := 4000;
  FAlignment := taLeftJustify;
  FOptions := [coVisible, coDraggable, coResizable, coShowDropMark, coAllowSort];
  FImageIndex := -1;
  FSortDirection := sdNone;
  FCellType := sctText;
  FMaxRating := 5;
  FShowProgressText := True;
  FToolbarItems := nil;
end;

procedure TSkiaTreeColumn.Assign(ASource: TPersistent);
var
  LSource: TSkiaTreeColumn;
begin
  if ASource is TSkiaTreeColumn then
  begin
    LSource := TSkiaTreeColumn(ASource);
    Text := LSource.Text;
    Width := LSource.Width;
    MinWidth := LSource.MinWidth;
    MaxWidth := LSource.MaxWidth;
    Alignment := LSource.Alignment;
    Options := LSource.Options;
    ImageIndex := LSource.ImageIndex;
    SortDirection := LSource.SortDirection;
    CellType := LSource.CellType;
    MaxRating := LSource.MaxRating;
    ShowProgressText := LSource.ShowProgressText;
    SetToolbarItems(LSource.FToolbarItems);
  end
  else
    inherited Assign(ASource);
end;
{ Mirrors the coXXX cell-type flags in Options. When exactly one of them }
{ is set the column renders as that cell type even if CellType still    }
{ says sctText; with none set CellType itself decides.                   }
function TSkiaTreeColumn.EffectiveCellType: TSkCellType;
begin
  Result := FCellType;
  if Result <> sctText then
    Exit;
  if coDropDown in FOptions then
    Result := sctDropDown
  else if coRating in FOptions then
    Result := sctRating
  else if coProgress in FOptions then
    Result := sctProgress
  else if coSparkline in FOptions then
    Result := sctSparkline
  else if coToolbar in FOptions then
    Result := sctToolbar;
end;
{ Copies (Caption, ID) pairs into the toolbar item array. The array must  }
{ have an even number of entries: caption, ID, caption, ID, ...          }
procedure TSkiaTreeColumn.SetToolbar(const ACaptionsAndIDs: array of string);
var
  I: Integer;
begin
  SetLength(FToolbarItems, Length(ACaptionsAndIDs) div 2);
  for I := 0 to High(FToolbarItems) do
  begin
    FToolbarItems[I].Caption := ACaptionsAndIDs[I * 2];
    FToolbarItems[I].ID := ACaptionsAndIDs[I * 2 + 1];
  end;
  Changed(False);
end;

procedure TSkiaTreeColumn.SetToolbarItems(const AValue: TArray<TSkCellToolbarItem>);
begin
  FToolbarItems := Copy(AValue);
  Changed(False);
end;

procedure TSkiaTreeColumn.SetCellType(const AValue: TSkCellType);
const
  // Clear every cell flag first, then set the one matching the new type so
  // Options and CellType can never disagree.
  CCellFlags: array[TSkCellType] of TSkColumnOptions = ([],                     // sctText
    [coDropDown],           // sctDropDown
    [coRating],             // sctRating
    [coProgress],           // sctProgress
    [coSparkline],          // sctSparkline
    [coToolbar]);           // sctToolbar
begin
  if FCellType <> AValue then
  begin
    FCellType := AValue;
    FOptions := (FOptions - [coDropDown, coRating, coProgress, coSparkline, coToolbar]) + CCellFlags[AValue];
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetMaxRating(const AValue: Integer);
begin
  if FMaxRating <> AValue then
  begin
    FMaxRating := EnsureRange(AValue, 1, 10);
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetShowProgressText(const AValue: Boolean);
begin
  if FShowProgressText <> AValue then
  begin
    FShowProgressText := AValue;
    Changed(False);
  end;
end;

function TSkiaTreeColumn.GetDisplayName: string;
begin
  if FText = '' then
    Result := inherited GetDisplayName
  else
    Result := FText;
end;

procedure TSkiaTreeColumn.Changed(AllItems: Boolean);
begin
  inherited Changed(AllItems);
  if Tree <> nil then
    Tree.VisualChanged;
end;

function TSkiaTreeColumn.GetTree: TSkiaVirtualTree;
begin
  if (Collection <> nil) and (Collection is TSkiaTreeColumns) then
    Result := TSkiaTreeColumns(Collection).FOwner
  else
    Result := nil;
end;

procedure TSkiaTreeColumn.SetAlignment(const AValue: TAlignment);
begin
  if FAlignment <> AValue then
  begin
    FAlignment := AValue;
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetImageIndex(const AValue: Integer);
begin
  if FImageIndex <> AValue then
  begin
    FImageIndex := AValue;
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetMaxWidth(const AValue: Single);
begin
  if not SameValue(FMaxWidth, AValue) then
  begin
    FMaxWidth := AValue;
    if FMaxWidth < FMinWidth + 8 then
      FMaxWidth := FMinWidth + 8;
    if FWidth > FMaxWidth then
      Width := FMaxWidth;
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetMinWidth(const AValue: Single);
begin
  if not SameValue(FMinWidth, AValue) then
  begin
    FMinWidth := EnsureRange(AValue, 12, FMaxWidth - 8);
    if FWidth < FMinWidth then
      Width := FMinWidth;
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetOptions(const AValue: TSkColumnOptions);
var
  LValue: TSkColumnOptions;
begin
  LValue := AValue;
  // Keep at most one cell-type flag; the last one in declaration order wins.
  if (coDropDown in LValue) and (LValue * [coRating, coProgress, coSparkline, coToolbar] <> []) then
    Exclude(LValue, coDropDown);
  if (coRating in LValue) and (LValue * [coProgress, coSparkline, coToolbar] <> []) then
    Exclude(LValue, coRating);
  if (coProgress in LValue) and (LValue * [coSparkline, coToolbar] <> []) then
    Exclude(LValue, coProgress);
  if (coSparkline in LValue) and (coToolbar in LValue) then
    Exclude(LValue, coSparkline);
  // Options is the source of truth for the cell type so the Object Inspector
  // and runtime code agree.
  if coDropDown in LValue then
    FCellType := sctDropDown
  else if coRating in LValue then
    FCellType := sctRating
  else if coProgress in LValue then
    FCellType := sctProgress
  else if coSparkline in LValue then
    FCellType := sctSparkline
  else if coToolbar in LValue then
    FCellType := sctToolbar
  else
    FCellType := sctText;
  if FOptions <> LValue then
  begin
    FOptions := LValue;
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetSortDirection(const AValue: TSortDirection);
begin
  if FSortDirection <> AValue then
  begin
    FSortDirection := AValue;
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetText(const AValue: string);
begin
  if FText <> AValue then
  begin
    FText := AValue;
    Changed(False);
  end;
end;

procedure TSkiaTreeColumn.SetWidth(const AValue: Single);
begin
  if not SameValue(FWidth, AValue) then
  begin
    FWidth := EnsureRange(AValue, FMinWidth, FMaxWidth);
    Changed(False);
  end;
end;
{ -------------------------------------------------------------------------- }
{ TSkiaTreeColumns                                                             }
{ -------------------------------------------------------------------------- }

constructor TSkiaTreeColumns.Create(AOwner: TSkiaVirtualTree);
begin
  inherited Create(TSkiaTreeColumn);
  FOwner := AOwner;
end;

function TSkiaTreeColumns.GetOwner: TPersistent;
begin
  Result := FOwner;
end;

procedure TSkiaTreeColumns.Update(AItem: TCollectionItem);
begin
  inherited Update(AItem);
  if FOwner <> nil then
    FOwner.VisualChanged;
end;

function TSkiaTreeColumns.Add: TSkiaTreeColumn;
begin
  Result := inherited Add as TSkiaTreeColumn;
end;

function TSkiaTreeColumns.Insert(AIndex: Integer): TSkiaTreeColumn;
begin
  Result := inherited Insert(AIndex) as TSkiaTreeColumn;
end;

function TSkiaTreeColumns.GetColumn(AIndex: Integer): TSkiaTreeColumn;
begin
  Result := inherited GetItem(AIndex) as TSkiaTreeColumn;
end;

procedure TSkiaTreeColumns.SetColumn(AIndex: Integer; const AValue: TSkiaTreeColumn);
begin
  inherited SetItem(AIndex, AValue);
end;
{ X position of the left edge of the given (visible) column, relative to the }
{ content origin (0 = left edge of the first visible column).                  }
function TSkiaTreeColumns.LeftOfColumn(const AIndex: Integer): Single;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Count - 1 do
  begin
    if I = AIndex then
      Break;
    if coVisible in Items[I].Options then
      Result := Result + Items[I].Width;
  end;
end;
{ Returns the index of the visible column occupying AX (content coords) }
{ together with its left edge, or -1 when the position is unoccupied.    }
function TSkiaTreeColumns.ColumnAtX(const AX: Single; out AColumnLeft: Single): Integer;
var
  I: Integer;
  LX, LRight: Single;
begin
  Result := -1;
  AColumnLeft := 0;
  LX := 0;
  for I := 0 to Count - 1 do
  begin
    if not (coVisible in Items[I].Options) then
      Continue;
    LRight := LX + Items[I].Width;
    if (AX >= LX) and (AX < LRight) then
    begin
      Result := I;
      AColumnLeft := LX;
      Break;
    end;
    LX := LRight;
  end;
end;

function TSkiaTreeColumns.TotalWidth: Single;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Count - 1 do
    if coVisible in Items[I].Options then
      Result := Result + Items[I].Width;
end;

function TSkiaTreeColumns.VisibleCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Count - 1 do
    if coVisible in Items[I].Options then
      Inc(Result);
end;
{ -------------------------------------------------------------------------- }
{ TSkiaVirtualTree - life cycle, threading, themes, fonts                       }
{ -------------------------------------------------------------------------- }

constructor TSkiaVirtualTree.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  // The control must be interactive: keyboard input, mouse wheel and mouse
  // events should work without any focus tricks on the hosting form.
  CanFocus := True;
  {$IFDEF SKVT_FMX}
  HitTest := True;
  {$ENDIF}
  // The worker thread repaints everything every frame - do not keep the
  // raster cache alive between paints.
  DrawCacheKind := TSkDrawCacheKind.Never;

  // Defaults
  FDefaultNodeHeight := SKTREE_DEFAULT_NODE_HEIGHT;
  FHeaderHeight := SKTREE_HEADER_HEIGHT;
  FHeaderVisible := True;
  FAutoSort := True;
  FMainColumn := 0;
  FMultiSelect := False;
  FReadOnly := False;
  FShowTreeLines := True;
  FTreeLineStyle := tlsSolid;
  FTreeLineWidth := 1;
  FIndentWidth := SKTREE_INDENT;
  FSelectionBorderRadius := SKTREE_ROW_RADIUS;
  FArrowSize := SKTREE_TOGGLE_SIZE;
  FShowGridLines := True;
  FShowScrollBars := True;
  FShowIcons := True;
  FAllowKeyDelete := True;
  FFontName := '';
  FFontSize := 12;
  FTheme := sttDark;
  FDrawOpacity := 1;
  FHeaderHotIndex := -1;
  FHeaderPressedIndex := -1;
  FHeaderResizeIndex := -1;
  FHeaderDragIndex := -1;
  FHeaderInsertIndex := -1;
  FHotColumn := -1;
  // Footer / filter / hot tracking defaults
  FShowFooter := False;
  FFooterHeight := 26;
  FFixedColumns := 0;
  FFilterText := '';
  FFilterMode := fmHideNonMatching;
  FHotTrack := True;
  // Default hot configuration: borders and fonts light up, backgrounds stay
  // untouched so the hovered text remains fully readable.
  FHotTrackParts := [htpCellBorder, htpCellFont, htpHeaderBorder, htpHeaderFont,
    htpFooterBorder, htpFooterFont, htpExpander, htpCheck];
  // Custom hint defaults: truncated cells, headers and tick captions get a
  // slide-in panel after a short hover dwell.
  FHintOptions := [hoShowHints, hoTruncatedOnly, hoHeaderHints, hoTrackTicks];
  FHintEffect := aeSlideIn;
  FHintDelay := 0.45;
  FHintAnimDuration := 0.18;
  FHintMaxWidth := 340;
  FHint.Target := htNone;
  FHint.Node := nil;
  FHint.Column := -1;
  FHint.Anchor := PointF(0, 0);
  FHint.Text := '';
  FHint.BorderColor := 0;
  FHint.StartStamp := 0;
  FHint.RevealStamp := -1;
  FHint.Shown := False;
  FHotColumnIndex := -1;
  FHotInToggle := False;
  FHotInCheck := False;
  FHotHeaderIndex := -1;
  FHotFooter := False;
  FHotFooterColumn := -1;
  FHotResizeIndex := -1;
  FHotScrollbar := bkNone;
  FMenuVisible := False;
  FMenuHotIndex := -1;
  // Cell-type state
  FComboVisible := False;
  FComboNode := nil;
  FComboColumn := -1;
  FComboItems := TStringList.Create;
  FComboHotIndex := -1;
  FComboWasCaptured := False;
  FHotCellPartIndex := -1;
  // Context popup state: no right click seen yet.
  FContextNode := nil;
  FContextColumn := -1;
  FLastMousePos := PointF(-10000, -10000);
  FLastClickNode := nil;
  FLastClickColumn := -1;

  // Threading state
  FTreeLock := TCriticalSection.Create;
  FWakeEvent := TEvent.Create(nil, False, False, '');
  FNeedsRepaint := True;
  FFollowupFrames := 0;
  FRenderParked := False;
  FShuttingDown := False;
  TargetFPS := SKTREE_TARGET_FPS;

  // Cached Skia objects (one paint per fill/stroke/image is reused every frame)
  FPaintFill := TSkPaint.Create;
  FPaintFill.AntiAlias := True;
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintStroke := TSkPaint.Create;
  FPaintStroke.AntiAlias := True;
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeCap := TSkStrokeCap.Round;
  FPaintStroke.StrokeWidth := 1.6;
  FPaintImage := TSkPaint.Create;
  EnsureFonts;

  // Lists and collections
  FVisibleNodes := TList<PVirtualNode>.Create;
  FVisibleY := TList<Single>.Create;
  FVisibleLevels := TList<Integer>.Create;
  FSelectedList := TList<PVirtualNode>.Create;
  FParticles := TList<TSkiaTreeParticle>.Create;
  FOverlayAnims := TList<TSkiaTreeOverlayAnim>.Create;
  FTrackTicks := TList<TSkTrackTick>.Create;
  FMarkerFan := 0;
  FMarkerFanTarget := 0;
  FHotTrackTickIndex := -1;
  FColumns := TSkiaTreeColumns.Create(Self);
  FColors := TSkiaTreeColors.Create(Self);
  FEffects := TSkiaTreeEffectsOptions.Create(Self);
  FHeaderFont := TFont.Create;
  {$IFDEF SKVT_FMX}
  FHeaderFont.Family := '';
  {$ELSE}
  FHeaderFont.Name := '';
  {$ENDIF}
  FHeaderFont.Size := 0; // 0 = follow the tree font in AllocateFonts
  {$IFDEF SKVT_FMX}
  FHeaderFont.OnChanged := HeaderFontChanged;
  {$ELSE}
  FHeaderFont.OnChange := HeaderFontChanged;
  {$ENDIF}

  // Hidden root node owning all top level nodes
  FRoot := AllocateNode;
  FRoot.Index := -1;
  FRoot.NodeHeight := 0;
  FRoot.States := [vsExpanded, vsVisible];
  RebuildVisibleCache; // initializes FVisibleY + the total sentinel

  // SetBounds last: FMX dispatches Resize synchronously, and Resize relies
  // on FColumns / FVisibleY being alive.
  SetBounds(0, 0, 320, 240);
  Active := True;
end;

destructor TSkiaVirtualTree.Destroy;
begin
  // From here on the worker must neither paint nor wake up again; the base
  // destructor stops the thread after inherited runs.
  FShuttingDown := True;
  if FWakeEvent <> nil then
    FWakeEvent.SetEvent;
  if FTreeLock <> nil then
    FTreeLock.Enter;
  try
    ClearAnimations;
    if FEditor <> nil then
    begin
      FEditor.Visible := False;
      FEditor.Free;
      FEditor := nil;
    end;
    // Free the node tree FIRST: OnFreeNode handlers may still access columns
    // and other sub-objects, which are released afterwards.
    if FRoot <> nil then
      FreeSubtree(FRoot);
  finally
    if FTreeLock <> nil then
      FTreeLock.Leave;
  end;
  FreeAndNil(FParticles);
  FreeAndNil(FOverlayAnims);
  FreeAndNil(FTrackTicks);
  FreeAndNil(FComboItems);
  FreeAndNil(FHeaderFont);
  FreeAndNil(FColumns);
  FreeAndNil(FColors);
  FreeAndNil(FEffects);
  FreeAndNil(FSelectedList);
  FreeAndNil(FVisibleNodes);
  FreeAndNil(FVisibleY);
  FreeAndNil(FVisibleLevels);
  inherited Destroy;
  // The worker is gone now; the wake event and the lock can be released.
  FreeAndNil(FWakeEvent);
  FreeAndNil(FTreeLock);
end;

procedure TSkiaVirtualTree.Loaded;
begin
  inherited Loaded;
  // Everything streaming rebuilt is already on screen; make sure a first
  // frame is rendered, then the worker parks itself again.
  VisualChanged;
end;
{ -------------------------------------------------------------------------- }
{ Threading / invalidation plumbing                                          }
{ -------------------------------------------------------------------------- }

{ Any state change ends here. Marks a frame as required and wakes the }
{ worker thread (the wake also restores Active while batching). Every }
{ change is also user activity, so the adaptive frame-rate controller }
{ stays in the ActiveTargetFPS band while anything happens on screen.  }
procedure TSkiaVirtualTree.VisualChanged;
begin
  if (csDestroying in ComponentState) or FShuttingDown then
    Exit;
  FNeedsRepaint := True;
  // A state change owes extra render cycles after the current one so the
  // UI thread composites the snapshot the base class publishes only after
  // RenderEffect returns.
  FFollowupFrames := 2;
  NotifyActivity;
  if FUpdateCount = 0 then
    RequestRender
  else
  begin
    // Batched changes keep the worker awake until EndUpdate runs; the event
    // alone is enough there, EndUpdate issues the full repaint request.
    FWakeEvent.SetEvent;
  end;
end;
{ Ensures the base worker thread is running, marks a frame as required }
{ and wakes a parked worker. Safe from any thread (wakes nothing while }
{ the component is going away).                                         }
procedure TSkiaVirtualTree.RequestRender;
begin
  if (csDestroying in ComponentState) or FShuttingDown then
    Exit;
  FNeedsRepaint := True;
  // A state change owes extra render cycles after the current one so the
  // UI thread composites the snapshot the base class publishes only after
  // RenderEffect returns.
  FFollowupFrames := 2;
  if not Active then
    Active := True;
  if FWakeEvent <> nil then
    FWakeEvent.SetEvent;
  // A state change must reach the screen without waiting for the next mouse
  // move: ask the UI thread to composite the snapshot the worker is about to
  // produce. Queued while the caller is a worker thread, direct otherwise.
  QueueRedraw;
end;

{ Composite request for the UI thread. TThread.Queue is safe from the main
  thread as well, but calling Redraw directly avoids one message-loop hop
  and guarantees the refresh happens inside the current UI operation. Under
  FMX the additional InvalidateRect(LocalRect) makes the platform composite
  the region even when Redraw alone would be swallowed by a coalescing paint
  message, so changes like Clear Bookmarks appear without any mouse move.
  The VCL has no InvalidateRect(LocalRect) on TControl, so it invalidates
  the whole control instead. }
procedure TSkiaVirtualTree.QueueRedraw;
begin
  if (csDestroying in ComponentState) or FShuttingDown then
    Exit;
  if TThread.CurrentThread.ThreadID = MainThreadID then
  begin
    if not (csDestroying in ComponentState) then
    begin
      Redraw;
      {$IFDEF SKVT_FMX}
      InvalidateRect(LocalRect);
      {$ELSE}
      Invalidate;
      {$ENDIF}
    end
  end
  else
    TThread.Queue(nil,
      procedure
      begin
        if (not (csDestroying in ComponentState)) and (not FShuttingDown) then
        begin
          Redraw;
          {$IFDEF SKVT_FMX}
          InvalidateRect(LocalRect);
          {$ELSE}
          Invalidate;
          {$ENDIF}
        end
      end);
end;

{ Queued on the main thread by RenderEffect once a frame finished with }
{ nothing left to animate: the base thread is paused which drops the  }
{ CPU usage to zero while the tree stays on screen.                   }
procedure TSkiaVirtualTree.ScheduleSleep;
begin
  if (csDestroying in ComponentState) or FShuttingDown or FSleepPending then
    Exit;
  FSleepPending := True;
  TThread.ForceQueue(nil,
    procedure
    begin
      FSleepPending := False;
      if (csDestroying in ComponentState) or FShuttingDown then
        Exit;
      if (not FNeedsRepaint) and (not AnimationsActive) then
        Active := False;
    end);
end;

{ Base hook: runs on the worker thread once per frame while awake. }
procedure TSkiaVirtualTree.UpdateLogic(const DeltaTime: Double);
begin
  if FShuttingDown then
    Exit;
  FTreeLock.Enter;
  try
    FAnimClock := FAnimClock + DeltaTime;
    StepAnimations(DeltaTime);
  finally
    FTreeLock.Leave;
  end;
end;

{ Base hook: runs on the worker thread. Paints one frame of the tree and }
{ hands the finished back buffer to the UI thread for compositing. The base }
{ class publishes a painted frame as the current snapshot only after this }
{ method returns, so the composite request for a frame belongs to a later }
{ pass: while follow-up cycles are owed after a state change the loop keeps }
{ running, and only when the painted frame is complete, no follow-up cycle }
{ is owed, no animation is running and no further frame was requested does }
{ the worker park on FWakeEvent; that wait is the 0% idle state. The event }
{ is auto-reset, so a RequestRender arriving during the wait releases }
{ exactly one loop pass. }
procedure TSkiaVirtualTree.RenderEffect(const ACanvas: ISkCanvas; const ADest: TRectF; const ATime: Double);
begin
  if FShuttingDown then
    Exit;

  FTreeLock.Enter;
  try
    // Clear the flag before the paint: a VisualChanged raised by any callback
    // while PaintTree runs re-marks the frame as pending, so the worker does
    // not park over a state change that arrived mid-paint.
    FNeedsRepaint := False;
    PaintTree(ACanvas, ADest);
  finally
    FTreeLock.Leave;
  end;

  // A state change still owes render cycles: the snapshot painted above is
  // published by the base class only after this method returns, so the UI
  // thread needs a composite request from a later pass to blit it. Spend one
  // owed cycle per pass and keep the render loop awake.
  if FFollowupFrames > 0 then
  begin
    Dec(FFollowupFrames);
    QueueRedraw;
    Exit;
  end;

  // An animation is still running or another frame was requested mid-paint:
  // composite the published snapshot and take another pass instead of parking.
  if FNeedsRepaint or AnimationsActive then
  begin
    QueueRedraw;
    Exit;
  end;

  // Everything has settled: hand the last published frame to the UI thread
  // and park. A VisualChanged/RequestRender that ran during or after the
  // paint sees FNeedsRepaint = True (it re-sets the flag before waking), so
  // the wait is skipped and the fresh state is painted in the next pass.
  if (not FNeedsRepaint) and (FFollowupFrames = 0) and (not AnimationsActive) and (not FShuttingDown) then
  begin
    QueueRedraw;
    FWakeEvent.WaitFor(INFINITE);
    // The wake promised a frame; make sure the pass that follows paints even
    // if the requester only set the event without touching FNeedsRepaint.
    FNeedsRepaint := True;
  end;
end;


{ -------------------------------------------------------------------------- }
{ Theme                                                                      }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.ApplyThemePreset(ATheme: TSkiaTreeTheme);
begin
  FColors.BeginUpdateColors;
  FColors.FPresetting := True;
  try
    if ATheme = sttLight then
    begin
      FColors.Accent := $FF2F6BFF;
      FColors.ArrowColor := $FF6C7482;
      FColors.ArrowExpandedColor := $FF20242E;
      FColors.ArrowHotColor := $FF2F6BFF;
      FColors.Background := $FFF6F7FA;
      FColors.CellHotBackground := $1A2F6BFF;
      FColors.CellHotBorder := $802F6BFF;
      FColors.CellHotText := $FF1B4FD8;
      FColors.CheckMark := $FF2F6BFF;
      FColors.FocusBorderColor := $FF2F6BFF;
      FColors.FooterHotBackground := $142F6BFF;
      FColors.FooterHotBorder := $662F6BFF;
      FColors.FooterHotText := $FF1B4FD8;
      FColors.GridLine := $FFE3E6EC;
      FColors.HeaderBackground := $FFECEEF3;
      FColors.HeaderBorder := $FFD6DAE3;
      FColors.HeaderHot := $FFE2E6EF;
      FColors.HeaderHotBackground := $142F6BFF;
      FColors.HeaderHotBorder := $662F6BFF;
      FColors.HeaderHotText := $FF1B4FD8;
      FColors.HeaderText := $FF3A4152;
      FColors.HintBackground := $FFFFFFFF;
      FColors.HintBorder := 0;
      FColors.HintText := $FF20242E;
      FColors.HotTrackColor := $662F6BFF;
      FColors.Row := $FFFFFFFF;
      FColors.RowAlternate := $FFEFF1F6;
      FColors.RowHot := $FFE9EDF5;
      FColors.RowHotBackground := $142F6BFF;
      FColors.RowHotBorder := $662F6BFF;
      FColors.RowHotText := $FF1B4FD8;
      FColors.RowSelected := $FFD6E2FA;
      FColors.ScrollBar := $FF9CA3AF;
      FColors.ScrollBarHot := $FF6C7482;
      FColors.Text := $FF20242E;
      FColors.TextDisabled := $FF9AA0AC;
      FColors.TreeLine := $FFC9CFDC;
    end
    else
    begin
      // Dark theme (default)
      FColors.Accent := $FF5B8CFF;
      FColors.ArrowColor := $FF9CA3B4;
      FColors.ArrowExpandedColor := $FFD8DAE3;
      FColors.ArrowHotColor := $FF5B8CFF;
      FColors.Background := $FF17171F;
      FColors.CellHotBackground := $2600FFFF;
      FColors.CellHotBorder := $B300FFFF;
      FColors.CellHotText := $FF9FF7FF;
      FColors.CheckMark := $FF5B8CFF;
      FColors.FocusBorderColor := $FF5B8CFF;
      FColors.FooterHotBackground := $2600FFFF;
      FColors.FooterHotBorder := $8C00FFFF;
      FColors.FooterHotText := $FF9FF7FF;
      FColors.GridLine := $FF38384A;
      FColors.HeaderBackground := $FF121218;
      FColors.HeaderBorder := $FF33333F;
      FColors.HeaderHot := $FF262631;
      FColors.HeaderHotBackground := $2600FFFF;
      FColors.HeaderHotBorder := $8C00FFFF;
      FColors.HeaderHotText := $FF9FF7FF;
      FColors.HeaderText := $FFB9BCC9;
      FColors.HintBackground := $FF20202A;
      FColors.HintBorder := 0;
      FColors.HintText := $FFF2F4FF;
      FColors.HotTrackColor := $6600FFFF;
      FColors.Row := $FF1D1D27;
      FColors.RowAlternate := $FF21212C;
      FColors.RowHot := $FF292936;
      FColors.RowHotBackground := $3300FFFF;
      FColors.RowHotBorder := $8C00FFFF;
      FColors.RowHotText := $FF9FF7FF;
      FColors.RowSelected := $FF2E3A55;
      FColors.ScrollBar := $FF8A8A99;
      FColors.ScrollBarHot := $FFB0B0BC;
      FColors.Text := $FFD8DAE3;
      FColors.TextDisabled := $FF6B6E7B;
      FColors.TreeLine := $FF3A3A49;
    end;
  finally
    // EndUpdateColors fires a single Changed notification - it must still
    // see FPresetting = True so the theme is not switched to sttCustom.
    FColors.EndUpdateColors;
    FColors.FPresetting := False;
  end;
end;

procedure TSkiaVirtualTree.SetTheme(const AValue: TSkiaTreeTheme);
begin
  if FTheme <> AValue then
  begin
    FTheme := AValue;
    if AValue <> sttCustom then
      ApplyThemePreset(AValue)
    else
      VisualChanged;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Fonts                                                                      }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.AllocateFonts;
var
  LTypeface: ISkTypeface;
  LMetrics: TSkFontMetrics;
  LName: string;
  LSize: Single;
begin
  LTypeface := nil;
  if FFontName <> '' then
    LTypeface := TSkTypeface.MakeFromName(FFontName, SkFontStyleNormal);
  if LTypeface = nil then
    LTypeface := TSkTypeface.MakeDefault;

  FFont := TSkFont.Create(LTypeface, FFontSize);
  FFont.GetMetrics(LMetrics);
  FFontAscent := LMetrics.Ascent;      // negative value (Skia convention)
  FFontDescent := LMetrics.Descent;    // positive value
  FFontLineHeight := LMetrics.Descent - LMetrics.Ascent;

  // The published HeaderFont (TFont) overrides the plain tree font when the
  // user customized it; otherwise the header keeps using the tree font with
  // synthetic bold.
  if (FHeaderFont <> nil) and (FHeaderFont.Size > 0) then
    LSize := FHeaderFont.Size
  else
    LSize := FFontSize;
  {$IFDEF SKVT_FMX}
  if (FHeaderFont <> nil) and (FHeaderFont.Family <> '') then
    LName := FHeaderFont.Family
  else
    LName := FFontName;
  {$ELSE}
  if (FHeaderFont <> nil) and (FHeaderFont.Name <> '') then
    LName := FHeaderFont.Name
  else
    LName := FFontName;
  {$ENDIF}
  FSkHeaderFont := TSkFont.Create(TSkTypeface.MakeFromName(LName, SkFontStyleNormal), LSize);
  FSkHeaderFont.Embolden := True; // synthetic bold for header captions
  FSkHeaderFont.GetMetrics(LMetrics);
  FHeaderFontAscent := LMetrics.Ascent;
  FHeaderFontDescent := LMetrics.Descent;
  FHeaderFontLineHeight := LMetrics.Descent - LMetrics.Ascent;
end;

procedure TSkiaVirtualTree.EnsureFonts;
begin
  if FFont = nil then
    AllocateFonts;
end;

procedure TSkiaVirtualTree.SetFFontName(const AValue: string);
begin
  if FFontName <> AValue then
  begin
    FFontName := AValue;
    AllocateFonts;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetFFontSize(const AValue: Single);
begin
  if not SameValue(FFontSize, AValue) then
  begin
    FFontSize := EnsureRange(AValue, 6, 72);
    AllocateFonts;
    VisualChanged;
  end;
end;

function TSkiaVirtualTree.TextWidth(const AText: string): Single;
begin
  EnsureFonts;
  Result := FFont.MeasureText(AText);
end;
{ Monotonic QPC stamp helpers (double-click windows etc.). }
function TSkiaVirtualTree.NowStamp: Int64;
begin
  Result := TStopwatch.GetTimeStamp;
end;

function TSkiaVirtualTree.StampToSeconds(const AStamp: Int64): Double;
begin
  Result := AStamp / TStopwatch.Frequency;
end;

procedure TSkiaVirtualTree.HeaderFontChanged(Sender: TObject);
begin
  AllocateFonts;
  VisualChanged;
end;

procedure TSkiaVirtualTree.SetHeaderFont(const AValue: TFont);
begin
  if AValue <> nil then
  begin
    // Assign runs HeaderFontChanged (font rebuild + repaint request) through
    // OnChange; the direct VisualChanged keeps the repaint request on the
    // setter path itself, whatever the framework reports for equal values.
    FHeaderFont.Assign(AValue);
    VisualChanged;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Published property setters / getters                                        }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.SetColors(const AValue: TSkiaTreeColors);
begin
  if AValue <> nil then
    FColors.Assign(AValue);
end;

procedure TSkiaVirtualTree.SetColumns(const AValue: TSkiaTreeColumns);
begin
  if AValue <> nil then
    FColumns.Assign(AValue);
end;

procedure TSkiaVirtualTree.SetDefaultNodeHeight(const AValue: Single);
var
  LOldHeight: Single;
  LNode: PVirtualNode;
begin
  if not SameValue(FDefaultNodeHeight, AValue) then
  begin
    LOldHeight := FDefaultNodeHeight;
    FDefaultNodeHeight := EnsureRange(AValue, 12, 400);
    FTreeLock.Enter;
    try
      // Rows still carrying the previous default height follow the new value;
      // individually measured nodes (OnMeasureItem, NodeHeight[]) keep theirs.
      LNode := GetFirst;
      while LNode <> nil do
      begin
        if SameValue(LNode.NodeHeight, LOldHeight) then
          LNode.NodeHeight := FDefaultNodeHeight;
        LNode := GetNext(LNode);
      end;
      RebuildVisibleCache;
      ScrollTargetChanged;
    finally
      FTreeLock.Leave;
    end;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetEffects(const AValue: TSkiaTreeEffectsOptions);
begin
  if AValue <> nil then
    FEffects.Assign(AValue);
end;

procedure TSkiaVirtualTree.SetHeaderHeight(const AValue: Single);
begin
  if not SameValue(FHeaderHeight, AValue) then
  begin
    FTreeLock.Enter;
    try
      FHeaderHeight := EnsureRange(AValue, 16, 128);
      ScrollTargetChanged;
    finally
      FTreeLock.Leave;
    end;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHeaderVisible(const AValue: Boolean);
begin
  if FHeaderVisible <> AValue then
  begin
    FTreeLock.Enter;
    try
      FHeaderVisible := AValue;
      ScrollTargetChanged;
    finally
      FTreeLock.Leave;
    end;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetShowFooter(const AValue: Boolean);
begin
  if FShowFooter <> AValue then
  begin
    FTreeLock.Enter;
    try
      FShowFooter := AValue;
      ScrollTargetChanged;
    finally
      FTreeLock.Leave;
    end;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetFooterHeight(const AValue: Single);
begin
  if not SameValue(FFooterHeight, AValue) then
  begin
    FTreeLock.Enter;
    try
      FFooterHeight := EnsureRange(AValue, 16, 96);
      ScrollTargetChanged;
    finally
      FTreeLock.Leave;
    end;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHotTrack(const AValue: Boolean);
begin
  if FHotTrack <> AValue then
  begin
    FHotTrack := AValue;
    if not FHotTrack then
    begin
      // Hot highlighting is switched off: drop every hover flag so a
      // previously highlighted element does not stay frozen on screen.
      FHotColumnIndex := -1;
      FHotInToggle := False;
      FHotInCheck := False;
      FHotHeaderIndex := -1;
      FHotFooter := False;
      FHotFooterColumn := -1;
      FHotResizeIndex := -1;
    end;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHotTrackParts(const AValue: TSkHotTrackParts);
begin
  if FHotTrackParts <> AValue then
  begin
    FHotTrackParts := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHintOptions(const AValue: TSkHintOptions);
begin
  if FHintOptions <> AValue then
  begin
    FHintOptions := AValue;
    // Switching hints off must remove a panel that is already on screen.
    if not (hoShowHints in FHintOptions) then
      ResetHint;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHintEffect(const AValue: TSkiaTreeAddNodeEffect);
begin
  if FHintEffect <> AValue then
  begin
    FHintEffect := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHintDelay(const AValue: Single);
begin
  if not SameValue(FHintDelay, AValue) then
  begin
    FHintDelay := EnsureRange(AValue, 0, 5);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHintAnimDuration(const AValue: Single);
begin
  if not SameValue(FHintAnimDuration, AValue) then
  begin
    FHintAnimDuration := EnsureRange(AValue, 0.02, 4);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetHintMaxWidth(const AValue: Single);
begin
  if not SameValue(FHintMaxWidth, AValue) then
  begin
    FHintMaxWidth := EnsureRange(AValue, 60, 2000);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetFixedColumns(const AValue: Integer);
begin
  if FFixedColumns <> AValue then
  begin
    FTreeLock.Enter;
    try
      // Clamp to a sane range: never pin more columns than exist, and keep at
      // least one scrollable column when space is tight.
      FFixedColumns := EnsureRange(AValue, 0, Max(0, FColumns.Count - 1));
      ScrollTargetChanged;
    finally
      FTreeLock.Leave;
    end;
    VisualChanged;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Filtering                                                                   }
{ -------------------------------------------------------------------------- }

{ True when the node is hidden by the active filter. Filtered nodes keep   }
{ their state; only the visible cache skips them, so clearing the filter  }
{ instantly restores the previous view.                                     }
function TSkiaVirtualTree.GetFiltered(ANode: PVirtualNode): Boolean;
begin
  Result := (ANode <> nil) and (vsFiltered in ANode.States);
end;
{ Walks the whole tree, sets / clears vsFiltered and rebuilds the visible }
{ cache. A node is kept when it matches itself or when any descendant    }
{ matches, so branch headers with hits deeper inside stay visible.      }
procedure TSkiaVirtualTree.ApplyFilterInternal;
var
  LNode: PVirtualNode;
  LChildMatched: Boolean;

  function Matches(ANode: PVirtualNode): Boolean;
  var
    LInclude: Boolean;
  begin
    if FFilterText = '' then
      Exit(True);
    if Assigned(FOnFilterNode) then
    begin
      LInclude := False;
      // The handler must receive the active FilterText; passing the node's
      // own text would compare it against itself and never hide a row.
      FOnFilterNode(Self, ANode, FFilterText, LInclude);
      Exit(LInclude);
    end;
    // Default matcher: case-insensitive substring over the main column.
    Result := ContainsText(GetNodeText(ANode, FMainColumn), FFilterText);
  end;
  { Returns True when the subtree rooted at ANode contains any match.  }
  { vsFiltered is set on nodes that must be hidden afterwards.        }
  function MatchSubtree(ANode: PVirtualNode; out AChildMatched: Boolean): Boolean;
  var
    LChild: PVirtualNode;
    LChildMatched: Boolean;
    LSelfMatch, LAnyChild: Boolean;
  begin
    LSelfMatch := Matches(ANode);
    LAnyChild := False;
    LChild := ANode.FirstChild;
    while LChild <> nil do
    begin
      if MatchSubtree(LChild, LChildMatched) then
        LAnyChild := True;
      LChild := LChild.NextSibling;
    end;
    AChildMatched := LAnyChild;
    Result := LSelfMatch or LAnyChild;
    // vsFiltered folds the node away, but only in fmHideNonMatching mode with
    // an active filter text. fmHighlight keeps every row visible and relies
    // on vsMatched alone, so vsFiltered is always removed there.
    if (FFilterMode = fmHideNonMatching) and (FFilterText <> '') and (not Result) then
      Include(ANode.States, vsFiltered)
    else
      Exclude(ANode.States, vsFiltered);
    // vsMatched flags the rows that match themselves (branch headers kept
    // visible only because of deeper hits do not carry it); it drives the
    // match highlighting and the marker ticks in the scrollbar track.
    if LSelfMatch and (FFilterText <> '') then
      Include(ANode.States, vsMatched)
    else
      Exclude(ANode.States, vsMatched);
  end;

begin
  if FRoot = nil then
    Exit;
  FTreeLock.Enter;
  try
    LNode := FRoot.FirstChild;
    while LNode <> nil do
    begin
      MatchSubtree(LNode, LChildMatched);
      LNode := LNode.NextSibling;
    end;
    StructureChanged;
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.SetFilterText(const AValue: string);
begin
  if FFilterText <> AValue then
  begin
    FFilterText := AValue;
    ApplyFilterInternal;
    VisualChanged;
  end;
end;
{ Switching the mode re-runs the whole filter pass so the vsFiltered flags of }
{ the previous mode are recomputed immediately, and marks the scene as busy so }
{ AdaptiveFPS keeps the active frame rate while the change animates on screen. }
procedure TSkiaVirtualTree.SetFilterMode(const AValue: TSkFilterMode);
begin
  if FFilterMode <> AValue then
  begin
    FFilterMode := AValue;
    ApplyFilterInternal;
    VisualChanged;
    NotifyActivity;
  end;
end;
{ Public entry points: re-apply the filter criteria on demand. }
procedure TSkiaVirtualTree.ApplyFilter(const AFilterText: string);
begin
  if FFilterText <> AFilterText then
    FFilterText := AFilterText;
  ApplyFilterInternal;
  VisualChanged;
  NotifyActivity;
end;

procedure TSkiaVirtualTree.ClearFilter;
begin
  if FFilterText <> '' then
    FFilterText := '';
  ApplyFilterInternal;
  VisualChanged;
  NotifyActivity;
end;

procedure TSkiaVirtualTree.SetMainColumn(const AValue: Integer);
begin
  if FMainColumn <> AValue then
  begin
    FMainColumn := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetMultiSelect(const AValue: Boolean);
begin
  if FMultiSelect <> AValue then
  begin
    FMultiSelect := AValue;
    if (not FMultiSelect) and (FSelectedList.Count > 0) then
    begin
      // Keep at most the focused node selected.
      FTreeLock.Enter;
      try
        ClearSelection;
        if (FFocusedNode <> nil) then
          AddToSelection(FFocusedNode);
      finally
        FTreeLock.Leave;
      end;
    end;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetReadOnly(const AValue: Boolean);
begin
  if FReadOnly <> AValue then
  begin
    FReadOnly := AValue;
    if FReadOnly and IsEditorActive then
      CommitEditor(True);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetShowGridLines(const AValue: Boolean);
begin
  if FShowGridLines <> AValue then
  begin
    FShowGridLines := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetShowScrollBars(const AValue: Boolean);
begin
  if FShowScrollBars <> AValue then
  begin
    FShowScrollBars := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetShowTreeLines(const AValue: Boolean);
begin
  if FShowTreeLines <> AValue then
  begin
    FShowTreeLines := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetShowIcons(const AValue: Boolean);
begin
  if FShowIcons <> AValue then
  begin
    FShowIcons := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetAllowKeyDelete(const AValue: Boolean);
begin
  if FAllowKeyDelete <> AValue then
  begin
    FAllowKeyDelete := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetArrowSize(const AValue: Single);
begin
  if not SameValue(FArrowSize, AValue) then
  begin
    FArrowSize := EnsureRange(AValue, 4, 40);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetAutoSort(const AValue: Boolean);
begin
  if FAutoSort <> AValue then
  begin
    FAutoSort := AValue;
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetIndentWidth(const AValue: Single);
begin
  if not SameValue(FIndentWidth, AValue) then
  begin
    FIndentWidth := EnsureRange(AValue, 4, 96);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetSelectionBorderRadius(const AValue: Single);
begin
  if not SameValue(FSelectionBorderRadius, AValue) then
  begin
    FSelectionBorderRadius := EnsureRange(AValue, 0, 24);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetTreeLineWidth(const AValue: Single);
begin
  if not SameValue(FTreeLineWidth, AValue) then
  begin
    FTreeLineWidth := EnsureRange(AValue, 0.25, 6);
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.SetTreeLineStyle(const AValue: TSkiaTreeLineStyle);
begin
  if FTreeLineStyle <> AValue then
  begin
    FTreeLineStyle := AValue;
    VisualChanged;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Public property getters / setters                                           }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.GetNodeCount: Integer;
begin
  if FRoot <> nil then
    Result := FRoot.TotalCount - 1 // TotalCount includes the root itself
  else
    Result := 0;
end;

function TSkiaVirtualTree.GetVisibleNodeCount: Integer;
begin
  Result := FVisibleNodes.Count;
end;

function TSkiaVirtualTree.GetSelectedCount: Integer;
begin
  Result := FSelectedList.Count;
end;

function TSkiaVirtualTree.GetExpanded(ANode: PVirtualNode): Boolean;
begin
  Result := (ANode <> nil) and (vsExpanded in ANode.States);
end;

procedure TSkiaVirtualTree.SetExpanded(ANode: PVirtualNode; const AValue: Boolean);
begin
  if AValue then
    ExpandNode(ANode)
  else
    CollapseNode(ANode);
end;

function TSkiaVirtualTree.GetNodeCheckState(ANode: PVirtualNode): TCheckState;
begin
  if ANode <> nil then
    Result := ANode.CheckState
  else
    Result := csUnchecked;
end;

procedure TSkiaVirtualTree.SetNodeCheckState(ANode: PVirtualNode; const AValue: TCheckState);
begin
  SetCheckStateInternal(ANode, AValue, True);
end;

function TSkiaVirtualTree.GetNodeHeightOf(ANode: PVirtualNode): Single;
begin
  if ANode <> nil then
    Result := ANode.NodeHeight
  else
    Result := 0;
end;

procedure TSkiaVirtualTree.SetNodeHeightOf(ANode: PVirtualNode; const AValue: Single);
begin
  if ANode <> nil then
  begin
    FTreeLock.Enter;
    try
      ANode.NodeHeight := EnsureRange(AValue, 8, 800);
      StructureChanged;
    finally
      FTreeLock.Leave;
    end;
  end;
end;

function TSkiaVirtualTree.GetSelected(ANode: PVirtualNode): Boolean;
begin
  Result := (ANode <> nil) and (vsSelected in ANode.States);
end;

procedure TSkiaVirtualTree.SetSelected(ANode: PVirtualNode; const AValue: Boolean);
begin
  if ANode = nil then
    Exit;
  FTreeLock.Enter;
  try
    if AValue then
      AddToSelection(ANode)
    else
      RemoveFromSelection(ANode);
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.SetFocusedNode(const AValue: PVirtualNode);
begin
  if FFocusedNode <> AValue then
  begin
    if IsEditorActive then
      CommitEditor(False);
    FTreeLock.Enter;
    try
      FFocusedNode := AValue;
      FAnchorNode := AValue;
      if (not FMultiSelect) and (AValue <> nil) then
      begin
        ClearSelection;
        AddToSelection(AValue);
      end;
    finally
      FTreeLock.Leave;
    end;
    if Assigned(FOnChange) then
      FOnChange(Self, AValue);
    VisualChanged;
  end;
end;

function TSkiaVirtualTree.GetTopNode: PVirtualNode;
var
  LIndex: Integer;
begin
  Result := nil;
  FTreeLock.Enter;
  try
    if FVisibleNodes.Count = 0 then
      Exit;
    LIndex := RowIndexAtY(FScrollY + 1);
    if (LIndex >= 0) and (LIndex < FVisibleNodes.Count) then
      Result := FVisibleNodes[LIndex]
    else
      Result := FVisibleNodes[0];
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.SetTopNode(const AValue: PVirtualNode);
var
  LIndex: Integer;
begin
  if AValue = nil then
    Exit;
  FTreeLock.Enter;
  try
    LIndex := VisibleIndexOf(AValue);
    if LIndex >= 0 then
    begin
      FTargetScrollY := EnsureRange(FVisibleY[LIndex], 0, MaxScrollY);
      ScrollTargetChanged;
    end;
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.AddToSelection(ANode: PVirtualNode);
begin
  if (ANode = nil) or (vsSelected in ANode.States) then
    Exit;
  Include(ANode.States, vsSelected);
  FSelectedList.Add(ANode);
end;

procedure TSkiaVirtualTree.RemoveFromSelection(ANode: PVirtualNode);
var
  LIndex: Integer;
begin
  if ANode = nil then
    Exit;
  Exclude(ANode.States, vsSelected);
  LIndex := FSelectedList.IndexOf(ANode);
  if LIndex >= 0 then
    FSelectedList.Delete(LIndex);
end;
{ -------------------------------------------------------------------------- }
{ Node memory management                                                     }
{ -------------------------------------------------------------------------- }

{ Allocates the record plus the user data block directly behind it. }
function TSkiaVirtualTree.AllocateNode: PVirtualNode;
var
  LSize: Integer;
begin
  LSize := SizeOf(TVirtualNode) + Max(0, FNodeDataSize);
  GetMem(Result, LSize);
  FillChar(Result^, LSize, 0);
  Result.NodeHeight := FDefaultNodeHeight;
  Result.ExpandProgress := 1;
  Result.AnimProgress := 1;
  Result.CheckType := ctNone;
  Result.CheckState := csUnchecked;
end;
{ Recursively frees ANode and all of its descendants. OnFreeNode is invoked }
{ for every node while the record is still valid. The managed string fields }
{ (Caption / SubTexts) must be finalized explicitly - FreeMem does not }
{ finalize managed fields inside manually allocated records.               }
procedure TSkiaVirtualTree.FreeSubtree(var ANode: PVirtualNode);
var
  LChild, LNext: PVirtualNode;
begin
  if ANode = nil then
    Exit;
  LChild := ANode.FirstChild;
  while LChild <> nil do
  begin
    LNext := LChild.NextSibling;
    FreeSubtree(LChild);
    LChild := LNext;
  end;
  if Assigned(FOnFreeNode) then
    FOnFreeNode(Self, ANode);
  Finalize(ANode^); // releases Caption and SubTexts reference counts
  FreeMem(ANode);
  ANode := nil;
end;
{ Links ANode as (first/last) child of AParent and keeps sibling indices and }
{ the vsHasChildren flag up to date.                                        }
procedure TSkiaVirtualTree.LinkNode(ANode, AParent: PVirtualNode; const AAsFirst: Boolean);
begin
  if AParent = nil then
    AParent := FRoot;
  ANode.Parent := AParent;
  ANode.PrevSibling := nil;
  ANode.NextSibling := nil;
  if AParent.FirstChild = nil then
  begin
    AParent.FirstChild := ANode;
    AParent.LastChild := ANode;
    ANode.Index := 0;
  end
  else if AAsFirst then
  begin
    ANode.NextSibling := AParent.FirstChild;
    AParent.FirstChild.PrevSibling := ANode;
    AParent.FirstChild := ANode;
    ReindexChildren(AParent);
  end
  else
  begin
    ANode.PrevSibling := AParent.LastChild;
    AParent.LastChild.NextSibling := ANode;
    AParent.LastChild := ANode;
    ANode.Index := AParent.ChildCount;
  end;
  Inc(AParent.ChildCount);
  Include(AParent.States, vsHasChildren);
end;

procedure TSkiaVirtualTree.UnlinkNode(ANode: PVirtualNode);
var
  LParent: PVirtualNode;
begin
  if ANode = nil then
    Exit;
  LParent := ANode.Parent;
  if ANode.PrevSibling <> nil then
    ANode.PrevSibling.NextSibling := ANode.NextSibling
  else if LParent <> nil then
    LParent.FirstChild := ANode.NextSibling;
  if ANode.NextSibling <> nil then
    ANode.NextSibling.PrevSibling := ANode.PrevSibling
  else if LParent <> nil then
    LParent.LastChild := ANode.PrevSibling;
  ANode.PrevSibling := nil;
  ANode.NextSibling := nil;
  if LParent <> nil then
  begin
    Dec(LParent.ChildCount);
    if LParent.ChildCount = 0 then
      Exclude(LParent.States, vsHasChildren);
    ReindexChildren(LParent);
  end;
  ANode.Parent := nil;
  ANode.Index := 0;
end;

procedure TSkiaVirtualTree.ReindexChildren(AParent: PVirtualNode);
var
  LChild: PVirtualNode;
  LIndex: Integer;
begin
  if AParent = nil then
    Exit;
  LChild := AParent.FirstChild;
  LIndex := 0;
  while LChild <> nil do
  begin
    LChild.Index := LIndex;
    Inc(LIndex);
    LChild := LChild.NextSibling;
  end;
end;
{ Fires OnInitNode, stores the optional UserData pointer and initializes the }
{ vsInitialized flag plus the (optional) custom row height.                  }
procedure TSkiaVirtualTree.InitNewNode(ANode, AParent: PVirtualNode);
var
  LUserData: Pointer;
  LHeight: Single;
begin
  LUserData := nil;
  if Assigned(FOnInitNode) then
    FOnInitNode(Self, AParent, ANode, LUserData);
  if FNodeDataSize >= SizeOf(Pointer) then
    PPointer(GetNodeData(ANode))^ := LUserData;
  if Assigned(FOnMeasureItem) then
  begin
    LHeight := ANode.NodeHeight;
    FOnMeasureItem(Self, ANode, LHeight);
    ANode.NodeHeight := EnsureRange(LHeight, 8, 800);
  end;
  Include(ANode.States, vsInitialized);
end;
{ Removes ANode and its descendants from selection, focus, hot tracking, }
{ the anchor and the inline editor so their pointers never dangle.       }
procedure TSkiaVirtualTree.DetachNodeState(ANode: PVirtualNode);
var
  I: Integer;
  LNode: PVirtualNode;
begin
  if ANode = nil then
    Exit;
  for I := FSelectedList.Count - 1 downto 0 do
  begin
    LNode := FSelectedList[I];
    if (LNode = ANode) or HasAsParent(ANode, LNode) then
    begin
      Exclude(LNode.States, vsSelected);
      FSelectedList.Delete(I);
    end;
  end;
  if (FFocusedNode <> nil) and ((FFocusedNode = ANode) or HasAsParent(ANode, FFocusedNode)) then
    FFocusedNode := nil;
  if (FHotNode <> nil) and ((FHotNode = ANode) or HasAsParent(ANode, FHotNode)) then
    FHotNode := nil;
  if (FAnchorNode <> nil) and ((FAnchorNode = ANode) or HasAsParent(ANode, FAnchorNode)) then
    FAnchorNode := nil;
  if (FEditingNode <> nil) and ((FEditingNode = ANode) or HasAsParent(ANode, FEditingNode)) then
    CommitEditor(True);
  // Never let the expand animation write into a node that is about to be freed.
  if FExpandAnim.Active and (FExpandAnim.Node <> nil) and ((FExpandAnim.Node = ANode) or HasAsParent(ANode, FExpandAnim.Node)) then
  begin
    FExpandAnim.Active := False;
    FExpandAnim.Node := nil;
    FExpandAnim.Image := nil;
  end;
  // Cancel an internal drag whose source or target lies inside the subtree.
  if FDragActive and (FDragNode <> nil) and ((FDragNode = ANode) or HasAsParent(ANode, FDragNode)) then
    ClearDragState
  else if (FDragTargetNode <> nil) and ((FDragTargetNode = ANode) or HasAsParent(ANode, FDragTargetNode)) then
  begin
    FDragTargetNode := nil;
    FDropMode := dmNowhere;
    FDragAccepted := False;
  end;
  if FLastClickNode <> nil then
  begin
    if (FLastClickNode = ANode) or HasAsParent(ANode, FLastClickNode) then
      FLastClickNode := nil;
  end;
  // The combo popup must never point at a node that is about to be freed.
  if FComboVisible and (FComboNode <> nil) and ((FComboNode = ANode) or HasAsParent(ANode, FComboNode)) then
  begin
    FComboVisible := False;
    FComboNode := nil;
    FComboColumn := -1;
    FComboHotIndex := -1;
    FComboWasCaptured := False;
  end;
  // The hint panel anchors to a row cell or a scrollbar tick of that row, so
  // it dies with the node as well.
  if (FHint.Node <> nil) and ((FHint.Node = ANode) or HasAsParent(ANode, FHint.Node)) then
    ResetHint;
  // Hot sub-cell state dies with the node too.
  if (FHotNode <> nil) and ((FHotNode = ANode) or HasAsParent(ANode, FHotNode)) then
    FHotCellPartIndex := -1;
end;

function TSkiaVirtualTree.HasAsParent(ANode, ACandidate: PVirtualNode): Boolean;
var
  LParent: PVirtualNode;
begin
  Result := False;
  if (ANode = nil) or (ACandidate = nil) then
    Exit;
  LParent := ACandidate.Parent;
  while LParent <> nil do
  begin
    if LParent = ANode then
      Exit(True);
    LParent := LParent.Parent;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Structure: add / insert / delete / move                                    }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.AddChild(AParent: PVirtualNode): PVirtualNode;
begin
  if AParent = nil then
    AParent := FRoot;
  FTreeLock.Enter;
  try
    Result := AllocateNode;
    LinkNode(Result, AParent, False);
    InitNewNode(Result, AParent);
    if FUpdateCount = 0 then
      ApplyAddNodeEffect(Result);
    StructureChanged;
  finally
    FTreeLock.Leave;
  end;
end;

function TSkiaVirtualTree.AddChild(AParent: PVirtualNode; const ACaption: string): PVirtualNode;
begin
  Result := AddChild(AParent);
  SetNodeCaption(Result, ACaption);
end;

function TSkiaVirtualTree.AddChild(AParent: PVirtualNode; const ACaption: string; const ASubTexts: array of string): PVirtualNode;
var
  I: Integer;
begin
  Result := AddChild(AParent, ACaption);
  for I := 0 to High(ASubTexts) do
    SetNodeSubText(Result, I + 1, ASubTexts[I]);
end;

function TSkiaVirtualTree.AddChildFirst(AParent: PVirtualNode): PVirtualNode;
begin
  if AParent = nil then
    AParent := FRoot;
  FTreeLock.Enter;
  try
    Result := AllocateNode;
    LinkNode(Result, AParent, True);
    InitNewNode(Result, AParent);
    if FUpdateCount = 0 then
      ApplyAddNodeEffect(Result);
    StructureChanged;
  finally
    FTreeLock.Leave;
  end;
end;

function TSkiaVirtualTree.AddChildFirst(AParent: PVirtualNode; const ACaption: string): PVirtualNode;
begin
  Result := AddChildFirst(AParent);
  SetNodeCaption(Result, ACaption);
end;
{ Convenience wrapper: same as AddChild, but tolerates a nil parent and a }
{ default caption, so "AddNode(nil)" creates a root level node.           }
function TSkiaVirtualTree.AddNode(AParent: PVirtualNode; const ACaption: string): PVirtualNode;
begin
  Result := AddChild(AParent, ACaption);
end;

function TSkiaVirtualTree.InsertNode(ARelative: PVirtualNode; AMode: TSkNodeAttachMode): PVirtualNode;
var
  LParent: PVirtualNode;
begin
  Result := nil;
  case AMode of
    amAddChildFirst:
      Exit(AddChildFirst(ARelative));
    amAddChildLast:
      Exit(AddChild(ARelative));
  end;
  if ARelative = nil then
    Exit(AddChild(nil));
  if ARelative = FRoot then
    Exit(AddChild(nil));
  FTreeLock.Enter;
  try
    LParent := ARelative.Parent;
    if LParent = nil then
      LParent := FRoot;
    Result := AllocateNode;
    Result.Parent := LParent;
    case AMode of
      amInsertBefore:
        begin
          Result.PrevSibling := ARelative.PrevSibling;
          Result.NextSibling := ARelative;
          if ARelative.PrevSibling <> nil then
            ARelative.PrevSibling.NextSibling := Result
          else
            LParent.FirstChild := Result;
          ARelative.PrevSibling := Result;
        end;
      amInsertAfter:
        begin
          Result.PrevSibling := ARelative;
          Result.NextSibling := ARelative.NextSibling;
          if ARelative.NextSibling <> nil then
            ARelative.NextSibling.PrevSibling := Result
          else
            LParent.LastChild := Result;
          ARelative.NextSibling := Result;
        end;
    end;
    Inc(LParent.ChildCount);
    Include(LParent.States, vsHasChildren);
    ReindexChildren(LParent);
    InitNewNode(Result, LParent);
    if FUpdateCount = 0 then
      ApplyAddNodeEffect(Result);
    StructureChanged;
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.ApplyAddNodeEffect(ANode: PVirtualNode);
begin
  if ANode = nil then
    Exit;
  case FEffects.AddNodeEffect of
    aeNone:
      ;
    aeFadeIn:
      begin
        ANode.AnimProgress := 0;
        ANode.OffsetY := 0;
      end;
    aeSlideIn:
      begin
        ANode.AnimProgress := 0;
        // Sub-nodes inserted under an expanded parent glide in from below;
        // root level nodes keep a small vertical travel as well so both
        // directions of the slide stay visible.
        if (ANode.Parent <> nil) and (ANode.Parent <> FRoot) then
          ANode.OffsetY := 26
        else
          ANode.OffsetY := 16;
      end;
    aePopScale:
      begin
        ANode.AnimProgress := 0;
        ANode.OffsetY := 0;
      end;
  end;
end;
{ Multi-delete: additive particles for every vanishing row + a single }
{ smooth glide-up of the rows below.                                  }
procedure TSkiaVirtualTree.DeleteSelectedNodes;
var
  I, LIndex, LNextVisIdx: Integer;
  LDeleteList: TList<PVirtualNode>;
  LNode, LParent: PVirtualNode;
  LNodeTop, LRemovedHeight: Single;
  LRegion: TRectF;
  LSurface: ISkSurface;
  LEffect: TSkiaTreeDeleteEffect;
  LVisibleRect: TRectF;
  LVisibleBatchCount, LPerRowBudget: Integer;
begin
  if (FSelectedList.Count = 0) or (FRoot = nil) then
    Exit;

  LNextVisIdx := -1;
  FTreeLock.Enter;
  try
    // Remember visible position before unlinking so we can pick the row
    // sliding up into this slot (or the one above at the bottom), never index 0.
    if FFocusedNode <> nil then
      LNextVisIdx := VisibleIndexOf(FFocusedNode);
    if (LNextVisIdx < 0) and (FSelectedList.Count > 0) then
      LNextVisIdx := VisibleIndexOf(FSelectedList[0]);

    // Snapshot each *visible* selected node's screen rect before unlinking.
    // Descendants whose ancestor is also selected are skipped: they vanish
    // inside their parent's capture anyway and would double the budget.
    LEffect := FEffects.DeleteEffect;
    LDeleteList := TList<PVirtualNode>.Create;
    try
      for I := 0 to FSelectedList.Count - 1 do
      begin
        LNode := FSelectedList[I];
        if (LNode = nil) or (LNode = FRoot) then
          Continue;
        // Skip if an ancestor is selected too.
        LParent := LNode.Parent;
        while LParent <> nil do
        begin
          if (LParent <> FRoot) and (vsSelected in LParent.States) then
            Break;
          LParent := LParent.Parent;
        end;
        if (LParent <> nil) and (LParent <> FRoot) then
          Continue; // ancestor also selected - covered by its capture

        LDeleteList.Add(LNode);
      end;

      // Capture + spawn particles additively for each row separately while
      // the tree is still in its old (pre-delete) layout.
      if (LEffect <> deNone) and (FUpdateCount = 0) and (not (csDesigning in ComponentState)) then
      begin
        // Count how many of the deleted rows are currently visible so the
        // particle budget can be split fairly: without this, the first row
        // would claim the whole cap and later rows would spawn nothing.
        LVisibleBatchCount := 0;
        for I := 0 to LDeleteList.Count - 1 do
        begin
          LIndex := VisibleIndexOf(LDeleteList[I]);
          if LIndex < 0 then
            Continue;
          LRemovedHeight := LDeleteList[I].TotalHeight;
          if LRemovedHeight <= 0 then
            Continue;
          LNodeTop := FVisibleY[LIndex] - FScrollY + ContentTop;
          if (LNodeTop + LRemovedHeight > ContentTop) and (LNodeTop < Height) then
            Inc(LVisibleBatchCount);
        end;
        LVisibleBatchCount := Max(1, LVisibleBatchCount);
        LPerRowBudget := Max(SKTREE_MIN_PARTICLES_ROW, FEffects.ParticleMaxCount div LVisibleBatchCount);

        for I := 0 to LDeleteList.Count - 1 do
        begin
          LNode := LDeleteList[I];
          LIndex := VisibleIndexOf(LNode);
          if LIndex < 0 then
            Continue;
          LRemovedHeight := LNode.TotalHeight;
          if LRemovedHeight <= 0 then
            Continue;
          LNodeTop := FVisibleY[LIndex];
          LRegion := RectF(0, LNodeTop - FScrollY + ContentTop, Width, LNodeTop - FScrollY + ContentTop + LRemovedHeight);
          LVisibleRect := RectF(0, ContentTop, Width, Height);
          LRegion.Intersect(LVisibleRect);
          if (LRegion.Height >= 1) and (LRegion.Width >= 1) then
          begin
            LSurface := CaptureRegionSurface(LRegion);
            if LSurface <> nil then
              // StartDeleteVisuals internally dispatches per effect; the
              // sand/shatter path calls SpawnParticles which appends.
              StartDeleteVisuals(LRegion, LEffect, LSurface, 0, LPerRowBudget);
          end;
        end;
      end;

      // Unlink and free the whole batch, then update the layout once.
      for I := 0 to LDeleteList.Count - 1 do
      begin
        LNode := LDeleteList[I];
        if (LNode = nil) or (LNode.Parent = nil) then
          Continue; // already gone via an earlier ancestor unlink
        DetachNodeState(LNode);
        UnlinkNode(LNode);
        FreeSubtree(LNode);
      end;
    finally
      LDeleteList.Free;
    end;

    // One glide pass for the whole batch: rows below the removed region
    // start at their old positions and settle smoothly.
    FDeleteAnimPending := True;
    StructureChanged;

    if (FFocusedNode = nil) and (LNextVisIdx >= 0) and (FVisibleNodes.Count > 0) then
    begin
      if LNextVisIdx >= FVisibleNodes.Count then
        LNextVisIdx := FVisibleNodes.Count - 1;
      if LNextVisIdx > 0 then
      begin
        FFocusedNode := FVisibleNodes[LNextVisIdx];
        FAnchorNode := FFocusedNode;
        AddToSelection(FFocusedNode);
      end
      else
        FAnchorNode := nil;
    end;
  finally
    FTreeLock.Leave;
  end;

  VisualChanged;
end;


procedure TSkiaVirtualTree.DeleteNode(ANode: PVirtualNode);
var
  LRegion: TRectF;
  LEffect: TSkiaTreeDeleteEffect;
  LSurface: ISkSurface;
  LRemovedHeight: Single;
  LIndex: Integer;
begin
  if (ANode = nil) or (ANode = FRoot) then
    Exit;
  FTreeLock.Enter;
  try
    DetachNodeState(ANode);

    begin
      // Capture the region of the rows that are about to vanish so the delete
      // effect can animate the exact pixels that disappear.
      LIndex := VisibleIndexOf(ANode);
      LRegion := RectF(0, 0, 0, 0);
      LSurface := nil;
      LRemovedHeight := 0;
      LEffect := FEffects.DeleteEffect;
      if LIndex >= 0 then
        LRemovedHeight := ANode.TotalHeight;
      if (LEffect <> deNone) and (FUpdateCount = 0) and (LRemovedHeight > 0) and (not (csDesigning in ComponentState)) then
      begin
        LRegion := RectF(0, FVisibleY[LIndex] - FScrollY + ContentTop, Width, FVisibleY[LIndex] - FScrollY + ContentTop + LRemovedHeight);
        LRegion.Intersect(RectF(0, ContentTop, Width, Height));
        if (LRegion.Height >= 1) and (LRegion.Width >= 1) then
          LSurface := CaptureRegionSurface(LRegion);
      end;

      UnlinkNode(ANode);
      if LSurface <> nil then
        StartDeleteVisuals(LRegion, LEffect, LSurface, LRemovedHeight, FEffects.ParticleMaxCount);
      FreeSubtree(ANode);
      FDeleteAnimPending := True; // rows below glide up after the rebuild
      StructureChanged;
    end;
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.DeleteChildren(ANode: PVirtualNode);
var
  LRegion: TRectF;
  LEffect: TSkiaTreeDeleteEffect;
  LSurface: ISkSurface;
  LRemovedHeight: Single;
  LIndex: Integer;
  LChild, LNext: PVirtualNode;
begin
  if (ANode = nil) or (ANode.FirstChild = nil) then
    Exit;
  FTreeLock.Enter;
  try
    DetachNodeState(ANode);

    begin
      LEffect := FEffects.DeleteEffect;
      LSurface := nil;
      LRemovedHeight := 0;
      LIndex := VisibleIndexOf(ANode);
      if (LIndex >= 0) and (vsExpanded in ANode.States) and (FUpdateCount = 0) and (LEffect <> deNone) and (not (csDesigning in ComponentState)) then
      begin
        LRemovedHeight := ANode.TotalHeight - ANode.NodeHeight;
        if LRemovedHeight > 0 then
        begin
          LRegion := RectF(0, FVisibleY[LIndex] + ANode.NodeHeight - FScrollY + ContentTop, Width, FVisibleY[LIndex] + ANode.NodeHeight - FScrollY + ContentTop + LRemovedHeight);
          LRegion.Intersect(RectF(0, ContentTop, Width, Height));
          if (LRegion.Height >= 1) and (LRegion.Width >= 1) then
            LSurface := CaptureRegionSurface(LRegion);
        end
        else
          LRemovedHeight := 0;
      end;

      // Free every child subtree. UnlinkNode changes ANode.FirstChild, so the
      // chain has to be walked with captured locals.
      LChild := ANode.FirstChild;
      while LChild <> nil do
      begin
        LNext := LChild.NextSibling;
        DetachNodeState(LChild);
        UnlinkNode(LChild);
        FreeSubtree(LChild);
        LChild := LNext;
      end;
      Exclude(ANode.States, vsHasChildren);

      if LSurface <> nil then
        StartDeleteVisuals(LRegion, LEffect, LSurface, LRemovedHeight, FEffects.ParticleMaxCount);
      FDeleteAnimPending := True;
      StructureChanged;
    end;
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.Clear;
var
  LEffect: TSkiaTreeClearEffect;
  LDeleteEffect: TSkiaTreeDeleteEffect;
  LSurface: ISkSurface;
  LRegion: TRectF;
  LChild, LNext: PVirtualNode;
  I, LVisibleBatchCount, LPerRowBudget: Integer;
  LNodeTop, LNodeHeight: Single;
begin
  if FRoot = nil then
    Exit;
  if IsEditorActive then
    CommitEditor(True);
  // The whole tree below FRoot is about to be discarded, so every internal
  // pointer into it is reset once here instead of per node: selection, focus,
  // hot, anchor, last click, drag state, expand animation, combo popup. The
  // per-node DetachNodeState scan (quadratic in the selection bookkeeping)
  // becomes unnecessary because no pointer survives the loop below.
  ClearSelection;
  FFocusedNode := nil;
  FHotNode := nil;
  FAnchorNode := nil;
  FLastClickNode := nil;
  FLastClickColumn := -1;
  FDragNode := nil;
  FDragTargetNode := nil;
  FExpandAnim.Active := False;
  FExpandAnim.Node := nil;
  FExpandAnim.Image := nil;
  // The hint panel may point at any row of the discarded tree as well.
  ResetHint;
  // The combo popup cannot outlive the tree content it points at.
  if FComboVisible then
  begin
    FComboVisible := False;
    FComboNode := nil;
    FComboColumn := -1;
    FComboHotIndex := -1;
    FComboWasCaptured := False;
  end;
  ClearDragState;
  FTreeLock.Enter;
  try
    LEffect := FEffects.ClearEffect;
    LDeleteEffect := deNone;
    // The clear effect alone decides which animation plays on Clear; the
    // delete effect configured for single-row deletes has no say here.
    case LEffect of
      ceFadeOut:
        LDeleteEffect := deFadeOut;
      ceSlideAway:
        LDeleteEffect := deSlideAway;
      cePixelSandFall:
        LDeleteEffect := dePixelSandFall;
      ceShatter:
        LDeleteEffect := deShatter;
      ceDustDisintegrate:
        LDeleteEffect := deDustDisintegrate;
    end;
    if (LEffect <> ceNone) and (LDeleteEffect <> deNone) and (FUpdateCount = 0) and (not (csDesigning in ComponentState)) and (Height > ContentTop + 2) and (Width > 2) then
    begin
      // Fire the effect on every row currently visible in the viewport (not
      // just one full-viewport capture): each visible row gets its own
      // snapshot, its own particle share and its own overlay record, so the
      // whole batch animates simultaneously like a multi-select delete.
      LVisibleBatchCount := 0;
      for I := 0 to FVisibleNodes.Count - 1 do
      begin
        LNodeTop := FVisibleY[I] - FScrollY + ContentTop;
        LNodeHeight := FVisibleNodes[I].NodeHeight;
        if (LNodeTop + LNodeHeight > ContentTop) and (LNodeTop < Height) then
          Inc(LVisibleBatchCount);
      end;
      LVisibleBatchCount := Max(1, LVisibleBatchCount);
      LPerRowBudget := Max(SKTREE_MIN_PARTICLES_ROW, SKTREE_MAX_PARTICLES div LVisibleBatchCount);

      for I := 0 to FVisibleNodes.Count - 1 do
      begin
        LNodeTop := FVisibleY[I] - FScrollY + ContentTop;
        LNodeHeight := FVisibleNodes[I].NodeHeight;
        if (LNodeTop + LNodeHeight <= ContentTop) or (LNodeTop >= Height) then
          Continue;
        LRegion := RectF(0, LNodeTop, Width, LNodeTop + LNodeHeight);
        LRegion.Intersect(RectF(0, ContentTop, Width, Height));
        if (LRegion.Height >= 1) and (LRegion.Width >= 1) then
        begin
          LSurface := CaptureRegionSurface(LRegion);
          if LSurface <> nil then
            StartDeleteVisuals(LRegion, LDeleteEffect, LSurface, 0, LPerRowBudget);
        end;
      end;
    end;

    // Free every node but keep the hidden root alive. The whole child chain
    // is discarded in one linear pass: FreeSubtree releases each subtree
    // (OnFreeNode + Finalize) while the next sibling is captured beforehand.
    // UnlinkNode / ReindexChildren are deliberately skipped - they would
    // renumber all remaining siblings per node (O(n^2) with 50,000 root
    // children) although the parent links become irrelevant right after.
    LChild := FRoot.FirstChild;
    while LChild <> nil do
    begin
      LNext := LChild.NextSibling;
      FreeSubtree(LChild);
      LChild := LNext;
    end;
    FRoot.ChildCount := 0;
    FRoot.TotalCount := 1;
    FRoot.TotalHeight := 0;
    FRoot.FirstChild := nil;
    FRoot.LastChild := nil;
    FStructureDirty := False;
    RebuildVisibleCache;
    FScrollX := 0;
    FScrollY := 0;
    FTargetScrollX := 0;
    FTargetScrollY := 0;
    FScrollVelX := 0;
    FScrollVelY := 0;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;
{ -------------------------------------------------------------------------- }
{ Structure: move / batch updates / cache rebuild                             }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.MoveNode(ANode, ATarget: PVirtualNode; AMode: TSkDropMode): Boolean;
var
  LParent: PVirtualNode;
begin
  Result := False;
  if (ANode = nil) or (ANode = FRoot) or (ATarget = FRoot) then
    Exit;
  if (ATarget = nil) or (ATarget = ANode) or HasAsParent(ANode, ATarget) then
    Exit;
  if not (AMode in [dmOnNode, dmAbove, dmBelow]) then
    Exit;

  FTreeLock.Enter;
  try
    UnlinkNode(ANode);
    case AMode of
      dmOnNode:
        begin
          Include(ATarget.States, vsExpanded); // make the new child visible
          LinkNode(ANode, ATarget, False);
        end;
      dmAbove, dmBelow:
        begin
          LParent := ATarget.Parent;
          if LParent = nil then
            LParent := FRoot;
          ANode.Parent := LParent;
          if AMode = dmAbove then
          begin
            ANode.PrevSibling := ATarget.PrevSibling;
            ANode.NextSibling := ATarget;
            if ATarget.PrevSibling <> nil then
              ATarget.PrevSibling.NextSibling := ANode
            else
              LParent.FirstChild := ANode;
            ATarget.PrevSibling := ANode;
          end
          else
          begin
            ANode.PrevSibling := ATarget;
            ANode.NextSibling := ATarget.NextSibling;
            if ATarget.NextSibling <> nil then
              ATarget.NextSibling.PrevSibling := ANode
            else
              LParent.LastChild := ANode;
            ATarget.NextSibling := ANode;
          end;
          Inc(LParent.ChildCount);
          Include(LParent.States, vsHasChildren);
          ReindexChildren(LParent);
        end;
    end;
    StructureChanged;
    Result := True;
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.BeginUpdate;
begin
  FTreeLock.Enter;
  try
    Inc(FUpdateCount);
  finally
    FTreeLock.Leave;
  end;
end;

procedure TSkiaVirtualTree.EndUpdate;
begin
  FTreeLock.Enter;
  try
    if FUpdateCount > 0 then
      Dec(FUpdateCount);
    if FUpdateCount = 0 then
    begin
      if FStructureDirty then
      begin
        RebuildVisibleCache;
        FStructureDirty := False;
      end;
      ScrollTargetChanged;
    end;
  finally
    FTreeLock.Leave;
  end;
  if FUpdateCount = 0 then
    VisualChanged;
end;

procedure TSkiaVirtualTree.InvalidateNode(ANode: PVirtualNode);
begin
  VisualChanged;
end;
{ -------------------------------------------------------------------------- }
{ Per-node slide offsets (multi-delete glide)                                }
{ -------------------------------------------------------------------------- }

{ Records the content Y of every currently visible row so the post-delete }
{ layout can compute who has to glide up and by how much.                  }
procedure TSkiaVirtualTree.RecordOldRowYs(const AMap: TDictionary<PVirtualNode, Single>);
var
  I: Integer;
begin
  if AMap = nil then
    Exit;
  AMap.Clear;
  for I := 0 to FVisibleNodes.Count - 1 do
    AMap.AddOrSetValue(FVisibleNodes[I], FVisibleY[I]);
end;
{ After RebuildVisibleCache: any node that moved up gets the difference as }
{ its slide offset; nodes that stayed put (or moved down) keep 0.          }
procedure TSkiaVirtualTree.ApplySlideOffsets(const AMap: TDictionary<PVirtualNode, Single>);
var
  I: Integer;
  LOldY, LNewY, LDiff: Single;
  LNode: PVirtualNode;
begin
  FSlideAnimCount := 0;
  if AMap = nil then
    Exit;
  for I := 0 to FVisibleNodes.Count - 1 do
  begin
    LNode := FVisibleNodes[I];
    if (LNode = nil) or (not AMap.TryGetValue(LNode, LOldY)) then
      Continue;
    LNewY := FVisibleY[I];
    if LNewY < LOldY - 0.5 then
    begin
      LDiff := LOldY - LNewY;
      LNode.SlideOffsetY := LDiff;
      Inc(FSlideAnimCount);
    end;
  end;
end;
{ Resets every slide offset (used when the layout changed for reasons }
{ other than a delete - sort, move, expand - so nothing glides).       }
procedure TSkiaVirtualTree.ClearSlideOffsets;
var
  I: Integer;
begin
  if FSlideAnimCount = 0 then
    Exit;
  for I := 0 to FVisibleNodes.Count - 1 do
    FVisibleNodes[I].SlideOffsetY := 0;
  FSlideAnimCount := 0;
end;
{ -------------------------------------------------------------------------- }
{ Visible-rows cache                                                          }
{ -------------------------------------------------------------------------- }

{ Single pre-order pass over the whole tree. Maintains:
  * the flat list of visible rows (FVisibleNodes) with their level,
  * the cumulative top Y of each visible row (FVisibleY + total sentinel),
  * TotalCount / TotalHeight aggregates bottom-up,
  * the vsVisible state flag. }
procedure TSkiaVirtualTree.RebuildVisibleCache;
var
  LTotalY: Single;
  LChild: PVirtualNode;
  LCount: Integer;
  LHeight: Single;

  procedure Walk(ANode: PVirtualNode; const ALevel: Integer; const ANodeVisible: Boolean);
  var
    LChild2: PVirtualNode;
    LChildrenVisible: Boolean;
    LCount2: Integer;
    LHeight2: Single;
  begin
    if ANodeVisible then
    begin
      Include(ANode.States, vsVisible);
      FVisibleNodes.Add(ANode);
      FVisibleY.Add(LTotalY);
      FVisibleLevels.Add(ALevel);
      LTotalY := LTotalY + ANode.NodeHeight;
    end
    else
      Exclude(ANode.States, vsVisible);

    LChildrenVisible := ANodeVisible and (vsExpanded in ANode.States) and (ANode.ChildCount > 0);
    LCount2 := 1;
    LHeight2 := ANode.NodeHeight;
    LChild2 := ANode.FirstChild;
    while LChild2 <> nil do
    begin
      // vsFiltered nodes are skipped entirely: they keep their state and
      // aggregates but occupy no row, so a cleared filter instantly
      // restores them (children of filtered nodes are hidden with them).
      if (LChildrenVisible) and (vsFiltered in LChild2.States) then
        Exclude(LChild2.States, vsVisible)
      else
        Walk(LChild2, ALevel + 1, LChildrenVisible);
      LCount2 := LCount2 + LChild2.TotalCount;
      if LChildrenVisible and not (vsFiltered in LChild2.States) then
        LHeight2 := LHeight2 + LChild2.TotalHeight;
      LChild2 := LChild2.NextSibling;
    end;
    ANode.TotalCount := LCount2;
    ANode.TotalHeight := LHeight2;
  end;

begin
  // TCriticalSection is reentrant: nesting inside the delete paths (which
  // already hold FTreeLock on this thread) is safe, so always take it.
  FTreeLock.Enter;
  try
    FVisibleNodes.Clear;
    FVisibleY.Clear;
    FVisibleLevels.Clear;
    LTotalY := 0;
    if FRoot <> nil then
    begin
      Exclude(FRoot.States, vsVisible);
      LChild := FRoot.FirstChild;
      while LChild <> nil do
      begin
      // Root-level nodes respect the filter as well.
        if vsFiltered in LChild.States then
          Exclude(LChild.States, vsVisible)
        else
          Walk(LChild, 0, True);
        LChild := LChild.NextSibling;
      end;
      LCount := 1;
      LHeight := 0;
      LChild := FRoot.FirstChild;
      while LChild <> nil do
      begin
        Inc(LCount, LChild.TotalCount);
        if not (vsFiltered in LChild.States) then
          LHeight := LHeight + LChild.TotalHeight;
        LChild := LChild.NextSibling;
      end;
      FRoot.TotalCount := LCount;
      FRoot.TotalHeight := LHeight;
    end;
    FVisibleY.Add(LTotalY); // sentinel = total content height
  finally
    FTreeLock.Leave;
  end;
end;
{ Binary search over the cumulative row tops: index of the row containing }
{ the given content-space Y, or -1. O(log n).                              }
function TSkiaVirtualTree.RowIndexAtY(const AY: Single): Integer;
var
  LLo, LHi, LMid: Integer;
begin
  Result := -1;
  if FVisibleNodes.Count = 0 then
    Exit;
  if (AY < 0) or (AY >= FVisibleY[FVisibleNodes.Count]) then
    Exit;
  LLo := 0;
  LHi := FVisibleNodes.Count - 1;
  while LLo < LHi do
  begin
    LMid := (LLo + LHi) div 2;
    if FVisibleY[LMid + 1] <= AY then
      LLo := LMid + 1
    else
      LHi := LMid;
  end;
  Result := LLo;
end;

function TSkiaVirtualTree.VisibleIndexOf(ANode: PVirtualNode): Integer;
begin
  if ANode = nil then
    Result := -1
  else
    Result := FVisibleNodes.IndexOf(ANode);
end;
{ Central hook used by every structure mutation: rebuilds the row cache, }
{ applies pending slide offsets and schedules the repaint.               }
procedure TSkiaVirtualTree.StructureChanged;
var
  LMap: TDictionary<PVirtualNode, Single>;
begin
  if (csDestroying in ComponentState) or FShuttingDown then
    Exit;
  // The combo popup is anchored to a cell position; any structural change
  // (sort / expand / move / filter) invalidates that anchor, so dismiss it.
  if FComboVisible then
  begin
    FComboVisible := False;
    FComboNode := nil;
    FComboColumn := -1;
    FComboHotIndex := -1;
    FComboWasCaptured := False;
  end;
  if FUpdateCount = 0 then
  begin
    if FDeleteAnimPending then
    begin
      // A delete just changed the layout: capture who moved up so the rows
      // below the removed region glide instead of teleporting.
      LMap := TDictionary<PVirtualNode, Single>.Create;
      try
        RecordOldRowYs(LMap);
        RebuildVisibleCache;
        ApplySlideOffsets(LMap);
      finally
        LMap.Free;
      end;
      FDeleteAnimPending := False;
    end
    else
    begin
      RebuildVisibleCache;
      // Any other structural change (move/sort/expand) also shifts rows -
      // neutralize stale slide offsets so nothing glides unexpectedly.
      ClearSlideOffsets;
    end;
    FStructureDirty := False;
    ScrollTargetChanged;
    VisualChanged;
  end
  else
    FStructureDirty := True;
end;
{ -------------------------------------------------------------------------- }
{ Geometry helpers                                                            }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.ContentTop: Single;
begin
  if FHeaderVisible then
    Result := FHeaderHeight
  else
    Result := 0;
end;

function TSkiaVirtualTree.ContentHeight: Single;
begin
  if FVisibleY.Count > 0 then
    Result := FVisibleY[FVisibleY.Count - 1]
  else
    Result := 0;
end;

function TSkiaVirtualTree.ContentWidth: Single;
begin
  Result := FColumns.TotalWidth;
end;

function TSkiaVirtualTree.ViewHeight: Single;
begin
  Result := Height - ContentTop;
  if FooterVisible then
    Result := Result - FFooterHeight;
end;

function TSkiaVirtualTree.MaxScrollY: Single;
begin
  if ContentHeight > ViewHeight then
    Result := ContentHeight - ViewHeight
  else
    Result := 0;
end;

function TSkiaVirtualTree.MaxScrollX: Single;
begin
  if ContentWidth > Width then
    Result := ContentWidth - Width
  else
    Result := 0;
end;
{ Footer band geometry: the footer is glued to the bottom of the control }
{ and only rendered when there is room above it.                        }
function TSkiaVirtualTree.FooterVisible: Boolean;
begin
  Result := FShowFooter;
end;

function TSkiaVirtualTree.FooterTop: Single;
begin
  if FShowFooter then
    Result := Max(0, Height - FFooterHeight)
  else
    Result := Height;
end;
{ True with AColumn set when AX/AY lies inside the footer band. }
function TSkiaVirtualTree.HitTestFooter(const AX, AY: Single; out AColumn: Integer): Boolean;
begin
  Result := False;
  AColumn := -1;
  if not FooterVisible then
    Exit;
  if (AY < FooterTop) or (AY > Height) then
    Exit;
  Result := True;
  AColumn := GetColumnAt(AX);
end;
{ Total width of the pinned (fixed) leading columns. Fixed columns stay   }
{ put while the remaining columns scroll horizontally underneath them.    }
function TSkiaVirtualTree.GetFixedColumnOffset: Single;
var
  I, LCount: Integer;
begin
  Result := 0;
  if FColumns = nil then
    Exit;
  LCount := 0;
  for I := 0 to FColumns.Count - 1 do
  begin
    if not (coVisible in FColumns[I].Options) then
      Continue;
    if LCount >= FFixedColumns then
      Break;
    Result := Result + FColumns[I].Width;
    Inc(LCount);
  end;
end;

function TSkiaVirtualTree.VisibleIndexOfColumn(const AIndex: Integer): Integer;
var
  I, LCount: Integer;
begin
  Result := -1;
  if FColumns = nil then
    Exit;
  LCount := 0;
  for I := 0 to FColumns.Count - 1 do
  begin
    if not (coVisible in FColumns[I].Options) then
      Continue;
    if I = AIndex then
      Exit(LCount);
    Inc(LCount);
  end;
end;
{ Screen X of a column's left edge with FixedColumns pinning: pinned     }
{ columns keep their content position, scrollable columns are shifted by }
{ FScrollX and pushed right past the pinned block.                      }
function TSkiaVirtualTree.ColumnScreenLeft(const AIndex: Integer): Single;
var
  LContentLeft: Single;
  LFixedOffset: Single;
  LVisIdx: Integer;
begin
  Result := 0;
  if (FColumns = nil) or (AIndex < 0) or (AIndex >= FColumns.Count) then
    Exit;
  if not (coVisible in FColumns[AIndex].Options) then
    Exit(0);
  LContentLeft := FColumns.LeftOfColumn(AIndex);
  LVisIdx := VisibleIndexOfColumn(AIndex);
  if (LVisIdx >= 0) and (LVisIdx < FFixedColumns) then
    Exit(LContentLeft); // pinned: scroll position does not apply
  LFixedOffset := GetFixedColumnOffset;
  Result := LFixedOffset + (LContentLeft - LFixedOffset) - FScrollX;
end;
{ Screen hit test honouring pinning: walks the visible columns and tests }
{ the cursor against each screen-space cell.                             }
function TSkiaVirtualTree.ColumnAtScreenX(const AX: Single): Integer;
var
  I: Integer;
  LLeft, LRight: Single;
begin
  Result := -1;
  if FColumns = nil then
    Exit;
  for I := 0 to FColumns.Count - 1 do
  begin
    if not (coVisible in FColumns[I].Options) then
      Continue;
    LLeft := ColumnScreenLeft(I);
    LRight := LLeft + FColumns[I].Width;
    if (AX >= LLeft) and (AX < LRight) then
      Exit(I);
  end;
end;

function TSkiaVirtualTree.NodeRect(ANode: PVirtualNode): TRectF;
var
  LIndex: Integer;
  LTop: Single;
begin
  Result := RectF(0, 0, 0, 0);
  if ANode = nil then
    Exit;
  FTreeLock.Enter;
  try
    LIndex := VisibleIndexOf(ANode);
    if LIndex < 0 then
      Exit;
    LTop := FVisibleY[LIndex] - FScrollY + ContentTop;
    Result := RectF(0, LTop, Max(Width, ContentWidth), LTop + ANode.NodeHeight);
  finally
    FTreeLock.Leave;
  end;
end;

function TSkiaVirtualTree.CellRect(ANode: PVirtualNode; AColumn: Integer): TRectF;
var
  LRect: TRectF;
  LColumn: TSkiaTreeColumn;
  LLeft: Single;
begin
  Result := RectF(0, 0, 0, 0);
  LRect := NodeRect(ANode);
  if LRect.IsEmpty then
    Exit;
  if (AColumn >= 0) and (AColumn < FColumns.Count) then
  begin
    LColumn := FColumns[AColumn];
    LLeft := ColumnScreenLeft(AColumn);
    Result := RectF(LLeft, LRect.Top, LLeft + LColumn.Width, LRect.Bottom);
  end
  else
    Result := LRect;
end;

function TSkiaVirtualTree.GetNodeAt(const AX, AY: Single): PVirtualNode;
var
  LIndex: Integer;
begin
  Result := nil;
  if (AY < ContentTop) or (AY >= FooterTop) then
    Exit;
  FTreeLock.Enter;
  try
    LIndex := RowIndexAtY(AY - ContentTop + FScrollY);
    if (LIndex >= 0) and (LIndex < FVisibleNodes.Count) then
      Result := FVisibleNodes[LIndex];
  finally
    FTreeLock.Leave;
  end;
end;

function TSkiaVirtualTree.GetColumnAt(const AX: Single): Integer;
begin
  if FColumns.Count = 0 then
    Exit(-1);
  // Screen hit test with FixedColumns pinning applied.
  Result := ColumnAtScreenX(AX);
end;
{ Detailed hit information for a mouse position inside the rows area. }
function TSkiaVirtualTree.GetHitInfo(const AX, AY: Single; out ANode: PVirtualNode; out AColumn: Integer; out AInToggle, AInCheck: Boolean): Boolean;
var
  LIndex, LLevel, LMainColumn: Integer;
  LBaseX: Single;
begin
  Result := False;
  ANode := nil;
  AColumn := -1;
  AInToggle := False;
  AInCheck := False;
  if (AY < ContentTop) or (AY >= FooterTop) then
    Exit;
  FTreeLock.Enter;
  try
    LIndex := RowIndexAtY(AY - ContentTop + FScrollY);
    if (LIndex < 0) or (LIndex >= FVisibleNodes.Count) then
      Exit;
    ANode := FVisibleNodes[LIndex];
    LLevel := FVisibleLevels[LIndex];

    // Column under the cursor
    if FColumns.VisibleCount > 0 then
      AColumn := GetColumnAt(AX)
    else
      AColumn := 0;

    // Expander / check hit zones live inside the main column.
    if FColumns.VisibleCount > 0 then
      LMainColumn := FMainColumn
    else
      LMainColumn := 0;
    if LMainColumn >= FColumns.Count then
      LMainColumn := 0;
    LBaseX := ColumnScreenLeft(LMainColumn) + 4 + LLevel * FIndentWidth;
    AInToggle := (AX >= LBaseX - 2) and (AX <= LBaseX + SKTREE_TOGGLE_AREA);
    AInCheck := (AX > LBaseX + SKTREE_TOGGLE_AREA) and (AX <= LBaseX + SKTREE_TOGGLE_AREA + SKTREE_CHECK_AREA);
    Result := True;
  finally
    FTreeLock.Leave;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Node data / text                                                           }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.GetNodeData(ANode: PVirtualNode): Pointer;
begin
  if ANode = nil then
    Result := nil
  else
    Result := Pointer(PByte(ANode) + SizeOf(TVirtualNode));
end;

function TSkiaVirtualTree.GetNodeText(ANode: PVirtualNode; AColumn: Integer): string;
var
  LColumn: Integer;
begin
  Result := '';
  if ANode = nil then
    Exit;
  if (AColumn < 0) or (AColumn >= FColumns.Count) then
    LColumn := FMainColumn
  else
    LColumn := AColumn;
  if LColumn < 0 then
    LColumn := 0;
  if Assigned(FOnGetText) then
  begin
    // The handler receives the built-in text as a starting value, so the
    // event can extend (instead of replace) the stored texts if it wants.
    Result := GetStoredNodeText(ANode, LColumn);
    FOnGetText(Self, ANode, LColumn, ttNormal, Result);
    Exit;
  end;
  Result := GetStoredNodeText(ANode, LColumn);
end;
{ Returns the text stored inside the node record for the given column: }
{ the main column is the Caption (with a "Node N" fallback), other     }
{ columns map to SubTexts.                                              }
function TSkiaVirtualTree.GetStoredNodeText(ANode: PVirtualNode; AColumn: Integer): string;
begin
  Result := '';
  if ANode = nil then
    Exit;
  if (AColumn = FMainColumn) or (FMainColumn < 0) then
  begin
    if ANode.Caption <> '' then
      Exit(ANode.Caption);
    // Sensible default so a freshly added node is never blank.
    Exit('Node ' + ANode.Index.ToString);
  end;
  if (AColumn > 0) and (AColumn - 1 < Length(ANode.SubTexts)) then
    Exit(ANode.SubTexts[AColumn - 1]);
end;
{ Direct write access to the stored texts, used by NodeText/CellText and }
{ the AddChild overloads.                                                  }
procedure TSkiaVirtualTree.SetNodeCaption(ANode: PVirtualNode; const ACaption: string);
var
  LChanged: Boolean;
begin
  if ANode = nil then
    Exit;
  FTreeLock.Enter;
  try
    LChanged := ANode.Caption <> ACaption;
    if LChanged then
      ANode.Caption := ACaption;
  finally
    FTreeLock.Leave;
  end;
  if LChanged then
    VisualChanged;
end;

procedure TSkiaVirtualTree.SetNodeSubText(ANode: PVirtualNode; AColumn: Integer; const AText: string);
var
  LChanged: Boolean;
begin
  if (ANode = nil) or (AColumn <= 0) then
    Exit;
  FTreeLock.Enter;
  try
    if AColumn - 1 >= Length(ANode.SubTexts) then
      LChanged := True
    else
      LChanged := ANode.SubTexts[AColumn - 1] <> AText;
    if LChanged then
    begin
      if AColumn - 1 >= Length(ANode.SubTexts) then
        SetLength(ANode.SubTexts, AColumn);
      ANode.SubTexts[AColumn - 1] := AText;
    end;
  finally
    FTreeLock.Leave;
  end;
  if LChanged then
    VisualChanged;
end;

function TSkiaVirtualTree.GetNodeText0(ANode: PVirtualNode): string;
begin
  Result := GetNodeText(ANode, FMainColumn);
end;

procedure TSkiaVirtualTree.SetNodeText0(ANode: PVirtualNode; const AValue: string);
begin
  SetNodeCaption(ANode, AValue);
  VisualChanged;
end;

procedure TSkiaVirtualTree.SetCellText(ANode: PVirtualNode; AColumn: Integer; const AValue: string);
var
  LColumn: Integer;
begin
  if ANode = nil then
    Exit;
  if (AColumn < 0) or (AColumn >= FColumns.Count) then
    LColumn := FMainColumn
  else
    LColumn := AColumn;
  if LColumn < 0 then
    LColumn := 0;
  if LColumn = FMainColumn then
    SetNodeCaption(ANode, AValue)
  else
    SetNodeSubText(ANode, LColumn, AValue);
  VisualChanged;
end;
{ -------------------------------------------------------------------------- }
{ Navigation                                                                 }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.GetFirstChild(AParent: PVirtualNode): PVirtualNode;
begin
  if AParent = nil then
    Result := FRoot.FirstChild
  else
    Result := AParent.FirstChild;
end;

function TSkiaVirtualTree.GetLastChild(AParent: PVirtualNode): PVirtualNode;
begin
  if AParent = nil then
    Result := FRoot.LastChild
  else
    Result := AParent.LastChild;
end;

function TSkiaVirtualTree.GetNextSibling(ANode: PVirtualNode): PVirtualNode;
begin
  if ANode <> nil then
    Result := ANode.NextSibling
  else
    Result := nil;
end;

function TSkiaVirtualTree.GetPrevSibling(ANode: PVirtualNode): PVirtualNode;
begin
  if ANode <> nil then
    Result := ANode.PrevSibling
  else
    Result := nil;
end;

function TSkiaVirtualTree.GetFirst: PVirtualNode;
begin
  Result := FRoot.FirstChild;
end;

function TSkiaVirtualTree.GetLast: PVirtualNode;
begin
  Result := FRoot.LastChild;
  if Result <> nil then
    while Result.LastChild <> nil do
      Result := Result.LastChild;
end;
{ Next node in global (pre-order) traversal, visible or not. }
function TSkiaVirtualTree.GetNext(ANode: PVirtualNode): PVirtualNode;
begin
  if ANode = nil then
    Exit(FRoot.FirstChild);
  if ANode.FirstChild <> nil then
    Exit(ANode.FirstChild);
  Result := ANode;
  while (Result <> nil) and (Result.NextSibling = nil) do
    Result := Result.Parent;
  if Result <> nil then
    Result := Result.NextSibling;
end;
{ Previous node in global (pre-order) traversal, visible or not. }
function TSkiaVirtualTree.GetPrevious(ANode: PVirtualNode): PVirtualNode;
begin
  if ANode = nil then
    Exit(GetLast);
  if ANode.PrevSibling <> nil then
  begin
    Result := ANode.PrevSibling;
    while Result.LastChild <> nil do
      Result := Result.LastChild;
  end
  else
    Result := ANode.Parent;
  if Result = FRoot then
    Result := nil;
end;

function TSkiaVirtualTree.GetLevel(ANode: PVirtualNode): Integer;
var
  LParent: PVirtualNode;
begin
  Result := 0;
  if ANode = nil then
    Exit;
  LParent := ANode.Parent;
  while (LParent <> nil) and (LParent <> FRoot) do
  begin
    Inc(Result);
    LParent := LParent.Parent;
  end;
end;

function TSkiaVirtualTree.HasChildren(ANode: PVirtualNode): Boolean;
begin
  Result := (ANode <> nil) and ((ANode.ChildCount > 0) or (vsHasChildren in ANode.States));
end;

function TSkiaVirtualTree.IsVisible(ANode: PVirtualNode): Boolean;
begin
  Result := (ANode <> nil) and (vsVisible in ANode.States);
end;
{ -------------------------------------------------------------------------- }
{ Selection                                                                   }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.ClearSelection;
var
  I: Integer;
begin
  if FSelectedList.Count = 0 then
    Exit;
  for I := 0 to FSelectedList.Count - 1 do
    Exclude(FSelectedList[I].States, vsSelected);
  FSelectedList.Clear;
  VisualChanged;
end;

procedure TSkiaVirtualTree.SelectAll;
var
  LNode: PVirtualNode;
begin
  if FRoot = nil then
    Exit;
  FTreeLock.Enter;
  try
    LNode := GetFirst;
    while LNode <> nil do
    begin
      AddToSelection(LNode);
      LNode := GetNext(LNode);
    end;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.SelectRange(AStartNode, AEndNode: PVirtualNode);
var
  LA, LB, I: Integer;
begin
  if (AStartNode = nil) or (AEndNode = nil) then
    Exit;
  FTreeLock.Enter;
  try
    LA := VisibleIndexOf(AStartNode);
    LB := VisibleIndexOf(AEndNode);
    if (LA < 0) or (LB < 0) then
      Exit;
    if LA > LB then
    begin
      I := LA;
      LA := LB;
      LB := I;
    end;
    ClearSelection;
    for I := LA to LB do
      AddToSelection(FVisibleNodes[I]);
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.ScrollIntoView(ANode: PVirtualNode; const ACenter: Boolean);
var
  LIndex: Integer;
  LTop, LBottom: Single;
begin
  if ANode = nil then
    Exit;
  FTreeLock.Enter;
  try
    if VisibleIndexOf(ANode) < 0 then
    begin
      // Reveal the node by expanding all of its ancestors.
      var LParent := ANode.Parent;
      while (LParent <> nil) and (LParent <> FRoot) do
      begin
        Include(LParent.States, vsExpanded);
        LParent := LParent.Parent;
      end;
      StructureChanged;
    end;
    LIndex := VisibleIndexOf(ANode);
    if LIndex < 0 then
      Exit;
    LTop := FVisibleY[LIndex];
    LBottom := LTop + ANode.NodeHeight;
    if ACenter then
      FTargetScrollY := LTop + ANode.NodeHeight / 2 - ViewHeight / 2
    else if LTop < FScrollY then
      FTargetScrollY := LTop - 4
    else if LBottom > FScrollY + ViewHeight then
      FTargetScrollY := LBottom - ViewHeight + 4
    else
      Exit;
    ScrollTargetChanged;
  finally
    FTreeLock.Leave;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Check states                                                                }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.ToggleCheck(ANode: PVirtualNode);
var
  LState: TCheckState;
begin
  if (ANode = nil) or (ANode.CheckType = ctNone) then
    Exit;
  case ANode.CheckType of
    ctCheckBox:
      if ANode.CheckState = csUnchecked then
        LState := csChecked
      else
        LState := csUnchecked;
    ctTriStateCheckBox:
      case ANode.CheckState of
        csUnchecked:
          LState := csChecked;
        csChecked:
          LState := csMixed;
      else
        LState := csUnchecked;
      end;
    ctRadioButton:
      if ANode.CheckState = csChecked then
        Exit // a radio button cannot be unchecked by clicking it
      else
        LState := csChecked;
  else
    Exit;
  end;
  SetCheckStateInternal(ANode, LState, True);
end;

procedure TSkiaVirtualTree.SetCheckStateInternal(ANode: PVirtualNode; const AState: TCheckState; const APropagate: Boolean);
var
  LAllowed: Boolean;
  LSibling: PVirtualNode;
begin
  if (ANode = nil) or (ANode.CheckType = ctNone) or (ANode.CheckState = AState) then
    Exit;
  LAllowed := True;
  if Assigned(FOnChecking) then
    FOnChecking(Self, ANode, LAllowed);
  if not LAllowed then
    Exit;

  ANode.CheckState := AState;

  if APropagate and (ANode.CheckType = ctRadioButton) and (AState = csChecked) then
  begin
    // Uncheck the other radio buttons of the same sibling group.
    LSibling := ANode.Parent;
    if LSibling <> nil then
      LSibling := LSibling.FirstChild
    else
      LSibling := FRoot.FirstChild;
    while LSibling <> nil do
    begin
      if (LSibling <> ANode) and (LSibling.CheckType = ctRadioButton) and (LSibling.CheckState <> csUnchecked) then
        LSibling.CheckState := csUnchecked;
      LSibling := LSibling.NextSibling;
    end;
  end;

  if APropagate and (ANode.CheckType in [ctCheckBox, ctTriStateCheckBox]) then
    PropagateCheckDown(ANode, AState);
  UpdateCheckUp(ANode.Parent);

  if Assigned(FOnChecked) then
    FOnChecked(Self, ANode, AState);
  VisualChanged;
end;

procedure TSkiaVirtualTree.PropagateCheckDown(ANode: PVirtualNode; const AState: TCheckState);
var
  LChild: PVirtualNode;
begin
  if ANode = nil then
    Exit;
  LChild := ANode.FirstChild;
  while LChild <> nil do
  begin
    if (LChild.CheckType in [ctCheckBox, ctTriStateCheckBox]) and (LChild.CheckState <> AState) then
    begin
      LChild.CheckState := AState;
      if Assigned(FOnChecked) then
        FOnChecked(Self, LChild, AState);
    end;
    PropagateCheckDown(LChild, AState);
    LChild := LChild.NextSibling;
  end;
end;

procedure TSkiaVirtualTree.UpdateCheckUp(ANode: PVirtualNode);
var
  LChild: PVirtualNode;
  LState: TCheckState;
begin
  if (ANode = nil) or (ANode = FRoot) then
    Exit;
  if not (ANode.CheckType in [ctCheckBox, ctTriStateCheckBox]) then
    Exit;
  if ANode.FirstChild = nil then
    Exit;
  LState := ANode.FirstChild.CheckState;
  LChild := ANode.FirstChild.NextSibling;
  while (LChild <> nil) and (LState <> csMixed) do
  begin
    if LChild.CheckState <> LState then
      LState := csMixed;
    LChild := LChild.NextSibling;
  end;
  if ANode.CheckState <> LState then
  begin
    ANode.CheckState := LState;
    if Assigned(FOnChecked) then
      FOnChecked(Self, ANode, LState);
  end;
  UpdateCheckUp(ANode.Parent);
end;
{ -------------------------------------------------------------------------- }
{ Bookmarks                                                                   }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.ToggleBookmark(ANode: PVirtualNode);
begin
  if (ANode = nil) or (ANode = FRoot) then
    Exit;
  FTreeLock.Enter;
  try
    if vsBookmarked in ANode.States then
      Exclude(ANode.States, vsBookmarked)
    else
      Include(ANode.States, vsBookmarked);
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
  NotifyActivity;
end;

procedure TSkiaVirtualTree.ClearBookmarks;
var
  LChanged: Boolean;

  procedure Walk(ANode: PVirtualNode);
  var
    LChild: PVirtualNode;
  begin
    if ANode = nil then
      Exit;
    if vsBookmarked in ANode.States then
    begin
      Exclude(ANode.States, vsBookmarked);
      LChanged := True;
    end;
    LChild := ANode.FirstChild;
    while LChild <> nil do
    begin
      Walk(LChild);
      LChild := LChild.NextSibling;
    end;
  end;

begin
  FTreeLock.Enter;
  try
    LChanged := False;
    Walk(FRoot);
  finally
    FTreeLock.Leave;
  end;
  // Always request a repaint: even without a changed bookmark the scrollbar
  // marker cache and any stale hint state must be rebuilt, and the request
  // itself is a no-op when nothing visible depends on it.
  VisualChanged;
  NotifyActivity;
end;

procedure TSkiaVirtualTree.JumpToNextBookmark(ABackward: Boolean);
var
  I, LIdx, LStart, LCount: Integer;
  LNode: PVirtualNode;
begin
  FTreeLock.Enter;
  try
    LCount := FVisibleNodes.Count;
    if LCount = 0 then
      Exit;
    LStart := VisibleIndexOf(FFocusedNode);
    if LStart < 0 then
      LStart := 0;
    for I := 1 to LCount do
    begin
      if ABackward then
        LIdx := ((LStart - I) mod LCount + LCount) mod LCount
      else
        LIdx := (LStart + I) mod LCount;
      LNode := FVisibleNodes[LIdx];
      if vsBookmarked in LNode.States then
      begin
        SetFocusedNode(LNode);
        ScrollIntoView(LNode, False);
        VisualChanged;
        NotifyActivity;
        Exit;
      end;
    end;
  finally
    FTreeLock.Leave;
  end;
end;
{ True when any visible row carries a bookmark; kept as a plain scan so the }
{ state can never dangle behind a second pointer list.                      }
function TSkiaVirtualTree.HasAnyBookmark: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to FVisibleNodes.Count - 1 do
    if vsBookmarked in FVisibleNodes[I].States then
      Exit(True);
end;

procedure TSkiaVirtualTree.ToggleNode(ANode: PVirtualNode);
begin
  if GetExpanded(ANode) then
    CollapseNode(ANode)
  else
    ExpandNode(ANode);
end;
{ -------------------------------------------------------------------------- }
{ Expand / collapse                                                           }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.ExpandNode(ANode: PVirtualNode);
var
  LAllowed: Boolean;
  LIndex: Integer;
  LHeight: Single;
begin
  if (ANode = nil) or (ANode = FRoot) or (vsExpanded in ANode.States) then
    Exit;
  if (ANode.ChildCount = 0) and (not (vsHasChildren in ANode.States)) then
    Exit;
  LAllowed := True;
  if Assigned(FOnExpanding) then
    FOnExpanding(Self, ANode, LAllowed);
  if not LAllowed then
    Exit;

  // Lazy loading: a node marked with vsHasChildren but without materialized
  // children gets its OnInitChildren call exactly once, right before the
  // expansion structure is rebuilt.
  if (ANode.ChildCount = 0) and (vsHasChildren in ANode.States) and Assigned(FOnInitChildren) then
  begin
    FOnInitChildren(Self, ANode, ANode.ChildCount);
    // vsHasChildren stays set even when the handler added nothing, so the
    // expander glyph keeps rendering; ChildCount drives the real structure.
  end;

  FTreeLock.Enter;
  try
    LIndex := VisibleIndexOf(ANode);
    Include(ANode.States, vsExpanded);
    StructureChanged;

    LHeight := ANode.TotalHeight - ANode.NodeHeight;
    if (LIndex >= 0) and (LHeight > 0) and (FUpdateCount = 0) and (FEffects.ExpandEffect <> eeNone) and (not (csDesigning in ComponentState)) then
    begin
      FExpandAnim.Active := True;
      FExpandAnim.Expanding := True;
      FExpandAnim.Node := ANode;
      FExpandAnim.AnchorY := FVisibleY[LIndex] + ANode.NodeHeight;
      FExpandAnim.Height := LHeight;
      FExpandAnim.Progress := 0;
      FExpandAnim.Duration := FEffects.AnimDuration;
      FExpandAnim.Image := nil;
      ANode.ExpandProgress := 0; // drives the expander rotation
    end;
  finally
    FTreeLock.Leave;
  end;
  RequestRender;
  if Assigned(FOnExpanded) then
    FOnExpanded(Self, ANode);
end;

procedure TSkiaVirtualTree.CollapseNode(ANode: PVirtualNode);
var
  LAllowed: Boolean;
  LIndex: Integer;
  LAnchorY, LHeight: Single;
  LRegion: TRectF;
  LSurface: ISkSurface;
begin
  if (ANode = nil) or (ANode = FRoot) or (not (vsExpanded in ANode.States)) then
    Exit;
  if ANode.ChildCount = 0 then
    Exit;
  LAllowed := True;
  if Assigned(FOnCollapsing) then
    FOnCollapsing(Self, ANode, LAllowed);
  if not LAllowed then
    Exit;

  FTreeLock.Enter;
  try
    // Snapshot the vanishing subtree before the structure changes.
    LIndex := VisibleIndexOf(ANode);
    LAnchorY := 0;
    LHeight := 0;
    LSurface := nil;
    if LIndex >= 0 then
    begin
      LAnchorY := FVisibleY[LIndex] + ANode.NodeHeight;
      LHeight := ANode.TotalHeight - ANode.NodeHeight;
      if (LHeight > 0) and (FUpdateCount = 0) and (FEffects.ExpandEffect <> eeNone) and (not (csDesigning in ComponentState)) then
      begin
        LRegion := RectF(0, LAnchorY - FScrollY + ContentTop, Width, LAnchorY - FScrollY + ContentTop + LHeight);
        LRegion.Intersect(RectF(0, ContentTop, Width, Height));
        if (LRegion.Height >= 1) and (LRegion.Width >= 1) then
          LSurface := CaptureRegionSurface(LRegion);
      end;
    end;

    if (FEditingNode <> nil) and HasAsParent(ANode, FEditingNode) then
      CommitEditor(True);
    Exclude(ANode.States, vsExpanded);
    StructureChanged;

    if (LHeight > 0) and (FUpdateCount = 0) and (FEffects.ExpandEffect <> eeNone) and (not (csDesigning in ComponentState)) then
    begin
      FExpandAnim.Active := True;
      FExpandAnim.Expanding := False;
      FExpandAnim.Node := ANode;
      FExpandAnim.AnchorY := LAnchorY;
      FExpandAnim.Height := LHeight;
      FExpandAnim.Progress := 0;
      FExpandAnim.Duration := FEffects.AnimDuration;
      ANode.ExpandProgress := 0; // drives the expander rotation (1 -> 0)
      if LSurface <> nil then
        FExpandAnim.Image := LSurface.MakeImageSnapshot
      else
        FExpandAnim.Image := nil;
    end;
  finally
    FTreeLock.Leave;
  end;
  RequestRender;
  if Assigned(FOnCollapsed) then
    FOnCollapsed(Self, ANode);
end;

procedure TSkiaVirtualTree.FullExpand;
var
  LNode: PVirtualNode;
begin
  BeginUpdate;
  try
    FTreeLock.Enter;
    try
      LNode := GetFirst;
      while LNode <> nil do
      begin
        if LNode.ChildCount > 0 then
          Include(LNode.States, vsExpanded);
        LNode := GetNext(LNode);
      end;
    finally
      FTreeLock.Leave;
    end;
  finally
    EndUpdate;
  end;
  StructureChanged;
end;

procedure TSkiaVirtualTree.FullCollapse;
var
  LNode: PVirtualNode;
begin
  BeginUpdate;
  try
    FTreeLock.Enter;
    try
      LNode := GetFirst;
      while LNode <> nil do
      begin
        Exclude(LNode.States, vsExpanded);
        LNode := GetNext(LNode);
      end;
    finally
      FTreeLock.Leave;
    end;
  finally
    EndUpdate;
  end;
  StructureChanged;
end;
{ -------------------------------------------------------------------------- }
{ Sorting                                                                     }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.CompareNodes(ANode1, ANode2: PVirtualNode; const AColumn: Integer): Integer;
begin
  Result := 0;
  if Assigned(FOnCompareNodes) then
    FOnCompareNodes(Self, ANode1, ANode2, AColumn, Result)
  else
    Result := CompareText(GetNodeText(ANode1, AColumn), GetNodeText(ANode2, AColumn));
end;
{ Stable merge sort over a child chain; returns the new chain head. }
function TSkiaVirtualTree.SortSiblings(AHead: PVirtualNode; const AColumn: Integer; const ADescending: Boolean): PVirtualNode;

  function Compare(const ANode1, ANode2: PVirtualNode): Boolean;
  var
    LResult: Integer;
  begin
    LResult := CompareNodes(ANode1, ANode2, AColumn);
    if ADescending then
      LResult := -LResult;
    Result := LResult <= 0; // <= keeps the sort stable
  end;

  function Merge(A, B: PVirtualNode): PVirtualNode;
  var
    LHead, LTail, LNext: PVirtualNode;
  begin
    LHead := nil;
    LTail := nil;
    while (A <> nil) and (B <> nil) do
    begin
      if Compare(A, B) then
      begin
        LNext := A;
        A := A.NextSibling;
      end
      else
      begin
        LNext := B;
        B := B.NextSibling;
      end;
      if LHead = nil then
      begin
        LHead := LNext;
        LTail := LNext;
        LTail.PrevSibling := nil;
      end
      else
      begin
        LTail.NextSibling := LNext;
        LNext.PrevSibling := LTail;
        LTail := LNext;
      end;
    end;
    if A <> nil then
    begin
      if LTail = nil then
        LHead := A
      else
      begin
        LTail.NextSibling := A;
        A.PrevSibling := LTail;
      end;
    end
    else if B <> nil then
    begin
      if LTail = nil then
        LHead := B
      else
      begin
        LTail.NextSibling := B;
        B.PrevSibling := LTail;
      end;
    end;
    Result := LHead;
  end;

var
  LSlow, LFast, LHalf: PVirtualNode;
begin
  if (AHead = nil) or (AHead.NextSibling = nil) then
    Exit(AHead);
  // Split the chain in the middle (slow/fast runners).
  LSlow := AHead;
  LFast := AHead.NextSibling;
  while (LFast <> nil) and (LFast.NextSibling <> nil) do
  begin
    LSlow := LSlow.NextSibling;
    LFast := LFast.NextSibling.NextSibling;
  end;
  LHalf := LSlow.NextSibling;
  LSlow.NextSibling := nil;
  LHalf.PrevSibling := nil;
  Result := Merge(SortSiblings(AHead, AColumn, ADescending), SortSiblings(LHalf, AColumn, ADescending));
end;

procedure TSkiaVirtualTree.SortTree(AColumn: Integer; ADirection: TSortDirection; const ARecursive: Boolean; const AAddToExisting: Boolean);
var
  I: Integer;

  procedure SortLevel(AParent: PVirtualNode);
  var
    LChild, LLast: PVirtualNode;
    LIndex: Integer;
  begin
    if (AParent = nil) or (AParent.FirstChild = nil) then
      Exit;
    AParent.FirstChild := SortSiblings(AParent.FirstChild, AColumn, ADirection = sdDescending);
    LChild := AParent.FirstChild;
    LChild.PrevSibling := nil;
    LLast := nil;
    LIndex := 0;
    while LChild <> nil do
    begin
      LChild.Index := LIndex;
      Inc(LIndex);              // keep siblings consecutively indexed
      LChild.PrevSibling := LLast;
      LLast := LChild;
      if ARecursive then
        SortLevel(LChild);
      LChild := LChild.NextSibling;
    end;
    AParent.LastChild := LLast;
  end;

begin
  if ADirection = sdNone then
    Exit;
  if AColumn >= FColumns.Count then
    Exit;
  FTreeLock.Enter;
  try
    for I := 0 to FColumns.Count - 1 do
    begin
      if I = AColumn then
        FColumns[I].SortDirection := ADirection
      else if not AAddToExisting then
        // Single-column sort: every other column drops its glyph.
        FColumns[I].SortDirection := sdNone;
      // AAddToExisting keeps the other columns' SortDirection untouched so
      // their glyphs stay visible as secondary sort keys.
    end;
    SortLevel(FRoot);
    StructureChanged;
  finally
    FTreeLock.Leave;
  end;
end;
{ Measures the widest cell content of a column and applies it as the new }
{ column width (double-click on a header resize edge calls this).         }
procedure TSkiaVirtualTree.AutoFitColumn(AColumn: Integer);
var
  I, LRows: Integer;
  LWidth, LMax: Single;
  LText: string;
begin
  if (AColumn < 0) or (AColumn >= FColumns.Count) then
    Exit;
  FTreeLock.Enter;
  try
    EnsureFonts;
    LMax := FFont.MeasureText(FColumns[AColumn].Text) + 3 * SKTREE_CELL_HPADDING + 20;
    LRows := Min(FVisibleNodes.Count, 300);
    for I := 0 to LRows - 1 do
    begin
      LText := GetNodeText(FVisibleNodes[I], AColumn);
      if LText = '' then
        Continue;
      LWidth := FFont.MeasureText(LText) + 2 * SKTREE_CELL_HPADDING + 4;
      if AColumn = FMainColumn then
        LWidth := LWidth + 8 + (FVisibleLevels[I] + 1) * FIndentWidth + SKTREE_TOGGLE_AREA + SKTREE_CHECK_AREA + IfThen(FShowIcons, SKTREE_ICON_AREA, 0);
      if LWidth > LMax then
        LMax := LWidth;
    end;
    FColumns[AColumn].Width := EnsureRange(LMax, FColumns[AColumn].MinWidth, FColumns[AColumn].MaxWidth);
  finally
    FTreeLock.Leave;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Scrolling internals                                                        }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.SetScrollPos(const AX, AY: Single);
var
  LOldY, LOldX: Single;
begin
  FTreeLock.Enter;
  try
    LOldX := FScrollX;
    LOldY := FScrollY;
    FTargetScrollY := EnsureRange(AY, 0, MaxScrollY);
    FTargetScrollX := EnsureRange(AX, 0, MaxScrollX);
    FScrollY := FTargetScrollY;
    FScrollX := FTargetScrollX;
    FScrollVelY := 0;
    FScrollVelX := 0;
    MarkScrollbarUse;
    if not SameValue(LOldX, FScrollX) or not SameValue(LOldY, FScrollY) then
    begin
      if Assigned(FOnScroll) then
        FOnScroll(Self, FScrollX, FScrollY);
    end;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.ScrollTargetChanged;
begin
  FTargetScrollY := EnsureRange(FTargetScrollY, 0, MaxScrollY);
  FTargetScrollX := EnsureRange(FTargetScrollX, 0, MaxScrollX);
  MarkScrollbarUse;
end;

procedure TSkiaVirtualTree.MarkScrollbarUse;
begin
  FScrollbarUseStamp := FAnimClock;
  if FScrollbarAlpha < 1 then
    FScrollbarAlpha := 1;
end;
{ -------------------------------------------------------------------------- }
{ Incremental search                                                         }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.SearchKeyPressed(const AKeyChar: Char);
var
  LHandled: Boolean;
  LNode: PVirtualNode;
begin
  if Ord(AKeyChar) < 32 then
    Exit;
  if (FSearchText <> '') and (FAnimClock - FSearchStamp > SKTREE_SEARCH_TIMEOUT) then
    FSearchText := '';
  FSearchText := FSearchText + AKeyChar;
  FSearchStamp := FAnimClock;

  LHandled := False;
  LNode := nil;
  if Assigned(FOnIncrementalSearch) then
    FOnIncrementalSearch(Self, FSearchText, LNode, LHandled);
  if not LHandled then
    LNode := FindSearchMatch(FSearchText);
  if LNode <> nil then
  begin
    SetFocusedNode(LNode);
    ScrollIntoView(LNode, False);
  end;
  VisualChanged;
end;

function TSkiaVirtualTree.FindSearchMatch(const AText: string): PVirtualNode;
var
  I, LIdx, LStart, LCount: Integer;
  LNode: PVirtualNode;
  { The type-ahead matches when the text of any visible column starts with }
  { the typed characters, so searching reaches secondary columns too.     }

  function NodeMatches(ANode: PVirtualNode): Boolean;
  var
    LCol: Integer;
  begin
    if FColumns.Count = 0 then
      Exit(StartsText(AText, GetNodeText(ANode, -1)));
    for LCol := 0 to FColumns.Count - 1 do
      if (coVisible in FColumns[LCol].Options) and StartsText(AText, GetNodeText(ANode, LCol)) then
        Exit(True);
    Result := False;
  end;

begin
  Result := nil;
  LCount := FVisibleNodes.Count;
  if (LCount = 0) or (AText = '') then
    Exit;
  LStart := VisibleIndexOf(FFocusedNode);
  if LStart < 0 then
    LStart := 0;
  for I := 1 to LCount do
  begin
    LIdx := (LStart + I) mod LCount;
    LNode := FVisibleNodes[LIdx];
    if NodeMatches(LNode) then
      Exit(LNode);
  end;
end;
{ F3 continuation of the type-ahead / filter: cycles the visible rows whose }
{ text starts with the running search or, without one, with the active      }
{ FilterText. ABackward walks the cycle in reverse; the jump scrolls the    }
{ hit smoothly into view.                                                   }
procedure TSkiaVirtualTree.JumpToNextSearchMatch(const ABackward: Boolean);
var
  LNeedle: string;
  I, LIdx, LStart, LCount: Integer;
  LNode: PVirtualNode;

  function NodeMatches(ANode: PVirtualNode): Boolean;
  var
    LCol: Integer;
  begin
    if FColumns.Count = 0 then
      Exit(StartsText(LNeedle, GetNodeText(ANode, -1)));
    for LCol := 0 to FColumns.Count - 1 do
      if (coVisible in FColumns[LCol].Options) and StartsText(LNeedle, GetNodeText(ANode, LCol)) then
        Exit(True);
    Result := False;
  end;

begin
  FTreeLock.Enter;
  try
    if FSearchText <> '' then
      LNeedle := FSearchText
    else
      LNeedle := FFilterText;
    if LNeedle = '' then
      Exit;
    LCount := FVisibleNodes.Count;
    if LCount = 0 then
      Exit;
    LStart := VisibleIndexOf(FFocusedNode);
    if LStart < 0 then
      LStart := 0;
    for I := 1 to LCount do
    begin
      if ABackward then
        LIdx := ((LStart - I) mod LCount + LCount) mod LCount
      else
        LIdx := (LStart + I) mod LCount;
      LNode := FVisibleNodes[LIdx];
      if NodeMatches(LNode) then
      begin
        SetFocusedNode(LNode);
        ScrollIntoView(LNode, False);
        VisualChanged;
        Exit;
      end;
    end;
  finally
    FTreeLock.Leave;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Mouse input                                                                 }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.HandlePointerDown(Button: TMouseButton; Shift: TShiftState; X, Y: Single);
var
  LNode: PVirtualNode;
  LColumn: Integer;
  LInToggle, LInCheck: Boolean;
  LColumnIndex: Integer;
  LDbl: Boolean;
  LIndex: Integer;
  LAccept, LOnEdge: Boolean;
begin
  if not Enabled then
    Exit;
  {$IFDEF SKVT_FMX}
  if CanFocus and (not IsFocused) then
    SetFocus;
  {$ELSE}
  if CanFocus and (not Focused) then
    SetFocus;
  {$ENDIF}
  FTreeLock.Enter;
  try
    // 0) The header visibility popup swallows every click while open.
    if FMenuVisible then
    begin
      if Button = TMouseButton.mbLeft then
      begin
        FMenuHotIndex := HeaderMenuEntryAt(X, Y);
        if (FMenuHotIndex >= 0) and (FMenuHotIndex < FColumns.Count) and (FMenuHotIndex <> FMainColumn) then
        begin
          // Toggle this column's visibility; the main column never hides.
          if coVisible in FColumns[FMenuHotIndex].Options then
            FColumns[FMenuHotIndex].Options := FColumns[FMenuHotIndex].Options - [coVisible]
          else
            FColumns[FMenuHotIndex].Options := FColumns[FMenuHotIndex].Options + [coVisible];
        end;
      end;
      // Any click closes the popup afterwards (toggle-then-close / dismiss).
      CloseHeaderMenu;
      Exit;
    end;

    // 0b) While the combo popup is open it owns every click: inside picks
    //     the entry under the cursor, outside dismisses without committing.
    if FComboVisible then
    begin
      if Button = TMouseButton.mbLeft then
      begin
        LIndex := ComboEntryAt(X, Y);
        if LIndex >= 0 then
        begin
          FComboHotIndex := LIndex;
          CloseComboPopup(True);
        end
        else
          CloseComboPopup(False);
        FLastClickNode := nil;
        FLastClickColumn := -1;
      end
      else
        CloseComboPopup(False);
      Exit;
    end;

    FMouseIsDown := (Button = TMouseButton.mbLeft);
    FMouseDownPos := PointF(X, Y);
    FLastMousePos := PointF(X, Y);
    // Any click dismisses the hint immediately; a press can also start a
    // completely different interaction, so the delay timer must restart.
    ResetHint;

    // 1) Overlay scrollbars have priority over everything else.
    FBarDragKind := bkNone;
    if FShowScrollBars and (Button = TMouseButton.mbLeft) then
      FBarDragKind := HitTestScrollbar(X, Y);
    if FBarDragKind <> bkNone then
    begin
      if FBarDragKind = bkVertical then
      begin
        FBarDragStart := Y;
        FBarDragScrollStart := FScrollY;
      end
      else
      begin
        FBarDragStart := X;
        FBarDragScrollStart := FScrollX;
      end;
      FMouseCapture := True;
      Exit;
    end;

    // 1b) A click on a bookmark / match tick inside the scrollbar track
    //     (tested against the fanned-out display positions, so a hovered
    //     cluster resolves to exactly the tick under the cursor) scrolls
    //     its row into view and focuses it.
    if Button = TMouseButton.mbLeft then
    begin
      LIndex := TrackTickAt(X, Y);
      if LIndex >= 0 then
      begin
        LNode := FTrackTicks[LIndex].Node;
        SetFocusedNode(LNode);
        ScrollIntoView(LNode, False);
        VisualChanged;
        Exit;
      end;
    end;

    // 2) Header interactions: column press, resize and reorder. A right
    //    click anywhere in the header opens the column-visibility popup
    //    unless OnNodeContextPopup claims the click first.
    if FHeaderVisible and (Y < FHeaderHeight) then
    begin
      if Button = TMouseButton.mbRight then
      begin
        // The caller's menu wins when it marks the click handled; otherwise
        // the built-in visibility popup takes over. HeaderHitTest keeps its
        // index when nothing is hit (empty header / gap right of the last
        // column), so the resolved column can legitimately stay -1.
        LColumnIndex := -1;
        LOnEdge := False;
        if HeaderHitTest(X, LColumnIndex, LOnEdge) then
          FContextColumn := LColumnIndex
        else
          FContextColumn := -1;
        FContextNode := nil;
        if Assigned(FOnNodeContextPopup) then
        begin
          LAccept := False;
          FOnNodeContextPopup(Self, nil, FContextColumn, PointF(X, Y), PointerToScreen(PointF(X, Y)), LAccept);
          if LAccept then
          begin
            VisualChanged;
            Exit;
          end;
        end;
        // Pure-Skia popup: anchor at the cursor, flipped back inside the
        // control by HeaderMenuRect. No TPopupMenu / LocalToScreen needed.
        FMenuAnchor := PointF(Min(Max(4, X), Max(4, Width - 184)), Min(FHeaderHeight + 2, Max(4, Height - 4 - 40)));
        FMenuVisible := True;
        FMenuHotIndex := -1;
        VisualChanged;
        Exit;
      end;
      if Button <> TMouseButton.mbLeft then
        Exit;
      LOnEdge := False;
      if not HeaderHitTest(X, LColumnIndex, LOnEdge) then
        Exit;
      if LColumnIndex < 0 then
        Exit;
      LDbl := (FLastClickNode = nil) and (FLastClickColumn = LColumnIndex) and (StampToSeconds(NowStamp) - StampToSeconds(FLastMouseDownStamp) < 0.45);
      if LOnEdge then
      begin
        if LDbl and (coResizable in FColumns[LColumnIndex].Options) then
        begin
          // Double-click on a resize edge: auto-fit the column width.
          AutoFitColumn(LColumnIndex);
          FLastClickColumn := -1;
          VisualChanged;
          Exit;
        end;
        FLastClickNode := nil;
        FLastClickColumn := LColumnIndex;
        FLastMouseDownStamp := NowStamp;
        FHeaderResizeIndex := LColumnIndex;
        FHeaderResizeStartX := X;
        FHeaderResizeStartWidth := FColumns[LColumnIndex].Width;
        FMouseCapture := True;
        VisualChanged;
        Exit;
      end;
      if LDbl then
      begin
        FLastClickColumn := -1;
        if Assigned(FOnHeaderDblClick) then
          FOnHeaderDblClick(Self, LColumnIndex, Button, Shift, PointF(X, Y));
        VisualChanged;
        Exit;
      end;
      FLastClickNode := nil;
      FLastClickColumn := LColumnIndex;
      FLastMouseDownStamp := NowStamp;
      FHeaderPressedIndex := LColumnIndex;
      FHeaderDragStart := PointF(X, Y);
      FHeaderInsertIndex := LColumnIndex;
      FMouseCapture := True;
      VisualChanged;
      Exit;
    end;

    // 3) Rows area.
    if GetHitInfo(X, Y, LNode, LColumn, LInToggle, LInCheck) and (LNode <> nil) then
    begin
      FHotNode := LNode;
      FHotColumn := LColumn;
      if Button <> TMouseButton.mbLeft then
      begin
        if Button = TMouseButton.mbRight then
        begin
          // Focus the hit row first (when not selected yet) so both the
          // popup handler and the menu click handlers see a consistent
          // selection / focus state, then hand the click to the caller.
          if not GetSelected(LNode) then
          begin
            ClearSelection;
            AddToSelection(LNode);
            FFocusedNode := LNode;
            FAnchorNode := LNode;
            if Assigned(FOnChange) then
              FOnChange(Self, LNode);
          end;
          FContextNode := LNode;
          FContextColumn := LColumn;
          if Assigned(FOnNodeContextPopup) then
          begin
            LAccept := False;
            FOnNodeContextPopup(Self, LNode, LColumn, PointF(X, Y), PointerToScreen(PointF(X, Y)), LAccept);
          end;
        end;
        VisualChanged;
        Exit;
      end;

      // Double-click: parents toggle (expand/collapse), leaves open the inline
      // editor. A slow second click also edits a node (classic TreeView split
      // of "double-click toggles, slow re-click renames").
      LDbl := (LNode = FLastClickNode) and (LColumn = FLastClickColumn);
      if LDbl and (StampToSeconds(NowStamp) - StampToSeconds(FLastMouseDownStamp) < 0.45) then
      begin
        FLastClickNode := nil;
        FLastClickColumn := -1;
        if (not LInToggle) and (not LInCheck) then
        begin
          if HasChildren(LNode) then
            ToggleNode(LNode) // expand / collapse instead of editing
          else
            EditNode(LNode, LColumn);
        end;
        VisualChanged;
        Exit;
      end
      else if LDbl and (not LInToggle) and (not LInCheck) and (not FReadOnly) then
      begin
        // Slow second click on the very same cell: open the editor.
        FLastClickNode := nil;
        FLastClickColumn := -1;
        EditNode(LNode, LColumn);
        VisualChanged;
        Exit;
      end;
      FLastClickNode := LNode;
      FLastClickColumn := LColumn;
      FLastMouseDownStamp := NowStamp;

      if LInToggle and HasChildren(LNode) then
      begin
        ToggleNode(LNode);
        VisualChanged;
        Exit;
      end;
      if LInCheck and (LNode.CheckType <> ctNone) then
      begin
        ToggleCheck(LNode);
        VisualChanged;
        Exit;
      end;

      // Cell-type interactions (left button only, not on toggle/check zones).
      if (Button = TMouseButton.mbLeft) and (not LInToggle) and (not LInCheck) and (LColumn >= 0) and (LColumn < FColumns.Count) then
      begin
        case CellTypeOf(FColumns[LColumn]) of
          sctDropDown:
            begin
              // Any click inside the cell opens the picker popup (the
              // chevron button is the visual affordance, the whole cell is
              // the target - generous hit areas, no pixel hunting).
              FFocusedNode := LNode;
              OpenComboPopup(LNode, LColumn);
              VisualChanged;
              Exit;
            end;
          sctRating:
            begin
              if not FReadOnly then
              begin
                FHotCellPartIndex := RatingHitPart(LNode, LColumn, X, Y);
                if FHotCellPartIndex >= 0 then
                begin
                  ApplyCellRating(LNode, LColumn, FHotCellPartIndex + 1);
                  VisualChanged;
                  Exit;
                end;
              end;
            end;
          sctProgress:
            begin
              if Assigned(FOnCellProgressClick) then
              begin
                LIndex := ProgressPercentAt(LNode, LColumn, X);
                if LIndex >= 0 then
                begin
                  LAccept := True;
                  FOnCellProgressClick(Self, LNode, LColumn, LIndex, LAccept);
                  VisualChanged;
                  Exit;
                end;
              end;
            end;
          sctToolbar:
            begin
              FHotCellPartIndex := ToolbarHitPart(LNode, LColumn, X, Y);
              if FHotCellPartIndex >= 0 then
              begin
                if Assigned(FOnCellButtonClick) then
                  FOnCellButtonClick(Self, LNode, LColumn, FColumns[LColumn].ToolbarItems[FHotCellPartIndex].ID);
                VisualChanged;
                Exit;
              end;
            end;
        end;
      end;

      // Selection logic (click / ctrl-click / shift-click).
      if (ssCtrl in Shift) and FMultiSelect then
      begin
        if GetSelected(LNode) then
          RemoveFromSelection(LNode)
        else
          AddToSelection(LNode);
        FAnchorNode := LNode;
        FFocusedNode := LNode;
        if Assigned(FOnChange) then
          FOnChange(Self, LNode);
        FPossibleDrag := True;
      end
      else if (ssShift in Shift) and FMultiSelect and (FAnchorNode <> nil) then
      begin
        SelectRange(FAnchorNode, LNode);
        FFocusedNode := LNode;
        if Assigned(FOnChange) then
          FOnChange(Self, LNode);
        FPossibleDrag := False;
      end
      else
      begin
        if FMultiSelect and GetSelected(LNode) then
          FPossibleDrag := True // keep the selection until the mouse comes up
        else
        begin
          if (FSelectedList.Count > 0) and (not GetSelected(LNode)) then
            ClearSelection;
          AddToSelection(LNode);
          FPossibleDrag := True;
        end;
        FFocusedNode := LNode;
        FAnchorNode := LNode;
        if Assigned(FOnChange) then
          FOnChange(Self, LNode);
      end;
      FDragStartPos := PointF(X, Y);
    end
    else if Button = TMouseButton.mbLeft then
    begin
      // Click on empty space clears the selection.
      if not (ssCtrl in Shift) then
        ClearSelection;
      FLastClickNode := nil;
      FLastClickColumn := -1;
    end
    else if Button = TMouseButton.mbRight then
    begin
      // Right click on the free area below the last row / outside any
      // column: no row to focus, but the caller may still want a popup.
      FContextNode := nil;
      FContextColumn := -1;
      if Assigned(FOnNodeContextPopup) then
      begin
        LAccept := False;
        FOnNodeContextPopup(Self, nil, -1, PointF(X, Y), PointerToScreen(PointF(X, Y)), LAccept);
      end;
    end;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.HandlePointerMove(Shift: TShiftState; X, Y: Single);
var
  LNode: PVirtualNode;
  LColumn: Integer;
  LInToggle, LInCheck: Boolean;
  LThumbLen, LTrackLen: Single;
  LIndex, I, LCenters: Integer;
  LOnEdge: Boolean;
begin
  FLastMousePos := PointF(X, Y);
  if not Enabled then
    Exit;

  // 1) Active internal node drag.
  if FDragActive then
  begin
    UpdateDragState(X, Y);
    Exit;
  end;

  // 2) Column resize drag.
  if FHeaderResizeIndex >= 0 then
  begin
    FTreeLock.Enter;
    try
      if FHeaderResizeIndex < FColumns.Count then
        FColumns[FHeaderResizeIndex].Width := FHeaderResizeStartWidth + (X - FHeaderResizeStartX);
    finally
      FTreeLock.Leave;
    end;
    Exit;
  end;

  // 3) Column reorder drag (armed after passing the drag threshold).
  FTreeLock.Enter;
  try
    if (FHeaderPressedIndex >= 0) and FMouseIsDown and (FHeaderDragIndex < 0) and (FHeaderPressedIndex < FColumns.Count) and (coDraggable in FColumns[FHeaderPressedIndex].Options) then
    begin
      if (Abs(X - FHeaderDragStart.X) > SKTREE_DRAG_THRESHOLD) or (Abs(Y - FHeaderDragStart.Y) > SKTREE_DRAG_THRESHOLD) then
        FHeaderDragIndex := FHeaderPressedIndex;
    end;
    if FHeaderDragIndex >= 0 then
    begin
      // Insertion position = number of visible columns whose center lies
      // left of the cursor (screen positions with FixedColumns pinning).
      LCenters := 0;
      for I := 0 to FColumns.Count - 1 do
      begin
        if not (coVisible in FColumns[I].Options) then
          Continue;
        if X > ColumnScreenLeft(I) + FColumns[I].Width / 2 then
          Inc(LCenters);
      end;
      if LCenters <> FHeaderInsertIndex then
        FHeaderInsertIndex := LCenters;
      VisualChanged;
      Exit;
    end;


    // 4) Scrollbar thumb drag.
    if FBarDragKind = bkVertical then
    begin
      if MaxScrollY > 0 then
      begin
        LThumbLen := Max(SKTREE_SCROLLBAR_MIN_THUMB, ViewHeight * ViewHeight / Max(1, ContentHeight));
        LTrackLen := Max(1, ViewHeight - LThumbLen);
        SetScrollPos(FScrollX, FBarDragScrollStart + (Y - FBarDragStart) * (MaxScrollY / LTrackLen));
      end;
      Exit;
    end;
    if FBarDragKind = bkHorizontal then
    begin
      if MaxScrollX > 0 then
      begin
        LThumbLen := Max(SKTREE_SCROLLBAR_MIN_THUMB, Width * Width / Max(1, ContentWidth));
        LTrackLen := Max(1, Width - LThumbLen);
        SetScrollPos(FBarDragScrollStart + (X - FBarDragStart) * (MaxScrollX / LTrackLen), FScrollY);
      end;
      Exit;
    end;

    // 5) Arm the internal node drag after the mouse moved far enough.
    if FMouseIsDown and FPossibleDrag and (FFocusedNode <> nil) then
    begin
      if (Abs(X - FDragStartPos.X) > SKTREE_DRAG_THRESHOLD) or (Abs(Y - FDragStartPos.Y) > SKTREE_DRAG_THRESHOLD) then
      begin
        TryBeginDrag(X, Y);
        Exit;
      end;
    end;

    // 6) Hot tracking (rows, header, footer) + resize-edge cursor.
    // The visibility popup and the combo popup capture the cursor while open.
    if FComboVisible then
    begin
      LIndex := ComboEntryAt(X, Y);
      if LIndex <> FComboHotIndex then
      begin
        FComboHotIndex := LIndex;
        VisualChanged;
      end;
    end
    else if FMenuVisible then
    begin
      LIndex := HeaderMenuEntryAt(X, Y);
      if LIndex <> FMenuHotIndex then
      begin
        FMenuHotIndex := LIndex;
        VisualChanged;
      end;
    end
    else if GetHitInfo(X, Y, LNode, LColumn, LInToggle, LInCheck) and (LNode <> nil) then
    begin
      if (LNode <> FHotNode) or (LColumn <> FHotColumn) or (LInToggle <> FHotInToggle) or (LInCheck <> FHotInCheck) or (FHotCellPartIndex <> CellPartAt(LNode, LColumn, LInToggle, LInCheck, X, Y)) then
      begin
        if Assigned(FOnHotChange) then
          FOnHotChange(Self, FHotNode, LNode);
        FHotNode := LNode;
        FHotColumn := LColumn;
        FHotInToggle := LInToggle;
        FHotInCheck := LInCheck;
        FHotColumnIndex := LColumn;
        FHotCellPartIndex := CellPartAt(LNode, LColumn, LInToggle, LInCheck, X, Y);
        if FHotCellPartIndex >= 0 then
        begin
          if Assigned(FOnCellButtonHot) and (CellTypeOf(FColumns[LColumn]) = sctToolbar) then
            FOnCellButtonHot(Self, LNode, LColumn, FColumns[LColumn].ToolbarItems[FHotCellPartIndex].ID);
        end;
        if FHotTrack then
          VisualChanged;
      end;
    end
    else if (FHotNode <> nil) or (FHotColumn <> -1) then
    begin
      if Assigned(FOnHotChange) then
        FOnHotChange(Self, FHotNode, nil);
      FHotNode := nil;
      FHotColumn := -1;
      FHotColumnIndex := -1;
      FHotInToggle := False;
      FHotInCheck := False;
      FHotCellPartIndex := -1;
    end;

    // Header hover (existing FHeaderHotIndex) + footer cell hover.
    LIndex := -1;
    if (not FMenuVisible) and FHeaderVisible and (Y < FHeaderHeight) then
    begin
      LInToggle := False;
      if not HeaderHitTest(X, LIndex, LInToggle) then
        LIndex := -1;
      if LIndex <> FHeaderHotIndex then
        FHeaderHotIndex := LIndex;
      FHotHeaderIndex := LIndex;
    end
    else if FHeaderHotIndex <> -1 then
    begin
      FHeaderHotIndex := -1;
      FHotHeaderIndex := -1;
    end;

    if (not FMenuVisible) and FooterVisible and (Y >= FooterTop) then
    begin
      HitTestFooter(X, Y, LColumn);
      if (FHotFooterColumn <> LColumn) or (not FHotFooter) then
      begin
        FHotFooter := True;
        FHotFooterColumn := LColumn;
        if FHotTrack then
          VisualChanged;
      end;
    end
    else if FHotFooter then
    begin
      FHotFooter := False;
      FHotFooterColumn := -1;
      if FHotTrack then
        VisualChanged;
    end;

    // Interactive resize cursor: over an edge or while resizing.
    FHotResizeIndex := -1;
    if (FHeaderResizeIndex >= 0) then
      SetTreeCursor(SKVT_CURSOR_SIZEWE)
    else if FHeaderVisible and (Y < FHeaderHeight) and HeaderHitTest(X, LIndex, LOnEdge) and LOnEdge then
    begin
      SetTreeCursor(SKVT_CURSOR_SIZEWE);
      FHotResizeIndex := LIndex;
    end
    else
      SetTreeCursor(SKVT_CURSOR_DEFAULT);

    // 7) Scrollbar hover (grows the bars while the mouse is over them).
    if FShowScrollBars then
      LIndex := Ord(HitTestScrollbar(X, Y))
    else
      LIndex := Ord(bkNone);
    if LIndex <> Ord(FHoverBarKind) then
    begin
      FHoverBarKind := TSkScrollbarDragKind(LIndex);
      if (FHoverBarKind <> bkNone) or (FBarDragKind = bkNone) then
        MarkScrollbarUse;
    end;

    // 7b) Bookmark / match marker lane: arm the fisheye fan-out while the
    //     cursor is near the ticks and track the tick under it for the
    //     caption tooltip. The eased fan itself animates in StepAnimations.
    UpdateTrackMarkerHover(X, Y);

    // 8) Custom hints: resolve the hover target (cell, header, footer, tick)
    //    and run / restart the delay timer. The reveal animates on the worker.
    UpdateHintHover(X, Y);
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.HandlePointerUp(Button: TMouseButton; Shift: TShiftState; X, Y: Single);
var
  LOldIndex, LNewIndex, I: Integer;
  LTargetIndex, LVisIdx: Integer;
  LMainItem, LItem: TSkiaTreeColumn;
  LSortDirection: TSortDirection;
begin
  FMouseIsDown := False;
  FMouseCapture := False;
  FPossibleDrag := False;
  // The mouse-up of the click that opened the combo popup must not be
  // interpreted by anything else (it already served its purpose).
  if FComboWasCaptured then
  begin
    FComboWasCaptured := False;
    Exit;
  end;

  if FDragActive then
  begin
    EndDrag(True);
    Exit;
  end;

  if FBarDragKind <> bkNone then
  begin
    FTreeLock.Enter;
    FBarDragKind := bkNone;
    FTreeLock.Leave;
    Exit;
  end;

  if FHeaderResizeIndex >= 0 then
  begin
    FTreeLock.Enter;
    try
      LOldIndex := FHeaderResizeIndex;
      FHeaderResizeIndex := -1;
    finally
      FTreeLock.Leave;
    end;
    if Assigned(FOnColumnResized) then
      FOnColumnResized(Self, LOldIndex);
    VisualChanged;
    Exit;
  end;

  if FHeaderDragIndex >= 0 then
  begin
    FTreeLock.Enter;
    try
      LItem := FColumns[FHeaderDragIndex];
      if FMainColumn < FColumns.Count then
        LMainItem := FColumns[FMainColumn]
      else
        LMainItem := nil;
      LOldIndex := FHeaderDragIndex;
      if (FHeaderInsertIndex >= 0) and (FHeaderInsertIndex <> FHeaderDragIndex) and (FHeaderInsertIndex <= FColumns.Count) then
      begin
        // FHeaderInsertIndex counts *visible* columns (see MouseMove). Map it
        // back onto the collection index of the visible column at that
        // position so hidden columns keep their place and the drop lands
        // where the insertion line was drawn.
        LTargetIndex := -1;
        LVisIdx := 0;
        for I := 0 to FColumns.Count - 1 do
        begin
          if not (coVisible in FColumns[I].Options) then
            Continue;
          if LVisIdx = FHeaderInsertIndex then
          begin
            LTargetIndex := I;
            Break;
          end;
          Inc(LVisIdx);
        end;
        // Past the last visible column: drop after the last visible one.
        if LTargetIndex < 0 then
        begin
          LTargetIndex := FColumns.Count - 1;
          for I := FColumns.Count - 1 downto 0 do
            if coVisible in FColumns[I].Options then
            begin
              LTargetIndex := I;
              Break;
            end;
        end;
        LItem.Index := LTargetIndex;
      end;
      // Keep the main column reference stable across the reorder.
      if LMainItem <> nil then
        for I := 0 to FColumns.Count - 1 do
          if FColumns[I] = LMainItem then
          begin
            FMainColumn := I;
            Break;
          end;
      LNewIndex := LItem.Index;
      FHeaderDragIndex := -1;
      FHeaderPressedIndex := -1;
      FHeaderInsertIndex := -1;
    finally
      FTreeLock.Leave;
    end;
    if (LNewIndex <> LOldIndex) and Assigned(FOnColumnMoved) then
      FOnColumnMoved(Self, LOldIndex, LNewIndex);
    VisualChanged;
    Exit;
  end;

  if FHeaderPressedIndex >= 0 then
  begin
    FTreeLock.Enter;
    try
      LOldIndex := FHeaderPressedIndex;
      FHeaderPressedIndex := -1;
      // Automatic header sorting: left click on a sortable column toggles
      // ascending / descending. coAllowSort decides per column.
      // Shift+Click refines: the clicked column becomes the new primary key
      // while previously sorted columns stay active as secondary keys.
      if FAutoSort and (Button = TMouseButton.mbLeft) and (LOldIndex >= 0) and (LOldIndex < FColumns.Count) and (coAllowSort in FColumns[LOldIndex].Options) then
      begin
        if FColumns[LOldIndex].SortDirection <> sdAscending then
          LSortDirection := sdAscending
        else
          LSortDirection := sdDescending;
        if (ssShift in Shift) and (FColumns.VisibleCount > 1) then
        begin
          // Multi-column sort: the clicked column becomes the primary key
          // while previously sorted columns stay active as secondary keys
          // (their SortDirection values are kept, not reset). The stable
          // merge sort preserves each level's ordering, producing a
          // lexicographic (col_primary, col_secondary, ...) result.
          for I := 0 to FColumns.Count - 1 do
            if (I <> LOldIndex) and (FColumns[I].SortDirection <> sdNone) then
              SortTree(I, FColumns[I].SortDirection, True, False);
          SortTree(LOldIndex, LSortDirection, True, True);
        end
        else
          SortTree(LOldIndex, LSortDirection, True, False);
      end;
    finally
      FTreeLock.Leave;
    end;
    if Assigned(FOnHeaderClick) then
      FOnHeaderClick(Self, LOldIndex, Button, Shift, PointF(X, Y));
    VisualChanged;
  end;
end;

procedure TSkiaVirtualTree.HandlePointerLeave;
begin
  FTreeLock.Enter;
  try
    if (FHotNode <> nil) or (FHeaderHotIndex <> -1) or (FHoverBarKind <> bkNone) or FHotFooter or (FHotColumnIndex <> -1) or FMenuVisible or FComboVisible or (FHotCellPartIndex >= 0) or (FMarkerFanTarget <> 0) or (FHotTrackTickIndex >= 0) or (FHint.Target <> htNone) then
    begin
      if Assigned(FOnHotChange) and (FHotNode <> nil) then
        FOnHotChange(Self, FHotNode, nil);
      FHotNode := nil;
      FHotColumn := -1;
      FHotColumnIndex := -1;
      FHotInToggle := False;
      FHotInCheck := False;
      FHotCellPartIndex := -1;
      FHeaderHotIndex := -1;
      FHotHeaderIndex := -1;
      FHotFooter := False;
      FHotFooterColumn := -1;
      FHoverBarKind := bkNone;
      // Let the fanned marker ticks ease back to their true positions.
      FMarkerFanTarget := 0;
      FHotTrackTickIndex := -1;
      FMenuVisible := False;
      FMenuHotIndex := -1;
      // Leaving the control also dismisses the custom hint.
      ResetHint;
      if FComboVisible then
      begin
        FComboVisible := False;
        FComboNode := nil;
        FComboColumn := -1;
        FComboHotIndex := -1;
        FComboWasCaptured := False;
      end;
      SetTreeCursor(SKVT_CURSOR_DEFAULT);
    end;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.HandleWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
var
  LStep: Single;
begin
  if Enabled and (FUpdateCount = 0) then
  begin
    if WheelDelta <> 0 then
    begin
      // Wheel scrolling moves every target away from the cursor: dismiss the
      // custom hint together with the combo popup below.
      ResetHint;
      // Scrolling while the combo popup is open dismisses it first - the
      // popup is anchored to a cell that is about to move.
      if FComboVisible then
      begin
        FTreeLock.Enter;
        try
          FComboVisible := False;
          FComboNode := nil;
          FComboColumn := -1;
          FComboHotIndex := -1;
          FComboWasCaptured := False;
        finally
          FTreeLock.Leave;
        end;
        VisualChanged;
      end;
      LStep := Sign(WheelDelta) * SKTREE_WHEEL_STEP;
      FTreeLock.Enter;
      try
        if FEffects.ScrollMode = smInstant then
        begin
          if ssShift in Shift then
          begin
            FScrollX := EnsureRange(FScrollX - LStep, 0, MaxScrollX);
            FTargetScrollX := FScrollX;
          end
          else
          begin
            FScrollY := EnsureRange(FScrollY - LStep, 0, MaxScrollY);
            FTargetScrollY := FScrollY;
          end
        end
        else
        begin
          if ssShift in Shift then
            FTargetScrollX := FTargetScrollX - LStep
          else
            FTargetScrollY := FTargetScrollY - LStep;

          ScrollTargetChanged;
        end;
        MarkScrollbarUse;
      finally
        FTreeLock.Leave;
      end;
      VisualChanged;
      Handled := True;
    end;
  end;
end;

procedure TSkiaVirtualTree.Resize;
var
  I: Integer;
  LSpringCount: Integer;
  LExtra, LDelta: Single;
begin
  inherited Resize;
  // Resize can arrive very early (construction) or very late (destruction).
  if (FColumns = nil) or (FVisibleY = nil) or (csDestroying in ComponentState) then
    Exit;
  FTreeLock.Enter;
  try
    // Distribute size changes across coAutoSpring columns.
    if (FColumns.Count > 0) then
    begin
      LSpringCount := 0;
      for I := 0 to FColumns.Count - 1 do
        if (coAutoSpring in FColumns[I].Options) and (coVisible in FColumns[I].Options) then
          Inc(LSpringCount);
      if LSpringCount > 0 then
      begin
        LExtra := Width - FColumns.TotalWidth;
        if Abs(LExtra) >= 1 then
        begin
          LDelta := LExtra / LSpringCount;
          for I := 0 to FColumns.Count - 1 do
            if (coAutoSpring in FColumns[I].Options) and (coVisible in FColumns[I].Options) then
              FColumns[I].Width := FColumns[I].Width + LDelta;
        end;
      end;
    end;
    ScrollTargetChanged;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;
{ -------------------------------------------------------------------------- }
{ Thin framework adapters                                                     }
{ -------------------------------------------------------------------------- }

{$IFDEF SKVT_FMX}
{ FMX mouse adapters: forward the virtual TControl events into the shared }
{ pointer pipeline (the shared methods no longer call inherited).           }
procedure TSkiaVirtualTree.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  inherited MouseDown(Button, Shift, X, Y);
  HandlePointerDown(Button, Shift, X, Y);
end;

procedure TSkiaVirtualTree.MouseMove(Shift: TShiftState; X, Y: Single);
begin
  inherited MouseMove(Shift, X, Y);
  HandlePointerMove(Shift, X, Y);
end;

procedure TSkiaVirtualTree.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  inherited MouseUp(Button, Shift, X, Y);
  HandlePointerUp(Button, Shift, X, Y);
end;

procedure TSkiaVirtualTree.MouseWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
begin
  HandleWheel(Shift, WheelDelta, Handled);
  if not Handled then
    inherited MouseWheel(Shift, WheelDelta, Handled);
end;

procedure TSkiaVirtualTree.DoMouseLeave;
begin
  inherited DoMouseLeave;
  HandlePointerLeave;
end;

procedure TSkiaVirtualTree.KeyDown(var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
begin
  inherited KeyDown(Key, KeyChar, Shift);
  HandleKeyDownShared(Key, KeyChar, Shift);
end;
{$ELSE}
{ VCL message adapters: translate the window messages into the shared      }
{ pointer / wheel pipeline. ShiftStateFor() comes from Vcl.Controls.        }
procedure TSkiaVirtualTree.WMLButtonDown(var Message: TWMLButtonDown);
begin
  inherited;
  HandlePointerDown(TMouseButton.mbLeft, KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

procedure TSkiaVirtualTree.WMRButtonDown(var Message: TWMRButtonDown);
begin
  inherited;
  HandlePointerDown(TMouseButton.mbRight, KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

procedure TSkiaVirtualTree.WMMButtonDown(var Message: TWMMButtonDown);
begin
  inherited;
  HandlePointerDown(TMouseButton.mbMiddle, KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

{ The VCL routes a double click to WM_LBUTTONDBLCLK instead of a second }
{ WM_LBUTTONDOWN; delivering it as a plain second press keeps the shared }
{ double-click detection (time window based) working unchanged.          }
procedure TSkiaVirtualTree.WMLButtonDblClk(var Message: TWMLButtonDown);
begin
  inherited;
  HandlePointerDown(TMouseButton.mbLeft, KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

procedure TSkiaVirtualTree.WMMouseMove(var Message: TWMMouseMove);
begin
  inherited;
  HandlePointerMove(KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

procedure TSkiaVirtualTree.WMLButtonUp(var Message: TWMLButtonUp);
begin
  inherited;
  HandlePointerUp(TMouseButton.mbLeft, KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

procedure TSkiaVirtualTree.WMRButtonUp(var Message: TWMRButtonUp);
begin
  inherited;
  HandlePointerUp(TMouseButton.mbRight, KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

procedure TSkiaVirtualTree.WMMButtonUp(var Message: TWMMButtonUp);
begin
  inherited;
  HandlePointerUp(TMouseButton.mbMiddle, KeysToShiftState(Message.Keys), Message.XPos, Message.YPos);
end;

procedure TSkiaVirtualTree.WMMouseWheel(var Message: TWMMouseWheel);
var
  LHandled: Boolean;
begin
  LHandled := False;
  HandleWheel(KeysToShiftState(Message.Keys), Message.WheelDelta, LHandled);
  if LHandled then
    Message.Result := 1
  else
    inherited;
end;

procedure TSkiaVirtualTree.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  HandlePointerLeave;
end;

{ The tree wants arrow keys, Home/End, PageUp/Down and friends while it }
{ has focus, so report every relevant key as wanted input.               }
procedure TSkiaVirtualTree.WMGetDlgCode(var Message: TWMGetDlgCode);
begin
  Message.Result := DLGC_WANTARROWS or DLGC_WANTCHARS or DLGC_WANTTAB;
end;

{ VCL key adapter: the VK_* codes already match the shared SKVT_VK_* }
{ space, so the key only flows through the shared pipeline.           }
procedure TSkiaVirtualTree.KeyDown(var Key: Word; Shift: TShiftState);
var
  LKeyChar: WideChar;
begin
  inherited KeyDown(Key, Shift);
  // VCL delivers no KeyChar: printable keys (letters, digits, '+', '-',
  // space) are derived from the key code so the shared character pipeline
  // (incremental search, rating digits, +/- expand) works unchanged.
  LKeyChar := #0;
  if (Key >= Ord('0')) and (Key <= Ord('9')) then
    LKeyChar := WideChar(Key)
  else if (Key >= Ord('A')) and (Key <= Ord('Z')) and not (ssCtrl in Shift) then
    LKeyChar := WideChar(Ord('a') + Key - Ord('A'))
  else if (Key >= Ord('A')) and (Key <= Ord('Z')) then
    LKeyChar := WideChar(Key - Ord('A') + 1); // Ctrl+letter control character
  else if Key = SKVT_VK_SPACE then
    LKeyChar := ' ';
  {$IFDEF SKVT_VCL}
  else if Key = VK_ADD then
    LKeyChar := '+'
  else if Key = VK_SUBTRACT then
    LKeyChar := '-';
  {$ENDIF}
  HandleKeyDownShared(Key, LKeyChar, Shift);
end;

procedure TSkiaVirtualTree.DragOver(Source: TObject; X, Y: Integer; State: TDragState; var Accept: Boolean);
var
  LAccept: Boolean;
begin
  FTreeLock.Enter;
  try
    FExternalDrag := True;
    FDragTargetNode := UpdateDropTarget(X, Y);
    LAccept := FDragTargetNode <> nil;
    if Assigned(FOnNodeDragOver) then
      FOnNodeDragOver(Self, nil, FDragTargetNode, PointF(X, Y), LAccept);
    Accept := LAccept;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

procedure TSkiaVirtualTree.DragDrop(Source: TObject; X, Y: Integer);
begin
  if FDragTargetNode <> nil then
  begin
    if Assigned(FOnNodeDragDrop) then
      FOnNodeDragDrop(Self, nil, FDragTargetNode, PointF(X, Y), FDropMode);
  end;
  FTreeLock.Enter;
  try
    FDragTargetNode := nil;
    FDropMode := dmNowhere;
    FExternalDrag := False;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;
{$ENDIF}

{ Editor placement shared by both frameworks: FMX takes Single bounds, }
{ the VCL TEdit expects integer pixels.                                 }
procedure TSkiaVirtualTree.SetEditorBounds(const ALeft, ATop, AWidth, AHeight: Single);
begin
  {$IFDEF SKVT_FMX}
  FEditor.SetBounds(ALeft, ATop, AWidth, AHeight);
  {$ELSE}
  FEditor.SetBounds(Round(ALeft), Round(ATop), Round(AWidth), Round(AHeight));
  {$ENDIF}
end;

{ -------------------------------------------------------------------------- }
{ Clipboard                                                                   }
{ -------------------------------------------------------------------------- }

{ Builds tab-separated lines (visible columns in order, one line per    }
{ selected node) and hands them to the platform clipboard. The service  }
{ is resolved through TPlatformServices.SupportsPlatformService.       }
procedure TSkiaVirtualTree.CopySelectionToClipboard;
var
  LText: string;
  LLines: TStringList;
  I, J: Integer;
  LNode: PVirtualNode;
  LLine: string;
begin
  if FSelectedList.Count = 0 then
    Exit;
  LLines := TStringList.Create;
  try
    for I := 0 to FSelectedList.Count - 1 do
    begin
      LNode := FSelectedList[I];
      if LNode = nil then
        Continue;
      LLine := '';
      for J := 0 to FColumns.Count - 1 do
      begin
        if not (coVisible in FColumns[J].Options) then
          Continue;
        if LLine <> '' then
          LLine := LLine + #9;
        LLine := LLine + GetNodeText(LNode, J);
      end;
      LLines.Add(LLine);
    end;
    LText := LLines.Text;
  finally
    LLines.Free;
  end;
  if (LText = '') or (csDestroying in ComponentState) then
    Exit;
  CopyTextToClipboard(LText.Trim);
end;

{ Framework cursor switch: both frameworks expose the same cursor names, }
{ only the horizontal resize cursor differs (crHSplit vs crSizeWE).       }
procedure TSkiaVirtualTree.SetTreeCursor(const ACursor: TCursor);
begin
  Cursor := ACursor;
end;

{ Screen position of a control-local point: FMX maps through LocalToScreen,
  the VCL through ClientToScreen. Used by the OnNodeContextPopup hook so the
  caller can open any popup menu exactly at the cursor. }
function TSkiaVirtualTree.PointerToScreen(const ALocalPos: TPointF): TPointF;
{$IFDEF SKVT_VCL}
var
  LPoint: TPoint;
{$ENDIF}
begin
  {$IFDEF SKVT_VCL}
  LPoint := ClientToScreen(Point(Trunc(ALocalPos.X), Trunc(ALocalPos.Y)));
  Result := PointF(LPoint.X, LPoint.Y);
  {$ELSE}
  Result := LocalToScreen(ALocalPos);
  {$ENDIF}
end;

{ Framework clipboard: the VCL goes through Vcl.Clipbrd.Clipboard.AsText, }
{ FMX resolves the IFMXClipboardService platform service.                 }
procedure TSkiaVirtualTree.CopyTextToClipboard(const AText: string);
{$IFDEF SKVT_FMX}
var
  LClipboard: IFMXClipboardService;
{$ENDIF}
begin
  {$IFDEF SKVT_VCL}
  Clipboard.AsText := AText;
  {$ELSE}
  if TPlatformServices.Current.SupportsPlatformService(IFMXClipboardService, LClipboard) then
    LClipboard.SetClipboard(AText);
  {$ENDIF}
end;
{ -------------------------------------------------------------------------- }
{ Keyboard input                                                              }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.HandleKeyDownShared(var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
var
  LIndex: Integer;
  LNode: PVirtualNode;
begin
  if not Enabled then
    Exit;

  // The open combo popup owns the keyboard: arrows move the hot item,
  // Enter/Space commit, Esc dismisses, Home/End jump, typing still searches.
  if FComboVisible then
  begin
    case Key of
      SKVT_VK_UP:
        begin
          FTreeLock.Enter;
          try
            if FComboHotIndex > 0 then
              Dec(FComboHotIndex);
          finally
            FTreeLock.Leave;
          end;
          Key := 0;
        end;
      SKVT_VK_DOWN:
        begin
          FTreeLock.Enter;
          try
            if FComboHotIndex < FComboItems.Count - 1 then
              Inc(FComboHotIndex);
          finally
            FTreeLock.Leave;
          end;
          Key := 0;
        end;
      SKVT_VK_HOME:
        begin
          FTreeLock.Enter;
          FComboHotIndex := 0;
          FTreeLock.Leave;
          Key := 0;
        end;
      SKVT_VK_END:
        begin
          FTreeLock.Enter;
          FComboHotIndex := FComboItems.Count - 1;
          FTreeLock.Leave;
          Key := 0;
        end;
      SKVT_VK_RETURN, SKVT_VK_SPACE:
        begin
          FTreeLock.Enter;
          try
            CloseComboPopup(True);
          finally
            FTreeLock.Leave;
          end;
          Key := 0;
        end;
      SKVT_VK_ESCAPE:
        begin
          FTreeLock.Enter;
          try
            CloseComboPopup(False);
          finally
            FTreeLock.Leave;
          end;
          Key := 0;
        end;
    end;
    if Key <> 0 then
    begin
      // Any unhandled printable character dismisses the popup and falls
      // through to the incremental search below.
      FTreeLock.Enter;
      try
        CloseComboPopup(False);
      finally
        FTreeLock.Leave;
      end;
    end;
    if Key = 0 then
    begin
      VisualChanged;
      Exit;
    end;
  end;

  case Key of
    SKVT_VK_UP, SKVT_VK_DOWN:
      begin
        // Alt+Down opens the combo popup of the focused cell when that
        // column is a combo column (mirrors the classic picklist shortcut).
        if (Key = SKVT_VK_DOWN) and (ssAlt in Shift) and (FFocusedNode <> nil) and (FMainColumn >= 0) and (FMainColumn < FColumns.Count) and (CellTypeOf(FColumns[FMainColumn]) = sctDropDown) then
        begin
          FTreeLock.Enter;
          try
            OpenComboPopup(FFocusedNode, FMainColumn);
          finally
            FTreeLock.Leave;
          end;
          VisualChanged;
          Key := 0;
          Exit;
        end;
        if FVisibleNodes.Count = 0 then
          Exit;
        FTreeLock.Enter;
        try
          LIndex := VisibleIndexOf(FFocusedNode);
          if LIndex < 0 then
            LIndex := 0
          else if Key = SKVT_VK_UP then
            LIndex := Max(0, LIndex - 1)
          else
            LIndex := Min(FVisibleNodes.Count - 1, LIndex + 1);
          LNode := FVisibleNodes[LIndex];
          if (ssCtrl in Shift) and (not (ssShift in Shift)) then
          begin
            FFocusedNode := LNode;
            FAnchorNode := LNode;
            if Assigned(FOnChange) then
              FOnChange(Self, LNode);
          end
          else if (ssShift in Shift) and FMultiSelect and (FAnchorNode <> nil) then
          begin
            SelectRange(FAnchorNode, LNode);
            FFocusedNode := LNode;
          end
          else
            SetFocusedNode(LNode);
          ScrollIntoView(LNode, False);
        finally
          FTreeLock.Leave;
        end;
        Key := 0;
      end;

    SKVT_VK_LEFT:
      if ssCtrl in Shift then
      begin
        FTreeLock.Enter;
        FTargetScrollX := FTargetScrollX - SKTREE_WHEEL_STEP;
        FTreeLock.Leave;
        ScrollTargetChanged;
        VisualChanged;
        Key := 0;
      end
      else if FFocusedNode <> nil then
      begin
        if vsExpanded in FFocusedNode.States then
          CollapseNode(FFocusedNode)
        else if (FFocusedNode.Parent <> nil) and (FFocusedNode.Parent <> FRoot) then
          SetFocusedNode(FFocusedNode.Parent);
        Key := 0;
      end;

    SKVT_VK_RIGHT:
      if ssCtrl in Shift then
      begin
        FTreeLock.Enter;
        FTargetScrollX := FTargetScrollX + SKTREE_WHEEL_STEP;
        FTreeLock.Leave;
        ScrollTargetChanged;
        VisualChanged;
        Key := 0;
      end
      else if FFocusedNode <> nil then
      begin
        if (not (vsExpanded in FFocusedNode.States)) and HasChildren(FFocusedNode) then
          ExpandNode(FFocusedNode)
        else if FFocusedNode.FirstChild <> nil then
          SetFocusedNode(FFocusedNode.FirstChild);
        Key := 0;
      end;

    SKVT_VK_HOME:
      begin
        if FVisibleNodes.Count > 0 then
        begin
          SetFocusedNode(FVisibleNodes[0]);
          ScrollIntoView(FVisibleNodes[0], False);
        end;
        Key := 0;
      end;

    SKVT_VK_END:
      begin
        if FVisibleNodes.Count > 0 then
        begin
          LNode := FVisibleNodes[FVisibleNodes.Count - 1];
          SetFocusedNode(LNode);
          ScrollIntoView(LNode, False);
        end;
        Key := 0;
      end;

    SKVT_VK_PRIOR, SKVT_VK_NEXT:
      begin
        if FVisibleNodes.Count > 0 then
        begin
          FTreeLock.Enter;
          try
            LIndex := VisibleIndexOf(FFocusedNode);
            if LIndex < 0 then
              LIndex := 0;
            if Key = SKVT_VK_PRIOR then
              LIndex := LIndex - Max(1, Round(ViewHeight / Max(12, FDefaultNodeHeight)))
            else
              LIndex := LIndex + Max(1, Round(ViewHeight / Max(12, FDefaultNodeHeight)));
            LIndex := EnsureRange(LIndex, 0, FVisibleNodes.Count - 1);
            LNode := FVisibleNodes[LIndex];
          finally
            FTreeLock.Leave;
          end;
          SetFocusedNode(LNode);
          ScrollIntoView(LNode, False);
          Key := 0;
        end;
      end;

    SKVT_VK_SPACE:
      begin
        if FFocusedNode <> nil then
        begin
          ToggleCheck(FFocusedNode);
          Key := 0;
        end;
      end;

    SKVT_VK_F2:
      begin
        if (FFocusedNode <> nil) and (not FReadOnly) then
        begin
          FTreeLock.Enter;
          try
            if (FMainColumn >= 0) and (FMainColumn < FColumns.Count) and (CellTypeOf(FColumns[FMainColumn]) = sctDropDown) then
              OpenComboPopup(FFocusedNode, FMainColumn)
            else
              EditNode(FFocusedNode, FMainColumn);
          finally
            FTreeLock.Leave;
          end;
          VisualChanged;
        end;
        Key := 0;
      end;

    SKVT_VK_DELETE:
      begin
        // Del removes the selected nodes directly when allowed. The editor
        // handles its own Delete key while it is active.
        if FAllowKeyDelete and (not FReadOnly) and (FSelectedList.Count > 0) and (not IsEditorActive) then
        begin
          DeleteSelectedNodes;
          Key := 0;
        end;
      end;

    SKVT_VK_F3:
      begin
        // F3 cycles the bookmarked rows (Shift+F3 backwards). Without any
        // bookmark it continues the running type-ahead / active filter match
        // navigation instead. F2 stays dedicated to inline editing.
        FTreeLock.Enter;
        try
          if HasAnyBookmark then
            JumpToNextBookmark(ssShift in Shift)
          else
            JumpToNextSearchMatch(ssShift in Shift);
        finally
          FTreeLock.Leave;
        end;
        Key := 0;
      end;

    SKVT_VK_ESCAPE:
      begin
        if FSearchText <> '' then
        begin
          FTreeLock.Enter;
          FSearchText := '';
          FTreeLock.Leave;
          VisualChanged;
          Key := 0;
        end
        else if FDragActive then
        begin
          EndDrag(False);
          Key := 0;
        end;
      end;

    SKVT_VK_A:
      if (ssCtrl in Shift) and FMultiSelect then
      begin
        SelectAll;
        Key := 0;
      end;
  else
    // Ctrl+B toggles the bookmark of the focused row. FMX delivers letter
    // accelerators either as Key = Ord('B')/'b' or as KeyChar = #2 (the
    // control-character encoding of Ctrl+B), so every encoding is accepted.
    if (ssCtrl in Shift) and ((Key = Ord('B')) or (Key = Ord('b')) or (KeyChar = #2)) then
    begin
      ToggleBookmark(FFocusedNode);
      KeyChar := #0;
      Key := 0;
    end;
    // Ctrl+C: copy the selected rows as tab-separated text. FMX delivers
    // the accelerator either as Key = Ord('C')/'c' or as KeyChar = #3 (the
    // control-character encoding of Ctrl+C when the platform reports it);
    // every encoding must be accepted. Printable characters feed the
    // incremental search afterwards ("+"/"-" expand/collapse, Ctrl+Space
    // expands, Shift+Space collapses the focused node).
    if (ssCtrl in Shift) and ((Key = Ord('C')) or (Key = Ord('c')) or (KeyChar = #3)) then
    begin
      CopySelectionToClipboard;
      KeyChar := #0;
      Key := 0;
    end
    else if (ssCtrl in Shift) and (KeyChar = ' ') then
    begin
      // Ctrl+Space: expand the focused subtree fully.
      if FFocusedNode <> nil then
        ExpandNode(FFocusedNode);
      KeyChar := #0;
      Key := 0;
    end
    else if (ssShift in Shift) and (KeyChar = ' ') and (not (ssCtrl in Shift)) then
    begin
      // Shift+Space: collapse the focused node (keeps children loaded).
      if FFocusedNode <> nil then
        CollapseNode(FFocusedNode);
      KeyChar := #0;
      Key := 0;
    end
    else if (KeyChar = '+') and (FFocusedNode <> nil) and (not (ssCtrl in Shift)) then
    begin
      ExpandNode(FFocusedNode);
      KeyChar := #0;
      Key := 0;
    end
    else if (KeyChar = '-') and (FFocusedNode <> nil) and (not (ssCtrl in Shift)) then
    begin
      CollapseNode(FFocusedNode);
      KeyChar := #0;
      Key := 0;
    end
    // Digit keys 0..9 set the rating of a focused sctRating cell. 0 clears
    // the rating; digits above MaxRating are ignored.
    else if (KeyChar in ['0'..'9']) and (FFocusedNode <> nil) and (not (ssCtrl in Shift)) and (not (ssAlt in Shift)) and (FMainColumn >= 0) and (FMainColumn < FColumns.Count) and (CellTypeOf(FColumns[FMainColumn]) = sctRating) and (not FReadOnly) then
    begin
      LIndex := Ord(KeyChar) - Ord('0');
      if LIndex <= FColumns[FMainColumn].MaxRating then
        ApplyCellRating(FFocusedNode, FMainColumn, LIndex);
      KeyChar := #0;
      Key := 0;
    end
    else if (KeyChar >= #32) and (not (ssCtrl in Shift)) and (not (ssAlt in Shift)) then
    begin
      SearchKeyPressed(KeyChar);
      KeyChar := #0;
      Key := 0;
    end;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Hit test helpers                                                            }
{ -------------------------------------------------------------------------- }

{ Resolves a horizontal header position to a column index. AOnEdge is True }
{ when the position lies on the column's right resize edge.                }
function TSkiaVirtualTree.HeaderHitTest(const AX: Single; out AColumnIndex: Integer; out AOnEdge: Boolean): Boolean;
var
  I: Integer;
  LScreenLeft, LScreenRight: Single;
begin
  Result := False;
  AColumnIndex := -1;
  AOnEdge := False;
  // Screen-space walk with FixedColumns pinning (ColumnScreenLeft).
  for I := 0 to FColumns.Count - 1 do
  begin
    if not (coVisible in FColumns[I].Options) then
      Continue;
    LScreenLeft := ColumnScreenLeft(I);
    LScreenRight := LScreenLeft + FColumns[I].Width;
    if AX < LScreenRight then
    begin
      AColumnIndex := I;
      AOnEdge := (AX > LScreenRight - 5) and (coResizable in FColumns[I].Options);
      Result := True;
      Exit;
    end;
  end;
end;
{ Returns which overlay scrollbar (if any) is under the given position. }
function TSkiaVirtualTree.HitTestScrollbar(const AX, AY: Single): TSkScrollbarDragKind;
var
  LThumbLen: Single;
  LThumbTop, LThumbLeft: Single;
begin
  Result := bkNone;
  if not FShowScrollBars then
    Exit;
  // Vertical bar (right edge)
  if (MaxScrollY > 0.1) and (AX > Width - SKTREE_SCROLLBAR_WIDTH - 4) and (AY >= ContentTop) and (AY <= Height) then
  begin
    LThumbLen := Max(SKTREE_SCROLLBAR_MIN_THUMB, ViewHeight * ViewHeight / Max(1, ContentHeight));
    LThumbTop := ContentTop + (FScrollY / Max(0.1, MaxScrollY)) * Max(0, ViewHeight - LThumbLen);
    if (AY >= LThumbTop) and (AY <= LThumbTop + LThumbLen) then
      Exit(bkVertical);
  end;
  // Horizontal bar (bottom edge)
  if (MaxScrollX > 0.1) and (AY > Height - SKTREE_SCROLLBAR_WIDTH - 4) and (AX >= 0) and (AX <= Width) then
  begin
    LThumbLen := Max(SKTREE_SCROLLBAR_MIN_THUMB, Width * Width / Max(1, ContentWidth));
    LThumbLeft := (FScrollX / Max(0.1, MaxScrollX)) * Max(0, Width - LThumbLen);
    if (AX >= LThumbLeft) and (AX <= LThumbLeft + LThumbLen) then
      Exit(bkHorizontal);
  end;
end;
{ -------------------------------------------------------------------------- }
{ Internal drag & drop                                                        }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.TryBeginDrag(const AX, AY: Single);
var
  LAllowed: Boolean;
begin
  if (FFocusedNode = nil) or (FFocusedNode = FRoot) then
    Exit;
  LAllowed := True;
  if Assigned(FOnDragAllowed) then
    FOnDragAllowed(Self, FFocusedNode, LAllowed);
  if not LAllowed then
  begin
    FPossibleDrag := False;
    Exit;
  end;
  FTreeLock.Enter;
  try
    FDragNode := FFocusedNode;
    FDragActive := True;
    FDragAccepted := False;
    FDragImage := RenderNodeImage(FDragNode);
    FMouseCapture := True;
  finally
    FTreeLock.Leave;
  end;
  UpdateDragState(AX, AY);
end;

procedure TSkiaVirtualTree.UpdateDragState(const AX, AY: Single);
begin
  FTreeLock.Enter;
  try
    FDragTargetNode := UpdateDropTarget(AX, AY);
    FDragAccepted := (FDragTargetNode <> nil) and (FDragTargetNode <> FDragNode) and (not HasAsParent(FDragNode, FDragTargetNode));
    if Assigned(FOnNodeDragOver) then
      FOnNodeDragOver(Self, FDragNode, FDragTargetNode, PointF(AX, AY), FDragAccepted);
    // Auto-scroll while dragging near the vertical edges.
    if (AY > Height - 30) and (FTargetScrollY < MaxScrollY) then
      FTargetScrollY := Min(MaxScrollY, FTargetScrollY + 24)
    else if (AY < ContentTop + 30) and (FTargetScrollY > 0) then
      FTargetScrollY := Max(0, FTargetScrollY - 24);
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;

function TSkiaVirtualTree.UpdateDropTarget(const AX, AY: Single): PVirtualNode;
var
  LRect: TRectF;
begin
  Result := nil;
  FDropMode := dmNowhere;
  if FDragActive or FExternalDrag then
  begin
    Result := GetNodeAt(AX, AY);
    if Result = nil then
      Exit;
    LRect := NodeRect(Result);
    if AY < LRect.Top + LRect.Height * 0.25 then
      FDropMode := dmAbove
    else if AY > LRect.Bottom - LRect.Height * 0.25 then
      FDropMode := dmBelow
    else
      FDropMode := dmOnNode;
  end;
end;

procedure TSkiaVirtualTree.EndDrag(const AAccept: Boolean);
begin
  if not FDragActive then
    Exit;
  if AAccept and FDragAccepted and (FDragTargetNode <> nil) then
  begin
    if MoveNode(FDragNode, FDragTargetNode, FDropMode) then
    begin
      if Assigned(FOnNodeDragDrop) then
        FOnNodeDragDrop(Self, FDragNode, FDragTargetNode, FLastMousePos, FDropMode);
      if Assigned(FOnNodeMoved) then
        FOnNodeMoved(Self, FDragNode, FDragTargetNode, FDropMode);
    end;
  end;
  ClearDragState;
end;

procedure TSkiaVirtualTree.ClearDragState;
begin
  FTreeLock.Enter;
  try
    FDragNode := nil;
    FDragActive := False;
    FDragAccepted := False;
    FDragImage := nil;
    FDragTargetNode := nil;
    FDropMode := dmNowhere;
    FExternalDrag := False;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;
{ Renders one row into an image used as the translucent drag ghost. }
function TSkiaVirtualTree.RenderNodeImage(ANode: PVirtualNode): ISkImage;
var
  LRect: TRectF;
  LSurface: ISkSurface;
  LIndex: Integer;
begin
  Result := nil;
  if ANode = nil then
    Exit;
  LIndex := VisibleIndexOf(ANode);
  if LIndex < 0 then
    Exit;
  LRect := NodeRect(ANode);
  if (LRect.Width < 2) or (LRect.Height < 2) then
    Exit;
  LSurface := TSkSurface.MakeRaster(Max(2, Round(LRect.Width)), Max(2, Round(LRect.Height)));
  if LSurface = nil then
    Exit;
  LSurface.Canvas.Clear(TAlphaColors.Null);
  LSurface.Canvas.Translate(-LRect.Left, -LRect.Top);
  DrawRow(LSurface.Canvas, LIndex, LRect, 1, 0);
  Result := LSurface.MakeImageSnapshot;
end;
{ -------------------------------------------------------------------------- }
{ External (FMX) drag & drop integration                                      }
{ -------------------------------------------------------------------------- }

{$IFDEF SKVT_FMX}
procedure TSkiaVirtualTree.DragOver(const Data: TDragObject; const Point: TPointF; var Operation: TDragOperation);
var
  LAccept: Boolean;
begin
  FTreeLock.Enter;
  try
    FExternalDrag := True;
    FDragTargetNode := UpdateDropTarget(Point.X, Point.Y);
    LAccept := FDragTargetNode <> nil;
    if Assigned(FOnNodeDragOver) then
      FOnNodeDragOver(Self, nil, FDragTargetNode, Point, LAccept);
    if LAccept then
      Operation := TDragOperation.Move;
  finally
    FTreeLock.Leave;
  end;
  if not LAccept then
    inherited DragOver(Data, Point, Operation);
  VisualChanged;
end;

procedure TSkiaVirtualTree.DragDrop(const Data: TDragObject; const Point: TPointF);
begin
  if FDragTargetNode <> nil then
  begin
    if Assigned(FOnNodeDragDrop) then
      FOnNodeDragDrop(Self, nil, FDragTargetNode, Point, FDropMode);
  end;
  inherited DragDrop(Data, Point);
  FTreeLock.Enter;
  try
    FDragTargetNode := nil;
    FDropMode := dmNowhere;
    FExternalDrag := False;
  finally
    FTreeLock.Leave;
  end;
  VisualChanged;
end;
{$ENDIF}
{ -------------------------------------------------------------------------- }
{ Inline editor (strictly main thread)                                        }
{ -------------------------------------------------------------------------- }

function TSkiaVirtualTree.IsEditorActive: Boolean;
begin
  Result := (FEditorState = tesEditing) and (FEditor <> nil);
end;

procedure TSkiaVirtualTree.EditNode(ANode: PVirtualNode; AColumn: Integer);
begin
  BeginEditInternal(ANode, AColumn);
end;

procedure TSkiaVirtualTree.BeginEditInternal(ANode: PVirtualNode; AColumn: Integer);
var
  LAllowed: Boolean;
  LEditor: TEdit;
begin
  if (ANode = nil) or (ANode = FRoot) or FReadOnly then
    Exit;
  if VisibleIndexOf(ANode) < 0 then
    Exit; // the editor can only be placed on a visible row
  if (AColumn < 0) or (AColumn >= FColumns.Count) then
    AColumn := FMainColumn;
  if IsEditorActive then
    CommitEditor(False);

  LAllowed := True;
  if Assigned(FOnEditing) then
    FOnEditing(Self, ANode, AColumn, LAllowed);
  if not LAllowed then
    Exit;

  if FEditor = nil then
  begin
    FEditor := TEdit.Create(nil);
    FEditor.Parent := Self;
    FEditor.OnKeyDown := EditorKeyDown;
    FEditor.OnExit := EditorExit;
  end;
  LEditor := FEditor;
  if Assigned(FOnCreateEditor) then
  begin
    // The application may replace the editor with its own TEdit instance
    // (the tree then takes ownership of it). Returning nil aborts editing.
    FOnCreateEditor(Self, ANode, AColumn, LEditor);
    if LEditor = nil then
      Exit;
    if LEditor <> FEditor then
    begin
      FEditor.Free;
      FEditor := LEditor;
      FEditor.Parent := Self;
      FEditor.OnKeyDown := EditorKeyDown;
      FEditor.OnExit := EditorExit;
    end;
  end;

  FEditorState := tesEditing;
  FEditingNode := ANode;
  FEditingColumn := AColumn;
  FEditor.Text := GetNodeText(ANode, AColumn);
  PlaceEditor;
  FEditor.Visible := True;
  FEditor.BringToFront;
  FEditor.SetFocus;
  FEditor.SelectAll;
  VisualChanged;
end;
{ Computes the editor bounds from the current layout (callers hold FTreeLock }
{ or run on the main thread where the layout is stable).                     }
procedure TSkiaVirtualTree.PlaceEditor;
var
  LRect: TRectF;
begin
  if (FEditor = nil) or (FEditingNode = nil) then
    Exit;
  LRect := CellRect(FEditingNode, FEditingColumn);
  if (FColumns.VisibleCount = 0) then
    LRect.Left := LRect.Left + 8 + (GetLevel(FEditingNode) + 1) * FIndentWidth + SKTREE_TOGGLE_AREA + SKTREE_CHECK_AREA + IfThen(FShowIcons, SKTREE_ICON_AREA, 0);
  LRect := RectF(LRect.Left + 2, LRect.Top + 1, Max(LRect.Left + 4, LRect.Right - 2), Max(LRect.Top + 2, LRect.Bottom - 1));
  SetEditorBounds(LRect.Left, LRect.Top, LRect.Width, LRect.Height);
end;

{$IFDEF SKVT_FMX}
procedure TSkiaVirtualTree.EditorKeyDown(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
begin
  EditorKeyDownCore(Key);
end;
{$ELSE}
procedure TSkiaVirtualTree.EditorKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  EditorKeyDownCore(Key);
end;
{$ENDIF}

procedure TSkiaVirtualTree.EditorKeyDownCore(var Key: Word);
begin
  if FEditorState <> tesEditing then
    Exit;
  case Key of
    SKVT_VK_RETURN:
      begin
        CommitEditor(False);
        Key := 0;
      end;
    SKVT_VK_ESCAPE:
      begin
        CommitEditor(True);
        Key := 0;
      end;
  end;
end;

procedure TSkiaVirtualTree.EditorExit(Sender: TObject);
begin
  if FEditorState = tesEditing then
    CommitEditor(False);
end;

procedure TSkiaVirtualTree.CommitEditor(const ACancel: Boolean);
var
  LText: string;
  LAccept: Boolean;
  LNode: PVirtualNode;
  LColumn: Integer;
begin
  if FEditorState <> tesEditing then
    Exit;
  LText := FEditor.Text;
  LNode := FEditingNode;
  LColumn := FEditingColumn;
  if ACancel then
    FEditorState := tesCancelling
  else
    FEditorState := tesCommitting;
  FEditor.Visible := False;
  if CanFocus then
    SetFocus;
  FEditorState := tesNone;
  FEditingNode := nil;
  FEditingColumn := -1;
  if (not ACancel) and (LNode <> nil) then
  begin
    LAccept := True;
    if Assigned(FOnNewText) then
      FOnNewText(Self, LNode, LColumn, LText, LAccept)
    else
      // No OnNewText handler: store the edited text directly in the node so
      // inline editing works out of the box.
      SetCellText(LNode, LColumn, LText);
    if LAccept and Assigned(FOnEdited) then
      FOnEdited(Self, LNode, LColumn);
  end;
  VisualChanged;
end;
{ -------------------------------------------------------------------------- }
{ Expand images                                                               }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.LoadExpandImagesFromFile(const AClosedFile, AOpenFile: string);
begin
  if AClosedFile <> '' then
    FExpandImageClosed := TSkImage.MakeFromEncodedFile(AClosedFile);
  if AOpenFile <> '' then
    FExpandImageOpen := TSkImage.MakeFromEncodedFile(AOpenFile);
  VisualChanged;
end;

procedure TSkiaVirtualTree.LoadExpandImagesFromStream(AClosedStream, AOpenStream: TStream);
begin
  if AClosedStream <> nil then
    FExpandImageClosed := TSkImage.MakeFromEncodedStream(AClosedStream);
  if AOpenStream <> nil then
    FExpandImageOpen := TSkImage.MakeFromEncodedStream(AOpenStream);
  VisualChanged;
end;
{ Drops both custom expand images; the built-in vector chevrons take over }
{ on the next frame.                                                     }
procedure TSkiaVirtualTree.ClearExpandImages;
begin
  FExpandImageClosed := nil;
  FExpandImageOpen := nil;
  VisualChanged;
end;
{ -------------------------------------------------------------------------- }
{ Animation driver (runs on the worker thread under FTreeLock)               }
{ -------------------------------------------------------------------------- }

{ True while anything still moves: scroll physics, expand/overlay anims,   }
{ per-node slide offsets, particles, scrollbar fade, search badge, a       }
{ running drag, a pending / animating custom hint or render cycles owed by }
{ a state change. The worker thread sleeps only when this is False.        }
function TSkiaVirtualTree.AnimationsActive: Boolean;
begin
  Result := (FFollowupFrames > 0) or (Abs(FTargetScrollY - FScrollY) > 0.1) or (Abs(FTargetScrollX - FScrollX) > 0.1) or (Abs(FScrollVelY) > 0.5) or (Abs(FScrollVelX) > 0.5) or FExpandAnim.Active or (FOverlayAnims.Count > 0) or (FSlideAnimCount > 0) or (FParticles.Count > 0) or (FScrollbarAlpha > 0.01) or ((FMarkerFan > 0.01) and (FMarkerFan < 0.99)) or (FSearchText <> '') or FDragActive or
    // A hint is pending while its delay runs or its reveal animates.
    ((FHint.Target <> htNone) and ((not FHint.Shown) or (FHint.RevealStamp < 0) or (FAnimClock - FHint.RevealStamp < FHintAnimDuration)));
end;

procedure TSkiaVirtualTree.StepAnimations(const ADeltaSeconds: Double);
var
  LBeforeX, LBeforeY: Single;
  LScrollX, LScrollY: Single;
  LK: Single;
  I: Integer;
  LNode: PVirtualNode;
  LProgress: Single;
  LPerpX, LPerpY, LPerpLen, LDrift, LAge: Single;
begin
  LBeforeX := FScrollX;
  LBeforeY := FScrollY;

  // ---- scroll physics -----------------------------------------------------
  case FEffects.ScrollMode of
    smInstant:
      begin
        // No animation: the position follows the target immediately. This
        // also covers the target-only setters (ScrollIntoView, TopNode, ...).
        FScrollY := FTargetScrollY;
        FScrollX := FTargetScrollX;
      end;
    smSmooth:
      begin
        LK := 1 - Exp(-14 * ADeltaSeconds);
        if Abs(FTargetScrollY - FScrollY) > 0.1 then
          FScrollY := FScrollY + (FTargetScrollY - FScrollY) * LK
        else
          FScrollY := FTargetScrollY;
        if Abs(FTargetScrollX - FScrollX) > 0.1 then
          FScrollX := FScrollX + (FTargetScrollX - FScrollX) * LK
        else
          FScrollX := FTargetScrollX;
      end;
    smElastic:
      begin
        // Critically damped spring with a slight overshoot for a "rubber"
        // feel, clamped to a maximum over-scroll of 80 px.
        if (Abs(FTargetScrollY - FScrollY) > 0.05) or (Abs(FScrollVelY) > 0.5) then
        begin
          FScrollVelY := FScrollVelY + (FTargetScrollY - FScrollY) * 320 * ADeltaSeconds;
          FScrollVelY := FScrollVelY * Max(0, 1 - 13 * ADeltaSeconds);
          FScrollY := FScrollY + FScrollVelY * ADeltaSeconds;
          if FScrollY < -80 then
          begin
            FScrollY := -80;
            if FScrollVelY < 0 then
              FScrollVelY := 0;
          end;
          if FScrollY > MaxScrollY + 80 then
          begin
            FScrollY := MaxScrollY + 80;
            if FScrollVelY > 0 then
              FScrollVelY := 0;
          end;
          if (Abs(FTargetScrollY - FScrollY) < 0.2) and (Abs(FScrollVelY) < 0.5) then
          begin
            FScrollY := FTargetScrollY;
            FScrollVelY := 0;
          end;
        end;
        if (Abs(FTargetScrollX - FScrollX) > 0.05) or (Abs(FScrollVelX) > 0.5) then
        begin
          FScrollVelX := FScrollVelX + (FTargetScrollX - FScrollX) * 320 * ADeltaSeconds;
          FScrollVelX := FScrollVelX * Max(0, 1 - 13 * ADeltaSeconds);
          FScrollX := FScrollX + FScrollVelX * ADeltaSeconds;
          if FScrollX < 0 then
          begin
            FScrollX := 0;
            FScrollVelX := 0;
          end;
          if FScrollX > MaxScrollX then
          begin
            FScrollX := MaxScrollX;
            FScrollVelX := 0;
          end;
        end;
      end;
  end;

  if (not SameValue(LBeforeX, FScrollX)) or (not SameValue(LBeforeY, FScrollY)) then
  begin
    // OnScroll handlers are user code and may touch controls, so the event
    // is dispatched to the main thread like every other interaction event;
    // the position values travel as copies because the worker keeps moving.
    if Assigned(FOnScroll) then
    begin
      LScrollX := FScrollX;
      LScrollY := FScrollY;
      TThread.Queue(nil,
        procedure
        begin
          if (csDestroying in ComponentState) or FShuttingDown then
            Exit;
          if Assigned(FOnScroll) then
            FOnScroll(Self, LScrollX, LScrollY);
        end);
    end;
    // Scrolling moved the rows under the inline editor: re-place it on the
    // main thread. The TEdit itself never leaves the UI thread.
    if (FEditorState = tesEditing) and (FEditor <> nil) then
      TThread.Queue(nil,
        procedure
        begin
          if (csDestroying in ComponentState) or FShuttingDown then
            Exit;
          PlaceEditor;
        end);
  end;

  // ---- per-node add-in effects ---------------------------------------------
  for I := 0 to FVisibleNodes.Count - 1 do
  begin
    LNode := FVisibleNodes[I];
    if LNode.AnimProgress < 1 then
    begin
      LNode.AnimProgress := LNode.AnimProgress + ADeltaSeconds / Max(0.01, FEffects.AnimDuration);
      if LNode.AnimProgress > 1 then
      begin
        LNode.AnimProgress := 1;
        LNode.OffsetY := 0;
      end;
    end;
  end;

  // ---- per-node slide-up after deletes ---------------------------------------
  // Only rows that actually moved up carry a SlideOffsetY; everything above
  // the deleted region was never touched, so it renders rock solid.
  if FSlideAnimCount > 0 then
  begin
    LK := 1 - Exp(-16 * ADeltaSeconds); // smooth critically-damped approach
    for I := 0 to FVisibleNodes.Count - 1 do
    begin
      LNode := FVisibleNodes[I];
      if LNode.SlideOffsetY > 0 then
      begin
        LNode.SlideOffsetY := LNode.SlideOffsetY * (1 - LK);
        if LNode.SlideOffsetY < 0.4 then
        begin
          LNode.SlideOffsetY := 0;
          Dec(FSlideAnimCount);
        end;
      end;
    end;
    if FSlideAnimCount < 0 then
      FSlideAnimCount := 0;
  end;

  // ---- expand / collapse animation -------------------------------------------
  if FExpandAnim.Active then
  begin
    FExpandAnim.Progress := FExpandAnim.Progress + ADeltaSeconds / Max(0.01, FExpandAnim.Duration);
    if FExpandAnim.Node <> nil then
      FExpandAnim.Node.ExpandProgress := Min(1, FExpandAnim.Progress);
    if FExpandAnim.Progress >= 1 then
    begin
      FExpandAnim.Active := False;
      FExpandAnim.Image := nil;
    end;
  end;

  // ---- full-image overlays (fade / slide-away) --------------------------------
  // One record per deleted row: every overlay of a batch delete ages at the
  // same time; finished ones release their snapshot and drop out of the list.
  for I := FOverlayAnims.Count - 1 downto 0 do
  begin
    FOverlayAnims.List[I].Progress := FOverlayAnims.List[I].Progress + ADeltaSeconds / Max(0.01, FOverlayAnims.List[I].Duration);
    if FOverlayAnims.List[I].Progress >= 1 then
    begin
      FOverlayAnims.List[I].Active := False;
      FOverlayAnims.List[I].Image := nil;
      FOverlayAnims.Delete(I);
    end;
  end;

  // ---- pixel particles ---------------------------------------------------------
  // Physics per grain: after its individual Delay expires, velocity is
  // integrated with gravity; grains settle at the bottom edge and fade 3.5x
  // faster once piled up. Dust grains follow their own branch: strong air
  // drag, a sinusoidal cross-drift and a slight thermal float instead of
  // gravity, so the row disintegrates in place instead of raining down.
  for I := FParticles.Count - 1 downto 0 do
  begin
    if FParticles.List[I].Delay > 0 then
    begin
      FParticles.List[I].Delay := FParticles.List[I].Delay - ADeltaSeconds;
    end
    else if FParticles.List[I].Dust then
    begin
      // Exponential air drag on both axes.
      LK := Exp(-SKTREE_DUST_DRAG * ADeltaSeconds);
      FParticles.List[I].VX := FParticles.List[I].VX * LK;
      FParticles.List[I].VY := FParticles.List[I].VY * LK;
      // Near-zero vertical acceleration: a per-grain thermal float.
      FParticles.List[I].VY := FParticles.List[I].VY + FParticles.List[I].FloatAccel * ADeltaSeconds;
      // Subtle sinusoidal cross-drift perpendicular to the velocity.
      LK := 1 - Exp(-SKTREE_DUST_DRAG * ADeltaSeconds);
      LPerpX := -FParticles.List[I].VY;
      LPerpY := FParticles.List[I].VX;
      LPerpLen := Max(1, Sqrt(LPerpX * LPerpX + LPerpY * LPerpY));
      LDrift := Sin(FAnimClock * SKTREE_DUST_DRIFT_FREQ + FParticles.List[I].CrossPhase) * SKTREE_DUST_DRIFT_AMP * LK;
      FParticles.List[I].X := FParticles.List[I].X + (FParticles.List[I].VX + LPerpX / LPerpLen * LDrift) * ADeltaSeconds;
      FParticles.List[I].Y := FParticles.List[I].Y + (FParticles.List[I].VY + LPerpY / LPerpLen * LDrift) * ADeltaSeconds;
      FParticles.List[I].Rotation := FParticles.List[I].Rotation + FParticles.List[I].RotSpeed * ADeltaSeconds;
      // Dust shrinks smoothly as it ages: grains start full size and only
      // ease down to 60% late in their life, so they stay readable like ash
      // flecks instead of collapsing into sub-pixel dots.
      LAge := 1 - FParticles.List[I].Life / Max(0.01, FParticles.List[I].MaxLife);
      FParticles.List[I].Size := FParticles.List[I].BaseSize * Max(0.60, 1 - 0.40 * LAge);
    end
    else if not FParticles.List[I].Settled then
    begin
      FParticles.List[I].VY := FParticles.List[I].VY + FEffects.ParticleGravity * ADeltaSeconds;
      FParticles.List[I].VX := FParticles.List[I].VX * Max(0, 1 - 0.6 * ADeltaSeconds);
      FParticles.List[I].X := FParticles.List[I].X + FParticles.List[I].VX * ADeltaSeconds;
      FParticles.List[I].Y := FParticles.List[I].Y + FParticles.List[I].VY * ADeltaSeconds;
      FParticles.List[I].Rotation := FParticles.List[I].Rotation + FParticles.List[I].RotSpeed * ADeltaSeconds;
      // Grains pile up briefly at the bottom edge before fading away.
      if FParticles.List[I].Y > Height - FParticles.List[I].Size - 1 then
      begin
        FParticles.List[I].Y := Height - FParticles.List[I].Size - 1 + (Random * FParticles.List[I].Size * 0.8);
        FParticles.List[I].Settled := True;
        FParticles.List[I].VX := 0;
        FParticles.List[I].VY := 0;
      end;
    end;
    FParticles.List[I].Life := FParticles.List[I].Life - ADeltaSeconds * (IfThen(FParticles.List[I].Settled, 3.5, 1));
    if FParticles.List[I].Life <= 0 then
      FParticles.Delete(I);
  end;

  // ---- overlay scrollbar auto-fade ----------------------------------------------
  if FScrollbarAlpha > 0.01 then
  begin
    if (FAnimClock - FScrollbarUseStamp > 0.9) and (FHoverBarKind = bkNone) and (FBarDragKind = bkNone) then
      FScrollbarAlpha := Max(0, FScrollbarAlpha - ADeltaSeconds * 3);
  end;

  // ---- scrollbar marker fisheye fan-out -------------------------------------------
  // The fanned tick positions blend between the true proportional track
  // positions (FMarkerFan = 0) and the spread slots around the cursor
  // (FMarkerFan = 1), so the fan opens and closes smoothly.
  if Abs(FMarkerFan - FMarkerFanTarget) > 0.005 then
  begin
    LK := 1 - Exp(-16 * ADeltaSeconds);
    FMarkerFan := FMarkerFan + (FMarkerFanTarget - FMarkerFan) * LK;
    if Abs(FMarkerFan - FMarkerFanTarget) <= 0.005 then
      FMarkerFan := FMarkerFanTarget;
  end;

  // ---- incremental search badge timeout --------------------------------------------
  if (FSearchText <> '') and (FAnimClock - FSearchStamp > SKTREE_SEARCH_TIMEOUT + 0.6) then
    FSearchText := '';

  // ---- auto-scroll while an internal drag hovers an edge -----------------------------
  if FDragActive then
  begin
    if (FLastMousePos.Y > Height - 26) and (FTargetScrollY < MaxScrollY) then
    begin
      FTargetScrollY := Min(MaxScrollY, FTargetScrollY + 520 * ADeltaSeconds);
      UpdateDragState(FLastMousePos.X, FLastMousePos.Y);
    end
    else if (FLastMousePos.Y < ContentTop + 26) and (FTargetScrollY > 0) then
    begin
      FTargetScrollY := Max(0, FTargetScrollY - 520 * ADeltaSeconds);
      UpdateDragState(FLastMousePos.X, FLastMousePos.Y);
    end;
  end;

  // ---- custom hint delay / reveal ---------------------------------------------
  StepHint(ADeltaSeconds);

  // ---- adaptive frame-rate activity -------------------------------------------
  // Running effects (scroll physics, particles, overlays, hints, a drag or an
  // open search badge) are continuous activity: report it so AdaptiveFPS
  // keeps pacing at ActiveTargetFPS until the last animation has settled.
  if AnimationsActive then
    NotifyActivity;
end;

procedure TSkiaVirtualTree.ClearAnimations;
begin
  FExpandAnim.Active := False;
  FExpandAnim.Image := nil;
  FOverlayAnims.Clear;
  FSlideAnimCount := 0;
  FParticles.Clear;
end;
{ -------------------------------------------------------------------------- }
{ Snapshots and visual effect starters                                        }
{ -------------------------------------------------------------------------- }

{ Renders the current rows into a raster surface the size of ARegion }
{ (control coordinates). The surface is used for PeekPixels particle  }
{ sampling (sand / shatter) and image overlays (fade / slide).       }
function TSkiaVirtualTree.CaptureRegionSurface(const ARegion: TRectF): ISkSurface;
var
  LW, LH: Integer;
begin
  Result := nil;
  if (ARegion.Width < 1) or (ARegion.Height < 1) then
    Exit;
  LW := Min(2048, Max(1, Round(ARegion.Width)));
  LH := Min(2048, Max(1, Round(ARegion.Height)));
  Result := TSkSurface.MakeRaster(LW, LH);
  if Result = nil then
    Exit;
  Result.Canvas.Clear(TAlphaColors.Null);
  Result.Canvas.Save;
  Result.Canvas.ClipRect(RectF(0, 0, LW, LH));
  Result.Canvas.Translate(-ARegion.Left, -ARegion.Top);
  DrawRowsRegion(Result.Canvas);
  Result.Canvas.Restore;
end;
{ Kicks off the visuals for a delete/clear operation. ASurface contains the }
{ pre-change pixels of ARegion. In DeleteSelectedNodes this is called once  }
{ per deleted row, so the effects accumulate (particles are appended, never }
{ cleared here). ABudget caps this row's particle share of the batch.       }
procedure TSkiaVirtualTree.StartDeleteVisuals(const ARegion: TRectF; const AEffect: TSkiaTreeDeleteEffect; const ASurface: ISkSurface; const ARemovedHeight: Single; const ABudget: Integer);
begin
  case AEffect of
    deFadeOut:
      StartOverlayImage(ASurface, ARegion, False, ARemovedHeight);
    deSlideAway:
      StartOverlayImage(ASurface, ARegion, True, ARemovedHeight);
    deDustDisintegrate, dePixelSandFall, deShatter:
      SpawnParticles(ASurface, ARegion, AEffect, ABudget);
  end;
end;
{ Appends one fading/sliding overlay snapshot of a removed row. Additive by }
{ design: a batch delete pushes one record per visible row so all of them }
{ animate simultaneously; ClearAnimations resets the whole list.            }
procedure TSkiaVirtualTree.StartOverlayImage(const ASurface: ISkSurface; const ARegion: TRectF; const ASlide: Boolean; const ARemovedHeight: Single);
var
  LOverlay: TSkiaTreeOverlayAnim;
begin
  if ASurface = nil then
    Exit;
  LOverlay := Default(TSkiaTreeOverlayAnim);
  LOverlay.Active := True;
  LOverlay.Slide := ASlide;
  LOverlay.Image := ASurface.MakeImageSnapshot;
  LOverlay.Rect := ARegion;
  LOverlay.RemovedHeight := ARemovedHeight;
  LOverlay.Progress := 0;
  LOverlay.Duration := FEffects.AnimDuration;
  FOverlayAnims.Add(LOverlay);
end;
{ -------------------------------------------------------------------------- }
{ High-resolution 2x2 sand particle engine                                   }
{ -------------------------------------------------------------------------- }

{ Reads the captured row surface and appends one 2x2 grain per ink pixel.  }
{ Additive by design: never clears FParticles here (multi-delete spawns for }
{ every row); ClearAnimations is the only place particles are reset.        }
{ Background-matched pixels (RGB distance < SKTREE_BG_MATCH_TOLERANCE to any }
{ of Background / Row / RowAlternate / RowSelected) are skipped so the whole }
{ budget is spent on letters, icons, checkboxes and borders. ABudget caps  }
{ the grains per row so a batch of visible rows shares the user's          }
{ ParticleMaxCount fairly instead of the first row exhausting the pool.    }
procedure TSkiaVirtualTree.SpawnParticles(const ASurface: ISkSurface; const ARegion: TRectF; const AEffect: TSkiaTreeDeleteEffect; const ABudget: Integer);
var
  LPixmap: ISkPixmap;
  LPart: TSkiaTreeParticle;
  LColor: TAlphaColor;
  LBgColors: array[0..3] of TAlphaColor;
  LX, LY, LW, LH: Integer;
  LStep, LBudget: Integer;
  LDirX, LDirY, LDist: Single;
  LAngle, LSpeed, LDistC, LDistNorm: Single;
  LCX, LCY: Single;
  LIsBg: Boolean;
  LCap: Integer;
  I: Integer;
begin
  if ASurface = nil then
    Exit;
  LPixmap := ASurface.PeekPixels;
  if LPixmap = nil then
    Exit;

  LW := LPixmap.Width;
  LH := LPixmap.Height;
  LStep := EnsureRange(FEffects.ParticleSize, 1, 8); // sampling grid in px

  // Candidate background palette: pixels close to any of these are treated
  // as row chrome, not as ink. Sampling interior points of the capture (well
  // away from the rounded selection corners) keeps the dominant fill color.
  LBgColors[0] := FColors.Background;
  LBgColors[1] := FColors.Row;
  LBgColors[2] := FColors.RowAlternate;
  LBgColors[3] := FColors.RowSelected;

  LBudget := Max(1, ABudget);
  // Cap = particles already alive + this row's fair share, never past the
  // user's ParticleMaxCount and never past the global safety cap. This
  // keeps every row of the batch its own slice.
  LCap := Min(SKTREE_MAX_PARTICLES, Min(FEffects.ParticleMaxCount, FParticles.Count + LBudget));
  // Row center: dust grains disperse outward from here.
  LCX := ARegion.Left + ARegion.Width / 2;
  LCY := ARegion.Top + ARegion.Height / 2;

  LY := 0;
  while (LY + LStep <= LH) and (FParticles.Count < LCap) do
  begin
    LX := 0;
    while (LX + LStep <= LW) and (FParticles.Count < LCap) do
    begin
      // Sample the center of the 2x2 cell; skip transparent areas.
      LColor := SkTPixmapColor(LPixmap, Min(LW - 1, LX + (LStep div 2)), Min(LH - 1, LY + (LStep div 2)));
      if ((LColor shr 24) and $FF) >= 28 then
      begin
        // Skip the row background: only ink (letters, icons, lines) spawns.
        // The interior sample point avoids the rounded selection corners,
        // where the capture shows Background instead of RowSelected.
        LIsBg := False;
        for I := 0 to High(LBgColors) do
          if SkTColorDist2(LColor, LBgColors[I]) < Sqr(SKTREE_BG_MATCH_TOLERANCE) then
          begin
            LIsBg := True;
            Break;
          end;
        if LIsBg then
        begin
          LX := LX + LStep;
          Continue;
        end;
        LPart := Default(TSkiaTreeParticle);
        LPart.X := ARegion.Left + LX;
        LPart.Y := ARegion.Top + LY;
        LPart.SrcX := LX;
        LPart.SrcY := LY;
        LPart.Size := LStep;
        LPart.BaseSize := LStep;
        LPart.Color := LColor;
        case AEffect of
          deShatter:
            begin
              LPart.MaxLife := 0.80 + Random * 0.55;
              LPart.Life := LPart.MaxLife;
              LDirX := LPart.X - LCX;
              LDirY := LPart.Y - LCY;
              LDist := Max(1, Sqrt(LDirX * LDirX + LDirY * LDirY));
              LSpeed := 220 + Random * 420;
              LPart.VX := LDirX / LDist * LSpeed;
              LPart.VY := LDirY / LDist * LSpeed - 140;
              if FEffects.ParticleRotation then
                LPart.RotSpeed := Random * 640 - 320;
              // Shatter is instantaneous; a tiny stagger reads as an explosion.
              LPart.Delay := Random * 0.02;
            end;
          deDustDisintegrate:
            begin
              // Omnidirectional dust: outward drift from the row center mixed
              // with a fully random 360-degree jitter so grains escape up,
              // down, left and right alike.
              LAngle := Random * 2 * Pi;
              LDirX := LPart.X - LCX;
              LDirY := LPart.Y - LCY;
              LDistC := Max(1, Sqrt(LDirX * LDirX + LDirY * LDirY));
              LDistNorm := Min(1, LDistC / Max(1, ARegion.Width / 2));
              LSpeed := 55 + Random * 120;
              LPart.VX := (LDirX / LDistC * LDistNorm * 0.6 + Cos(LAngle)) * LSpeed;
              LPart.VY := (LDirY / LDistC * LDistNorm * 0.6 + Sin(LAngle)) * LSpeed;
              // Medium lives, staggered left-to-right so the row erodes
              // smoothly across its width instead of blinking out at once.
              LPart.MaxLife := 0.65 + (LX / Max(1, LW)) * 0.20 + Random * 0.20;
              LPart.Life := LPart.MaxLife;
              if FEffects.ParticleRotation then
                LPart.RotSpeed := Random * 90 - 45;
              LPart.Dust := True;
              LPart.CrossPhase := Random * 2 * Pi;
              LPart.FloatAccel := Random * 30 - 15;
              LPart.Delay := (LX / Max(1, LW)) * 0.10 + Random * 0.03;
              // Ash glows: dust grains are lightened toward white right at
              // spawn so the disintegration reads as hot embers drifting
              // off the letters, not as dim gray letter pixels.
              LPart.Color := SkTLerpColor(LPart.Color, $FFFFFFFF, SKTREE_DUST_BRIGHTEN);
            end;
        else
          begin
            // Gentle sand physics for the pixel-sand fall.
            LPart.VX := (Random - 0.5) * 28.0;
            LPart.VY := 12.0 + Random * 35.0;
            LPart.MaxLife := 0.80 + Random * 0.45;
            LPart.Life := LPart.MaxLife;
            if FEffects.ParticleRotation then
              LPart.RotSpeed := Random * 140 - 70;
            // Left-to-right wave across the captured region.
            LPart.Delay := (LX / Max(1, LW)) * 0.22 + Random * 0.06;
          end;
        end;
        LPart.Delay := Max(0, LPart.Delay);
        FParticles.Add(LPart);
      end;
      LX := LX + LStep;
    end;
    LY := LY + LStep;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Rendering - main entry point (worker thread, FTreeLock held)               }
{ -------------------------------------------------------------------------- }

{ Paints one complete frame of the tree into the back buffer canvas. }
procedure TSkiaVirtualTree.PaintTree(const ACanvas: ISkCanvas; const ADest: TRectF);
begin
  if (csDestroying in ComponentState) or (FColumns = nil) or (FVisibleY = nil) then
    Exit;
  {$IFDEF SKVT_VCL}
  FDrawOpacity := 1.0;
  {$ELSE}
  FDrawOpacity := Opacity;
  {$ENDIF}
  EnsureFonts;
  if FStructureDirty then
  begin
    RebuildVisibleCache;
    FStructureDirty := False;
  end;

  ACanvas.Save;
  try
    ACanvas.ClipRect(ADest);
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := FColors.Background;
    ACanvas.DrawRect(ADest, FPaintFill);

    if Assigned(FOnBeforeDraw) then
      FOnBeforeDraw(Self, ACanvas, ADest);

    // Content: rows, effect overlays, particles and the drop mark are clipped
    // to the area between the header and the footer band.
    ACanvas.Save;
    ACanvas.ClipRect(RectF(0, ContentTop, Width, FooterTop));
    DrawRowsRegion(ACanvas);
    DrawOverlayImage(ACanvas);
    DrawParticles(ACanvas);
    DrawDropMark(ACanvas);
    ACanvas.Restore;

    if FHeaderVisible and (FColumns.Count > 0) then
      DrawHeader(ACanvas);
    if FShowFooter then
      DrawFooter(ACanvas);
    DrawDragImage(ACanvas);
    DrawSearchBadge(ACanvas);
    DrawScrollbars(ACanvas);
    DrawDesignGhost(ACanvas);
    // The header visibility popup floats above everything else.
    if FMenuVisible then
      DrawHeaderMenu(ACanvas);
    // The open combo popup is the topmost layer.
    if FComboVisible then
      DrawComboPopup(ACanvas);
    // The custom hint floats above every other overlay (header, footer,
    // scrollbars and popups included).
    DrawHint(ACanvas);

    if Assigned(FOnAfterDraw) then
      FOnAfterDraw(Self, ACanvas, ADest);
  finally
    ACanvas.Restore;
  end;
end;
{ Main-thread Draw override: the base class already blitted the finished }
{ back-buffer image; nothing else to do here. FMX still routes design-time }
{ dashed frames through the inherited implementation.                      }
procedure TSkiaVirtualTree.Draw(const ACanvas: ISkCanvas; const ADest: TRectF; const AOpacity: Single);
begin
  // TSkiaCustomThreadedBase.Draw painted the snapshot; keep the chain intact.
  inherited Draw(ACanvas, ADest, AOpacity);
end;
{ Renders all falling grains with per-particle alpha fading. Every grain is }
{ a 2x2 rect of the color sampled from the captured row at its origin, so }
{ the tree visually crumbles into its own letter pixels. Dust grains fade  }
{ with a steeper curve so they evaporate instead of raining down.          }
procedure TSkiaVirtualTree.DrawParticles(const ACanvas: ISkCanvas);
var
  I: Integer;
  LAlpha: Byte;
  LColor: TAlphaColor;
begin
  if FParticles.Count = 0 then
    Exit;
  FPaintFill.Style := TSkPaintStyle.Fill;
  for I := 0 to FParticles.Count - 1 do
  begin
    if FParticles.List[I].Dust then
      // Dust: gentle evaporation - the alpha follows the life ratio almost
      // linearly (exponent 0.95) so glowing ash grains linger visible while
      // they drift and only thin out near the end of their life.
      LAlpha := Round(Power(EnsureRange(FParticles.List[I].Life / Max(0.01, FParticles.List[I].MaxLife), 0, 1), 0.95) * 255)
    else
      // Fast attack, slow tail: eased life ratio drives the alpha fade so the
      // sand thins out smoothly instead of popping.
      LAlpha := Round(Power(EnsureRange(FParticles.List[I].Life / Max(0.01, FParticles.List[I].MaxLife), 0, 1), 0.7) * 255);
    LColor := SkTMulColor(FParticles.List[I].Color, LAlpha / 255);
    FPaintFill.Color := LColor;
    ACanvas.DrawRect(RectF(FParticles.List[I].X, FParticles.List[I].Y, FParticles.List[I].X + FParticles.List[I].Size, FParticles.List[I].Y + FParticles.List[I].Size), FPaintFill);
  end;
end;
{ -------------------------------------------------------------------------- }
{ Rows                                                                        }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.DrawRowsRegion(const ACanvas: ISkCanvas);

  function ExpandEase: Single;
  begin
    Result := SkTEaseOutCubic(FExpandAnim.Progress);
  end;

var
  LContentTop: Single;
  LFirst, LLast, I: Integer;
  LRowRect: TRectF;
  LShift, LTop: Single;
  LEase: Single;
  LAlphaMul, LOffsetX: Single;
  LContentY: Single;
begin
  LContentTop := ContentTop;
  if FVisibleNodes.Count = 0 then
    Exit;

  // Determine the visible row window (plus one row of margin on each side).
  LFirst := RowIndexAtY(FScrollY - FDefaultNodeHeight);
  if LFirst < 0 then
    LFirst := 0;
  LLast := RowIndexAtY(FScrollY + ViewHeight + FDefaultNodeHeight);
  if LLast < 0 then
    LLast := FVisibleNodes.Count - 1;

  LEase := 1;
  if FExpandAnim.Active then
    LEase := ExpandEase;

  for I := LFirst to LLast do
  begin
    LContentY := FVisibleY[I];
    LShift := 0;

    // Rows below a deleted area glide up: each node carries its own
    // SlideOffsetY (0 for everything above the deleted region).
    LShift := LShift + FVisibleNodes[I].SlideOffsetY;

    // Expand / collapse: rows below the animated subtree slide with it.
    if FExpandAnim.Active then
    begin
      if FExpandAnim.Expanding then
      begin
        if LContentY >= FExpandAnim.AnchorY + FExpandAnim.Height - 0.5 then
          LShift := LShift - FExpandAnim.Height * (1 - LEase);
      end
      else if LContentY >= FExpandAnim.AnchorY - 0.5 then
        LShift := LShift + FExpandAnim.Height * (1 - LEase);
    end;

    LTop := LContentY - FScrollY + LContentTop + LShift;
    if (LTop > Height) or (LTop + FVisibleNodes[I].NodeHeight < LContentTop) then
      Continue;
    LRowRect := RectF(0, LTop, Width, LTop + FVisibleNodes[I].NodeHeight);

    LAlphaMul := 1;
    LOffsetX := 0;
    if FExpandAnim.Active and FExpandAnim.Expanding and (LContentY >= FExpandAnim.AnchorY - 0.5) and (LContentY < FExpandAnim.AnchorY + FExpandAnim.Height - 0.5) then
    begin
      // Row inside the subtree that is currently being revealed: draw it
      // clipped to the part of the subtree that is already "open".
      ACanvas.Save;
      ACanvas.ClipRect(RectF(0, FExpandAnim.AnchorY - FScrollY + LContentTop, Width, FExpandAnim.AnchorY - FScrollY + LContentTop + FExpandAnim.Height * LEase));
      if FEffects.ExpandEffect = eeFadeSlide then
        LAlphaMul := LEase;
      LOffsetX := -18 * (1 - LEase);
      DrawRow(ACanvas, I, LRowRect, LAlphaMul, LOffsetX);
      ACanvas.Restore;
    end
    else
      DrawRow(ACanvas, I, LRowRect, 1, 0);
  end;
end;

procedure TSkiaVirtualTree.DrawRow(const ACanvas: ISkCanvas; const ARowIndex: Integer; const ARowRect: TRectF; const AAlphaMul, AOffsetX: Single);
var
  LNode: PVirtualNode;
  LLevel: Integer;
  LRowAlpha: Single;
  LBgColor: TAlphaColor;
  LRect: TRectF;
  LSelected, LHot, LDisabled: Boolean;
  LMainLeft, LBaseX, LToggleX: Single;
  LClipRight: Single;
  LMainColumnIndex: Integer;
  LScale, LPop, LEase: Single;
  LCenter: TPointF;
  I: Integer;
  LColumn: TSkiaTreeColumn;
  LCellRect, LContentRect, LTextRect: TRectF;
  LText: string;
  LColumnLeft: Single;
  LCheckUsed: Single;
  LIconUsed: Single;
  LDefaultDraw: Boolean;
  LDidSave: Boolean;
  LIsParent: Boolean;
begin
  LNode := FVisibleNodes[ARowIndex];
  LLevel := FVisibleLevels[ARowIndex];
  LSelected := vsSelected in LNode.States;
  LHot := (LNode = FHotNode) and (not LSelected);
  LDisabled := vsDisabled in LNode.States;
  LRect := SkTOffsetRect(ARowRect, AOffsetX, 0);

  LRowAlpha := AAlphaMul;

  // Add-in effect transformation (fade / slide / pop-scale). LDidSave keeps
  // the Save/Restore pair balanced even if the cell-paint callbacks below
  // change the effect settings mid-draw.
  LDidSave := False;
  if (LNode.AnimProgress < 1) and (FEffects.AddNodeEffect <> aeNone) then
  begin
    LPop := SkTEaseOutBack(LNode.AnimProgress);
    case FEffects.AddNodeEffect of
      aeFadeIn:
        LRowAlpha := LRowAlpha * LNode.AnimProgress;
      aeSlideIn:
        begin
          // EaseOutCubic drives both travel directions so the row decelerates
          // into place instead of moving linearly: horizontally from the left
          // and vertically by the node's OffsetY (sub-nodes glide up from
          // below their parent).
          LEase := SkTEaseOutCubic(LNode.AnimProgress);
          LRowAlpha := LRowAlpha * Min(1, LEase * 1.6);
          LRect := SkTOffsetRect(LRect, -28 * (1 - LEase), LNode.OffsetY * (1 - LEase));
        end;
      aePopScale:
        begin
          LRowAlpha := LRowAlpha * Min(1, LNode.AnimProgress * 1.4);
          LScale := 0.78 + 0.22 * LPop;
          LCenter := PointF((LRect.Left + LRect.Right) / 2, (LRect.Top + LRect.Bottom) / 2);
          ACanvas.Save;
          ACanvas.Translate(LCenter.X, LCenter.Y);
          ACanvas.Scale(LScale, LScale);
          ACanvas.Translate(-LCenter.X, -LCenter.Y);
          LDidSave := True;
        end;
    end;
  end;

  // ---- Row background --------------------------------------------------------
  if LSelected then
    LBgColor := FColors.RowSelected
  else if Odd(ARowIndex) then
    LBgColor := FColors.RowAlternate
  else
    LBgColor := FColors.Row;
  if LHot and FHotTrack and (htpRowBackground in FHotTrackParts) then
    LBgColor := SkTLerpColor(LBgColor, FColors.RowHot, 0.65);
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(LBgColor, LRowAlpha);
  ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + SKTREE_ROW_VGAP, LRect.Right - 2, LRect.Bottom - SKTREE_ROW_VGAP), FSelectionBorderRadius, FSelectionBorderRadius, FPaintFill);

  // Hot tracking per HotTrackParts: the hovered row can receive a translucent
  // hot fill (RowHotBackground) plus a slim accent bar at its left edge
  // (RowBorder). Skipped for selected rows so the selection chrome stays
  // readable.
  if LHot and FHotTrack then
  begin
    if htpRowBackground in FHotTrackParts then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.RowHotBackground, LRowAlpha * FDrawOpacity);
      ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + SKTREE_ROW_VGAP, LRect.Right - 2, LRect.Bottom - SKTREE_ROW_VGAP), FSelectionBorderRadius, FSelectionBorderRadius, FPaintFill);
    end;
    if htpRowBorder in FHotTrackParts then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.RowHotBorder, LRowAlpha * FDrawOpacity);
      ACanvas.DrawRect(RectF(LRect.Left + 2, LRect.Top + SKTREE_ROW_VGAP + 2, LRect.Left + 4.5, LRect.Bottom - SKTREE_ROW_VGAP - 2), FPaintFill);
    end;
  end;

  // Focused rows get a slim accent bar at the left edge plus the configured
  // focus border color as a rounded outline.
  if (FFocusedNode = LNode) and LSelected then
  begin
    FPaintFill.Color := SkTMulColor(FColors.Accent, LRowAlpha);
    ACanvas.DrawRect(RectF(LRect.Left + 5, LRect.Top + 6, LRect.Left + 8, LRect.Bottom - 6), FPaintFill);
    if FColors.FocusBorderColor <> TAlphaColors.Null then
    begin
      FPaintStroke.Style := TSkPaintStyle.Stroke;
      FPaintStroke.StrokeWidth := 1.4;
      FPaintStroke.Color := SkTMulColor(FColors.FocusBorderColor, LRowAlpha * 0.85);
      ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + SKTREE_ROW_VGAP, LRect.Right - 2, LRect.Bottom - SKTREE_ROW_VGAP), FSelectionBorderRadius, FSelectionBorderRadius, FPaintStroke);
    end;
  end;

  // ---- Geometry of the main column -------------------------------------------
  if FColumns.VisibleCount > 0 then
  begin
    LMainColumnIndex := EnsureRange(FMainColumn, 0, FColumns.Count - 1);
    LMainLeft := ColumnScreenLeft(LMainColumnIndex);
  end
  else
  begin
    LMainColumnIndex := 0;
    LMainLeft := 0;
  end;
  LBaseX := LMainLeft + 4 + LLevel * FIndentWidth;
  LToggleX := LBaseX + SKTREE_TOGGLE_AREA / 2;

  // ---- Tree lines (L / T shaped connectors) ---------------------------------
  if FShowTreeLines and (LLevel > 0) and (FTreeLineStyle <> tlsNone) then
  begin
    // Clip the connectors to the main column so they never reach into
    // neighbouring columns; without columns the full width is available.
    if (FColumns.Count > 0) and (FColumns.VisibleCount > 0) then
      LClipRight := LMainLeft + FColumns[LMainColumnIndex].Width
    else
      LClipRight := LRect.Right;
    DrawTreeLines(ACanvas, LNode, LRect, LBaseX, LClipRight, LRowAlpha);
  end;

  // Parent nodes are visually emphasized: a light accent tint fills their row
  // background so the hierarchy can be grasped at a glance.
  LIsParent := HasChildren(LNode);
  if LIsParent and (not LSelected) then
  begin
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(SkTLerpColor(LBgColor, FColors.Accent, 0.07), LRowAlpha);
    ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + SKTREE_ROW_VGAP, LRect.Right - 2, LRect.Bottom - SKTREE_ROW_VGAP), FSelectionBorderRadius, FSelectionBorderRadius, FPaintFill);
  end;

  // ---- Expander ----------------------------------------------------------------
  if (LNode.ChildCount > 0) or (vsHasChildren in LNode.States) then
  begin
    if (FExpandAnim.Active) and (FExpandAnim.Node = LNode) then
    begin
      if FExpandAnim.Expanding then
        LPop := LNode.ExpandProgress * 90
      else
        LPop := (1 - LNode.ExpandProgress) * 90;
    end
    else if vsExpanded in LNode.States then
      LPop := 90
    else
      LPop := 0;
    DrawExpanderGlyph(ACanvas, LNode, LToggleX, (LRect.Top + LRect.Bottom) / 2, LPop, LRowAlpha);
  end;

  // ---- Check glyph -----------------------------------------------------------------
  LCheckUsed := 0;
  if LNode.CheckType <> ctNone then
  begin
    LCheckUsed := SKTREE_CHECK_AREA;
    DrawCheckGlyph(ACanvas, RectF(LBaseX + SKTREE_TOGGLE_AREA, (LRect.Top + LRect.Bottom) / 2 - SKTREE_CHECK_SIZE / 2, LBaseX + SKTREE_TOGGLE_AREA + SKTREE_CHECK_SIZE, (LRect.Top + LRect.Bottom) / 2 + SKTREE_CHECK_SIZE / 2), LNode, LRowAlpha);
  end;

  // ---- Node icon (folder for parents, document for leaves) ------------------------
  LIconUsed := 0;
  if FShowIcons and (ResolveNodeIcon(LNode) <> nikNone) then
  begin
    LIconUsed := SKTREE_ICON_AREA;
    DrawNodeIcon(ACanvas, LNode, RectF(LBaseX + SKTREE_TOGGLE_AREA + LCheckUsed, (LRect.Top + LRect.Bottom) / 2 - SKTREE_ICON_SIZE / 2, LBaseX + SKTREE_TOGGLE_AREA + LCheckUsed + SKTREE_ICON_SIZE, (LRect.Top + LRect.Bottom) / 2 + SKTREE_ICON_SIZE / 2), LRowAlpha);
  end;

  // ---- Cells -----------------------------------------------------------------------
  // Hot cell highlighting per HotTrackParts: the hovered cell (but not the
  // expander / check zone) can receive a translucent background fill and/or a
  // 1 px border. Inside the main column the highlight starts right of the
  // glyphs and is bounded by the main column's real width, so it never
  // bleeds into the neighbouring column.
  if FHotTrack and (not LSelected) and ((htpCellBackground in FHotTrackParts) or (htpCellBorder in FHotTrackParts)) and (FHotColumnIndex >= 0) and (LNode = FHotNode) and (not FHotInToggle) and (not FHotInCheck) and (FColumns.VisibleCount > 0) and (FHotColumnIndex < FColumns.Count) then
  begin
    LColumnLeft := ColumnScreenLeft(FHotColumnIndex);
    if FHotColumnIndex = LMainColumnIndex then
    begin
      // Main column: only the area right of the glyphs highlights; the right
      // edge follows the main column's actual width.
      LCellRect := RectF(LBaseX + SKTREE_TOGGLE_AREA + LCheckUsed + LIconUsed, LRect.Top + SKTREE_ROW_VGAP, LColumnLeft + FColumns[FHotColumnIndex].Width, LRect.Bottom - SKTREE_ROW_VGAP);
    end
    else
      LCellRect := RectF(LColumnLeft, LRect.Top + SKTREE_ROW_VGAP, LColumnLeft + FColumns[FHotColumnIndex].Width, LRect.Bottom - SKTREE_ROW_VGAP);
    if LCellRect.Width > 4 then
    begin
      if htpCellBackground in FHotTrackParts then
      begin
        FPaintFill.Style := TSkPaintStyle.Fill;
        FPaintFill.Color := SkTMulColor(FColors.CellHotBackground, LRowAlpha * FDrawOpacity);
        ACanvas.DrawRoundRect(LCellRect, 4, 4, FPaintFill);
      end;
      if htpCellBorder in FHotTrackParts then
      begin
        FPaintStroke.Style := TSkPaintStyle.Stroke;
        FPaintStroke.StrokeWidth := 1;
        FPaintStroke.Color := SkTMulColor(FColors.CellHotBorder, LRowAlpha * FDrawOpacity);
        ACanvas.DrawRoundRect(LCellRect, 4, 4, FPaintStroke);
      end;
    end;
  end;
  if FColumns.VisibleCount = 0 then
  begin
    // No columns defined: a single pseudo cell spans the whole width.
    LCellRect := RectF(LMainLeft, LRect.Top, Max(Width, LMainLeft + 200), LRect.Bottom);
    LContentRect := RectF(LBaseX + SKTREE_TOGGLE_AREA + LCheckUsed + LIconUsed + SKTREE_CELL_HPADDING, LRect.Top, LCellRect.Right - SKTREE_CELL_HPADDING, LRect.Bottom);
    LDefaultDraw := True;
    if Assigned(FOnDrawNode) then
      FOnDrawNode(Self, ACanvas, LNode, FMainColumn, LCellRect, LDefaultDraw);
    if Assigned(FOnBeforeCellPaint) then
      FOnBeforeCellPaint(Self, ACanvas, LNode, FMainColumn, cpmPaint, LCellRect, LContentRect);
    // The text is fetched once for drawing and for the match border below.
    LText := GetNodeText(LNode, FMainColumn);
    if LDefaultDraw then
    begin
      LTextRect := LContentRect;
      if Assigned(FOnPaintText) then
        FOnPaintText(Self, ACanvas, LNode, FMainColumn, LText, LTextRect, LDefaultDraw);
      if LDefaultDraw then
        DrawCellText(ACanvas, LNode, FMainColumn, LText, LTextRect, LRowAlpha, LIsParent);
    end;
    if Assigned(FOnAfterCellPaint) then
      FOnAfterCellPaint(Self, ACanvas, LNode, FMainColumn, cpmPaint, LCellRect, LContentRect);
    if CellTextHasActiveMatch(LText) then
      DrawCellMatchBorder(ACanvas, LCellRect, LRowAlpha);
  end
  else
  begin
    for I := 0 to FColumns.Count - 1 do
    begin
      LColumn := FColumns[I];
      if not (coVisible in LColumn.Options) then
        Continue;
      LCellRect := RectF(ColumnScreenLeft(I), LRect.Top, ColumnScreenLeft(I) + LColumn.Width, LRect.Bottom);
      if (LCellRect.Right >= 0) and (LCellRect.Left <= Width) then
      begin
        LContentRect := RectF(LCellRect.Left + SKTREE_CELL_HPADDING, LCellRect.Top, LCellRect.Right - SKTREE_CELL_HPADDING, LCellRect.Bottom);
        if I = LMainColumnIndex then
          LContentRect.Left := Max(LContentRect.Left, LBaseX + SKTREE_TOGGLE_AREA + LCheckUsed + LIconUsed + 2);
        LDefaultDraw := True;
        if Assigned(FOnDrawNode) then
          FOnDrawNode(Self, ACanvas, LNode, I, LCellRect, LDefaultDraw);
        if Assigned(FOnBeforeCellPaint) then
          FOnBeforeCellPaint(Self, ACanvas, LNode, I, cpmPaint, LCellRect, LContentRect);
        // The text is fetched once for drawing and for the match border below.
        LText := GetNodeText(LNode, I);
        if LDefaultDraw then
        begin
          if CellTypeOf(LColumn) = sctText then
          begin
            // Classic text cell: OnPaintText may still take over or tweak it.
            LTextRect := LContentRect;
            if Assigned(FOnPaintText) then
              FOnPaintText(Self, ACanvas, LNode, I, LText, LTextRect, LDefaultDraw);
            if LDefaultDraw then
              DrawCellText(ACanvas, LNode, I, LText, LTextRect, LRowAlpha, LIsParent);
          end
          else
          begin
            // Built-in cell types own their whole rendering; OnPaintText is
            // deliberately skipped because the text is a value carrier.
            DrawCellByType(ACanvas, LNode, I, CellTypeOf(LColumn), LText, LCellRect, LContentRect, LRowAlpha);
          end;
        end;
        if Assigned(FOnAfterCellPaint) then
          FOnAfterCellPaint(Self, ACanvas, LNode, I, cpmPaint, LCellRect, LContentRect);
        // Aqua inner border around any cell whose text contains the active
        // match (running type-ahead or FilterText).
        if CellTextHasActiveMatch(LText) then
          DrawCellMatchBorder(ACanvas, LCellRect, LRowAlpha);
        // Vertical grid line between columns
        if FShowGridLines then
        begin
          FPaintStroke.Style := TSkPaintStyle.Stroke;
          FPaintStroke.StrokeWidth := 1;
          FPaintStroke.Color := SkTMulColor(FColors.GridLine, LRowAlpha * 0.8);
          ACanvas.DrawLine(LCellRect.Right - 0.5, LRect.Top, LCellRect.Right - 0.5, LRect.Bottom, FPaintStroke);
        end;
      end;
    end;
  end;

  // Horizontal grid line at the lower edge of every row, drawn inside the
  // vertical gap so it stays clear of the rounded row backgrounds above and
  // below.
  if FShowGridLines then
  begin
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1;
    FPaintStroke.Color := SkTMulColor(FColors.GridLine, LRowAlpha * 0.8);
    ACanvas.DrawLine(LRect.Left + 2, LRect.Bottom - 0.5, LRect.Right - 2, LRect.Bottom - 0.5, FPaintStroke);
  end;

  // ---- Bookmark indicator -----------------------------------------------------
  // Drawn last so no later fill (parent tint, alternation, hot state, cell
  // painting) can cover it: bookmarked rows carry a subtle 1 px aqua frame
  // around the whole row plus the small aqua dot at the top-left corner,
  // the row-level counterpart of the tick in the scrollbar track. The dot
  // sits inside the frame clear of tree lines, expander, checkbox and icon
  // at every level and on multi-line rows.
  if vsBookmarked in LNode.States then
  begin
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1;
    FPaintStroke.Color := SkTAlphaMul(TAlphaColors.Aqua, LRowAlpha * FDrawOpacity * 0.55);
    ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + SKTREE_ROW_VGAP, LRect.Right - 2, LRect.Bottom - SKTREE_ROW_VGAP), FSelectionBorderRadius, FSelectionBorderRadius, FPaintStroke);
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTAlphaMul(TAlphaColors.Aqua, LRowAlpha * FDrawOpacity);
    ACanvas.DrawCircle(LRect.Left + 6.5, LRect.Top + SKTREE_ROW_VGAP + 4.5, 2.5, FPaintFill);
  end;

  // Undo the pop-scale transform.
  if LDidSave then
    ACanvas.Restore;
end;
{ -------------------------------------------------------------------------- }
{ Tree lines / node icons                                                     }
{ -------------------------------------------------------------------------- }

{ True when ANode is the last child of its parent that occupies a visible }
{ row - used to turn the vertical connector of the last child into an L.   }
function TSkiaVirtualTree.IsLastVisibleChild(ANode: PVirtualNode): Boolean;
var
  LSibling: PVirtualNode;
begin
  Result := False;
  if (ANode = nil) or (ANode.Parent = nil) then
    Exit;
  LSibling := ANode.Parent.LastChild;
  while LSibling <> nil do
  begin
    if LSibling = ANode then
      Exit(True);
    // Skip collapsed tails: their rows are not visible, so the connector of
    // the last *visible* sibling must still become an L.
    if (vsExpanded in LSibling.States) and (LSibling.TotalHeight > LSibling.NodeHeight) then
      Exit(False);
    LSibling := LSibling.PrevSibling;
  end;
end;
{ Draws real L/T-shaped tree connectors honouring TreeLineStyle (solid or  }
{ dotted) and TreeLineWidth. AClipRight bounds the drawing to the main }
{ column so the connectors never reach into neighbouring columns when }
{ the main column is narrow.                                            }
procedure TSkiaVirtualTree.DrawTreeLines(const ACanvas: ISkCanvas; ANode: PVirtualNode; const ARowRect: TRectF; const ABaseX, AClipRight: Single; const AAlphaMul: Single);
var
  LLevel, I: Integer;
  LPivotX, LRowMidY: Single;
  LLastChild: Boolean;
  LClipRect: TRectF;
begin
  LLevel := GetLevel(ANode);
  if LLevel <= 0 then
    Exit;
  // Clamp the connectors to the main column's width; without columns the
  // whole control width is available.
  if AClipRight > ARowRect.Left then
    LClipRect := RectF(ARowRect.Left, ARowRect.Top, AClipRight, ARowRect.Bottom)
  else
    LClipRect := ARowRect;
  ACanvas.Save;
  ACanvas.ClipRect(LClipRect);
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := FTreeLineWidth;
  if FTreeLineStyle = tlsDotted then
    FPaintStroke.PathEffect := TSkPathEffect.MakeDash([2, 3], 0)
  else
    FPaintStroke.PathEffect := nil;
  FPaintStroke.Color := SkTMulColor(FColors.TreeLine, AAlphaMul * 0.9);

  LRowMidY := (ARowRect.Top + ARowRect.Bottom) / 2;
  LLastChild := IsLastVisibleChild(ANode);

  // Vertical connectors for every ancestor level above the row. The pivot
  // of each level sits at the center of that level's expander column.
  for I := 0 to LLevel - 1 do
  begin
    LPivotX := ABaseX - (LLevel - I) * FIndentWidth + SKTREE_TOGGLE_AREA / 2;
    if (I = LLevel - 1) and LLastChild then
    begin
      // Direct parent and this row is its last visible child: the vertical
      // line stops at the row's middle and continues as the horizontal stub
      // (an L shape).
      ACanvas.DrawLine(LPivotX, ARowRect.Top, LPivotX, LRowMidY, FPaintStroke);
    end
    else
      ACanvas.DrawLine(LPivotX, ARowRect.Top, LPivotX, ARowRect.Bottom, FPaintStroke);
  end;

  // Horizontal stub from the parent's connector into the middle of the
  // child row (the "foot" of the L / T).
  LPivotX := ABaseX - FIndentWidth + SKTREE_TOGGLE_AREA / 2;
  ACanvas.DrawLine(LPivotX, LRowMidY, ABaseX + 1, LRowMidY, FPaintStroke);
  FPaintStroke.PathEffect := nil;
  ACanvas.Restore;
end;
{ Resolves which icon a node carries. Handlers may override the default     }
{ folder/document decision entirely (including nikNone to hide one node).    }
function TSkiaVirtualTree.ResolveNodeIcon(ANode: PVirtualNode): TSkNodeIconKind;
begin
  Result := nikNone;
  if ANode = nil then
    Exit;
  if not FShowIcons then
    Exit(nikNone);
  if HasChildren(ANode) then
  begin
    if vsExpanded in ANode.States then
      Result := nikFolderOpen
    else
      Result := nikFolder;
  end
  else
    Result := nikDocument;
  if Assigned(FOnGetNodeIcon) then
    FOnGetNodeIcon(Self, ANode, Result);
end;
{ Draws the icon of a node (built-in vector glyph or a fully custom one    }
{ supplied through OnDrawNodeIcon with ADefaultDraw = False).                }
procedure TSkiaVirtualTree.DrawNodeIcon(const ACanvas: ISkCanvas; ANode: PVirtualNode; const ARect: TRectF; const AAlphaMul: Single);
var
  LKind: TSkNodeIconKind;
  LDefaultDraw: Boolean;
  LColor: TAlphaColor;
begin
  LKind := ResolveNodeIcon(ANode);
  if (LKind = nikNone) or (not FShowIcons) then
    Exit;
  LDefaultDraw := True;
  if Assigned(FOnDrawNodeIcon) then
    FOnDrawNodeIcon(Self, ACanvas, ANode, ARect, LDefaultDraw);
  if not LDefaultDraw then
    Exit; // the handler painted its own icon
  if LKind in [nikFolder, nikFolderOpen] then
    LColor := SkTLerpColor(FColors.Accent, FColors.Text, 0.30)
  else
    LColor := SkTLerpColor(FColors.Text, FColors.Accent, 0.35);
  DrawIconGlyph(ACanvas, LKind, ARect, LColor, AAlphaMul);
end;
{ Pure vector glyphs: folder (closed/open) and document with folded corner. }
{ Everything is drawn with plain Skia primitives so no extra units are      }
{ required; all coordinates are relative to ARect.                           }
procedure TSkiaVirtualTree.DrawIconGlyph(const ACanvas: ISkCanvas; const AKind: TSkNodeIconKind; const ARect: TRectF; const AColor: TAlphaColor; const AAlphaMul: Single);
var
  LBodyTop: Single;
begin
  if AKind = nikNone then
    Exit;
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1.2;

  if AKind in [nikFolder, nikFolderOpen] then
  begin
    // Folder: a tab on the upper left, a main plate and - when open - a
    // slightly smaller front plate shifted downwards.
    FPaintFill.Color := SkTMulColor(AColor, AAlphaMul * 0.40);
    ACanvas.DrawRoundRect(RectF(ARect.Left, ARect.Top + ARect.Height * 0.12, ARect.Left + ARect.Width * 0.52, ARect.Top + ARect.Height * 0.30), 1.5, 1.5, FPaintFill);
    LBodyTop := ARect.Top + ARect.Height * 0.28;
    if AKind = nikFolderOpen then
    begin
      // back plate (dimmed) + bright front plate offset down/right
      FPaintFill.Color := SkTMulColor(AColor, AAlphaMul * 0.22);
      ACanvas.DrawRoundRect(RectF(ARect.Left, LBodyTop, ARect.Right, ARect.Bottom), 2, 2, FPaintFill);
      FPaintFill.Color := SkTMulColor(AColor, AAlphaMul * 0.62);
      ACanvas.DrawRoundRect(RectF(ARect.Left + ARect.Width * 0.10, ARect.Top + ARect.Height * 0.44, ARect.Left + ARect.Width * 0.90, ARect.Bottom), 2, 2, FPaintFill);
      FPaintStroke.Color := SkTMulColor(AColor, AAlphaMul * 0.95);
      ACanvas.DrawRoundRect(RectF(ARect.Left + ARect.Width * 0.10, ARect.Top + ARect.Height * 0.44, ARect.Left + ARect.Width * 0.90, ARect.Bottom), 2, 2, FPaintStroke);
    end
    else
    begin
      FPaintFill.Color := SkTMulColor(AColor, AAlphaMul * 0.34);
      ACanvas.DrawRoundRect(RectF(ARect.Left, LBodyTop, ARect.Right, ARect.Bottom), 2, 2, FPaintFill);
      FPaintStroke.Color := SkTMulColor(AColor, AAlphaMul * 0.85);
      ACanvas.DrawRoundRect(RectF(ARect.Left, LBodyTop, ARect.Right, ARect.Bottom), 2, 2, FPaintStroke);
    end;
  end
  else
  begin
    // Document: a page with a folded top-right corner and two text lines.
    FPaintFill.Color := SkTMulColor(AColor, AAlphaMul * 0.30);
    ACanvas.DrawRoundRect(RectF(ARect.Left + ARect.Width * 0.16, ARect.Top, ARect.Left + ARect.Width * 0.84, ARect.Bottom), 1.5, 1.5, FPaintFill);
    FPaintStroke.Color := SkTMulColor(AColor, AAlphaMul * 0.85);
    ACanvas.DrawRoundRect(RectF(ARect.Left + ARect.Width * 0.16, ARect.Top, ARect.Left + ARect.Width * 0.84, ARect.Bottom), 1.5, 1.5, FPaintStroke);
    // fold (small triangle suggestion at the top right corner)
    ACanvas.DrawLine(ARect.Left + ARect.Width * 0.68, ARect.Top, ARect.Left + ARect.Width * 0.84, ARect.Top + ARect.Height * 0.18, FPaintStroke);
    // text lines inside the page
    ACanvas.DrawLine(ARect.Left + ARect.Width * 0.28, ARect.Top + ARect.Height * 0.45, ARect.Left + ARect.Width * 0.72, ARect.Top + ARect.Height * 0.45, FPaintStroke);
    ACanvas.DrawLine(ARect.Left + ARect.Width * 0.28, ARect.Top + ARect.Height * 0.65, ARect.Left + ARect.Width * 0.62, ARect.Top + ARect.Height * 0.65, FPaintStroke);
  end;
end;
{ -------------------------------------------------------------------------- }
{ Match highlighting                                                          }
{ -------------------------------------------------------------------------- }

{ The text every cell is matched against while highlighting: the running }
{ type-ahead first, the active FilterText as fallback ('' = no matching). }
function TSkiaVirtualTree.ActiveMatchText: string;
begin
  if FSearchText <> '' then
    Result := FSearchText
  else
    Result := FFilterText;
end;
{ True when AText contains the active match text (case-insensitive). }
function TSkiaVirtualTree.CellTextHasActiveMatch(const AText: string): Boolean;
var
  LNeedle: string;
begin
  LNeedle := ActiveMatchText;
  Result := (LNeedle <> '') and ContainsText(AText, LNeedle);
end;
{ Paints a translucent aqua rounded rect behind every occurrence of the }
{ active match text inside AText. The prefix width locates the span and  }
{ the match width sizes it, both measured with the very font that draws  }
{ the glyphs, so highlight and text stay in sync under any alignment.    }
{ FPaintFill is handed back to the caller prepared for the text itself.  }
procedure TSkiaVirtualTree.DrawMatchSpans(const ACanvas: ISkCanvas; const AText: string; const AX, ABaselineY, AAlphaMul: Single; const ATextColor: TAlphaColor);
var
  LNeedle, LTextUp, LNeedleUp: string;
  LPos, LLen: Integer;
  LPrefixW, LMatchW: Single;
begin
  LNeedle := ActiveMatchText;
  if (LNeedle = '') or (AText = '') then
    Exit;
  LTextUp := AnsiUpperCase(AText);
  LNeedleUp := AnsiUpperCase(LNeedle);
  LPos := PosEx(LNeedleUp, LTextUp, 1);
  while LPos > 0 do
  begin
    LLen := Min(Length(LNeedle), Length(AText) - LPos + 1);
    LPrefixW := TextWidth(Copy(AText, 1, LPos - 1));
    LMatchW := TextWidth(Copy(AText, LPos, LLen));
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTAlphaMul(TAlphaColors.Aqua, 0.30 * AAlphaMul);
    ACanvas.DrawRoundRect(RectF(AX + LPrefixW - 1, ABaselineY + FFontAscent - 1.5, AX + LPrefixW + LMatchW + 1, ABaselineY + FFontDescent + 1.5), 3, 3, FPaintFill);
    LPos := PosEx(LNeedleUp, LTextUp, LPos + LLen);
  end;
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(ATextColor, AAlphaMul);
end;
{ 1 px aqua inner border of a cell whose text contains an active match; }
{ the rect follows the row background (inside the vertical row gap).    }
procedure TSkiaVirtualTree.DrawCellMatchBorder(const ACanvas: ISkCanvas; const ACellRect: TRectF; const AAlphaMul: Single);
begin
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1;
  FPaintStroke.Color := SkTAlphaMul(TAlphaColors.Aqua, AAlphaMul * FDrawOpacity);
  ACanvas.DrawRoundRect(RectF(ACellRect.Left + 1, ACellRect.Top + SKTREE_ROW_VGAP + 1, ACellRect.Right - 1, ACellRect.Bottom - SKTREE_ROW_VGAP - 1), 3, 3, FPaintStroke);
end;
{ -------------------------------------------------------------------------- }
{ Cell text                                                                   }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.DrawCellText(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellText: string; const ATextRect: TRectF; const AAlphaMul: Single; const ABold: Boolean);
var
  LColor: TAlphaColor;
  LAlignment: TAlignment;
  LText: string;
  LX, LBaselineY: Single;
  LLines: TStringList;
  LLine: string;
  LMaxWidth, LY: Single;
  LEmbolden: Boolean;
begin
  if (ACellText = '') or (ATextRect.Width <= 2) then
    Exit;
  if vsDisabled in ANode.States then
    LColor := FColors.TextDisabled
  else
    LColor := FColors.Text;

  if (AColumn >= 0) and (AColumn < FColumns.Count) then
    LAlignment := FColumns[AColumn].Alignment
  else
    LAlignment := taLeftJustify;

  // Hot font per HotTrackParts: the text of the hovered cell switches to the
  // dedicated CellHotText color so the content itself signals the hover even
  // without any background or border.
  if FHotTrack and (htpCellFont in FHotTrackParts) and (ANode = FHotNode) and (FHotColumnIndex = AColumn) and (not (vsDisabled in ANode.States)) then
    LColor := FColors.CellHotText;

  // Parent nodes are drawn with synthetic bold + a light accent tint so the
  // hierarchy pops out immediately.
  LEmbolden := ABold and (not (vsDisabled in ANode.States));
  if ABold then
    LColor := SkTLerpColor(LColor, FColors.Accent, 0.18);
  FFont.Embolden := LEmbolden;

  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(LColor, AAlphaMul);

  if vsMultiline in ANode.States then
  begin
    // Greedy word wrap into the available cell width.
    LLines := TStringList.Create;
    try
      LMaxWidth := ATextRect.Width;
      LLine := '';
      for var LWord in ACellText.Split([' ']) do
      begin
        if LLine = '' then
          LLine := LWord
        else if TextWidth(LLine + ' ' + LWord) <= LMaxWidth then
          LLine := LLine + ' ' + LWord
        else
        begin
          LLines.Add(LLine);
          LLine := LWord;
        end;
      end;
      if LLine <> '' then
        LLines.Add(LLine);
      LY := ATextRect.Top + 2;
      ACanvas.Save;
      ACanvas.ClipRect(ATextRect);
      for var LLineText in LLines do
      begin
        if LY + FFontLineHeight > ATextRect.Bottom then
          Break;
        LBaselineY := LY - FFontAscent;
        case LAlignment of
          taRightJustify:
            LX := ATextRect.Right - TextWidth(LLineText);
          taCenter:
            LX := (ATextRect.Left + ATextRect.Right - TextWidth(LLineText)) / 2;
        else
          LX := ATextRect.Left;
        end;
        DrawMatchSpans(ACanvas, LLineText, LX, LBaselineY, AAlphaMul, LColor);
        ACanvas.DrawSimpleText(LLineText, LX, LBaselineY, FFont, FPaintFill);
        LY := LY + FFontLineHeight + 2;
      end;
      ACanvas.Restore;
    finally
      LLines.Free;
    end;
    FFont.Embolden := False;
    Exit;
  end;

  // Single line with ellipsis.
  LText := EllipsizeText(ACellText, ATextRect.Width);
  LBaselineY := ATextRect.Top + (ATextRect.Height - FFontLineHeight) / 2 - FFontAscent;
  case LAlignment of
    taRightJustify:
      LX := ATextRect.Right - TextWidth(LText);
    taCenter:
      LX := (ATextRect.Left + ATextRect.Right - TextWidth(LText)) / 2;
  else
    LX := ATextRect.Left;
  end;
  ACanvas.Save;
  ACanvas.ClipRect(ATextRect);
  DrawMatchSpans(ACanvas, LText, LX, LBaselineY, AAlphaMul, LColor);
  ACanvas.DrawSimpleText(LText, LX, LBaselineY, FFont, FPaintFill);
  ACanvas.Restore;
  FFont.Embolden := False;
end;

function TSkiaVirtualTree.EllipsizeText(const AText: string; const AMaxWidth: Single): string;
const
  Ellipsis = '...';
var
  LLo, LHi, LMid: Integer;
begin
  if (AText = '') or (TextWidth(AText) <= AMaxWidth) then
    Exit(AText);
  LLo := 0;
  LHi := Length(AText);
  while LLo < LHi do
  begin
    LMid := (LLo + LHi + 1) div 2;
    if TextWidth(Copy(AText, 1, LMid) + Ellipsis) <= AMaxWidth then
      LLo := LMid
    else
      LHi := LMid - 1;
  end;
  if LLo <= 0 then
    Exit(Ellipsis);
  Result := Copy(AText, 1, LLo) + Ellipsis;
end;
{ -------------------------------------------------------------------------- }
{ Glyphs                                                                      }
{ -------------------------------------------------------------------------- }

{ Configurable expander. Four modes, in order of preference:
    1. Both images assigned  -> smooth alpha crossfade between them driven
                                 by the node's ExpandProgress.
    2. One image assigned     -> the single image rotates with the progress.
    3. No images              -> vector chevron using ArrowColor /
                                 ArrowExpandedColor / ArrowHotColor + ArrowSize.
  The toggle area is SKTREE_TOGGLE_AREA wide; images are centered in it. }
procedure TSkiaVirtualTree.DrawExpanderGlyph(const ACanvas: ISkCanvas; const ANode: PVirtualNode; const ACX, ACY: Single; const AAngle: Single; const AAlphaMul: Single);
var
  LSize, LHalf, LQuarter: Single;
  LProgress: Single;
  LExpanded: Boolean;
begin
  LSize := FArrowSize;
  // ExpandProgress drives the crossfade/rotation; outside an animation it is
  // already settled at 0 or 1 by ExpandNode/CollapseNode.
  LProgress := EnsureRange(ANode.ExpandProgress, 0, 1);
  if (FExpandAnim.Active) and (FExpandAnim.Node = ANode) then
    LExpanded := FExpandAnim.Expanding
  else
    LExpanded := vsExpanded in ANode.States;

  if (FExpandImageClosed <> nil) and (FExpandImageOpen <> nil) then
  begin
    // 1. Crossfade between closed and open images.
    FPaintImage.Alpha := Round(255 * AAlphaMul * (1 - LProgress));
    ACanvas.DrawImage(FExpandImageClosed, ACX - FExpandImageClosed.Width / 2, ACY - FExpandImageClosed.Height / 2, FPaintImage);
    FPaintImage.Alpha := Round(255 * AAlphaMul * LProgress);
    ACanvas.DrawImage(FExpandImageOpen, ACX - FExpandImageOpen.Width / 2, ACY - FExpandImageOpen.Height / 2, FPaintImage);
    Exit;
  end;

  if (FExpandImageClosed <> nil) or (FExpandImageOpen <> nil) then
  begin
    // 2. Single image rotating from -90 (collapsed) to 0 (expanded).
    if FExpandImageOpen <> nil then
    begin
      ACanvas.Save;
      ACanvas.Rotate(-90 + 90 * LProgress, ACX, ACY);
      FPaintImage.Alpha := Round(255 * AAlphaMul);
      ACanvas.DrawImage(FExpandImageOpen, ACX - FExpandImageOpen.Width / 2, ACY - FExpandImageOpen.Height / 2, FPaintImage);
      ACanvas.Restore;
    end
    else
    begin
      ACanvas.Save;
      ACanvas.Rotate(90 - 90 * LProgress, ACX, ACY);
      FPaintImage.Alpha := Round(255 * AAlphaMul);
      ACanvas.DrawImage(FExpandImageClosed, ACX - FExpandImageClosed.Width / 2, ACY - FExpandImageClosed.Height / 2, FPaintImage);
      ACanvas.Restore;
    end;
    Exit;
  end;

  // 3. Vector chevron with the three configurable arrow colors.
  LHalf := LSize / 2;
  LQuarter := LSize / 4;
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1.8;
  if (ANode = FHotNode) and FHotInToggle and FHotTrack and (htpExpander in FHotTrackParts) and (FHeaderHotIndex < 0) then
  begin
    // Hovering the expander: hot wash behind the chevron plus the hot color.
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(FColors.HotTrackColor, AAlphaMul * FDrawOpacity * 0.7);
    ACanvas.DrawCircle(ACX, ACY, LSize * 1.4, FPaintFill);
    FPaintStroke.Color := SkTMulColor(FColors.ArrowHotColor, AAlphaMul);
  end
  else if (ANode = FHotNode) and (FHeaderHotIndex < 0) then
    FPaintStroke.Color := SkTMulColor(FColors.ArrowHotColor, AAlphaMul)
  else if LExpanded then
    FPaintStroke.Color := SkTMulColor(FColors.ArrowExpandedColor, AAlphaMul)
  else
    FPaintStroke.Color := SkTMulColor(FColors.ArrowColor, AAlphaMul);
  ACanvas.Save;
  if Abs(AAngle) > 0.01 then
    ACanvas.Rotate(AAngle, ACX, ACY);
  ACanvas.DrawLine(ACX - LQuarter, ACY - LHalf, ACX + LQuarter, ACY, FPaintStroke);
  ACanvas.DrawLine(ACX - LQuarter, ACY + LHalf, ACX + LQuarter, ACY, FPaintStroke);
  ACanvas.Restore;
end;
{ Checkbox / radio glyph, including the "mixed" state of tri-state parents. }
procedure TSkiaVirtualTree.DrawCheckGlyph(const ACanvas: ISkCanvas; const ARect: TRectF; ANode: PVirtualNode; const AAlphaMul: Single);
var
  LCenterX, LCenterY: Single;
begin
  LCenterX := (ARect.Left + ARect.Right) / 2;
  LCenterY := (ARect.Top + ARect.Bottom) / 2;
  // Hovering the check glyph: hot wash behind it so the click target reads.
  if FHotTrack and FHotInCheck and (ANode = FHotNode) and (htpCheck in FHotTrackParts) then
  begin
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(FColors.HotTrackColor, AAlphaMul * FDrawOpacity * 0.7);
    ACanvas.DrawRoundRect(RectF(ARect.Left - 3, ARect.Top - 3, ARect.Right + 3, ARect.Bottom + 3), 4, 4, FPaintFill);
  end;
  if ANode.CheckType = ctRadioButton then
  begin
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1.5;
    if ANode.CheckState = csChecked then
      FPaintStroke.Color := SkTMulColor(FColors.CheckMark, AAlphaMul)
    else
      FPaintStroke.Color := SkTMulColor(FColors.Text, AAlphaMul * 0.45);
    ACanvas.DrawCircle(LCenterX, LCenterY, SKTREE_CHECK_SIZE / 2, FPaintStroke);
    if ANode.CheckState = csChecked then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.CheckMark, AAlphaMul);
      ACanvas.DrawCircle(LCenterX, LCenterY, SKTREE_CHECK_SIZE / 4, FPaintFill);
    end;
    Exit;
  end;
  // Check boxes
  if ANode.CheckState = csUnchecked then
  begin
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1.5;
    FPaintStroke.Color := SkTMulColor(FColors.Text, AAlphaMul * 0.45);
    ACanvas.DrawRoundRect(ARect, 3.5, 3.5, FPaintStroke);
  end
  else
  begin
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(FColors.CheckMark, AAlphaMul);
    ACanvas.DrawRoundRect(ARect, 3.5, 3.5, FPaintFill);
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1.9;
    FPaintStroke.Color := SkTMulColor($FFFFFFFF, AAlphaMul);
    if ANode.CheckState = csMixed then
      // mixed: a horizontal dash
      ACanvas.DrawLine(ARect.Left + ARect.Width * 0.25, LCenterY, ARect.Right - ARect.Width * 0.25, LCenterY, FPaintStroke)
    else
    begin
      // check mark
      ACanvas.DrawLine(ARect.Left + ARect.Width * 0.24, LCenterY + 1, ARect.Left + ARect.Width * 0.44, ARect.Bottom - ARect.Height * 0.26, FPaintStroke);
      ACanvas.DrawLine(ARect.Left + ARect.Width * 0.44, ARect.Bottom - ARect.Height * 0.26, ARect.Right - ARect.Width * 0.2, ARect.Top + ARect.Height * 0.24, FPaintStroke);
    end;
  end;
end;
{ Small chevron in the header indicating the sort direction. }
procedure TSkiaVirtualTree.DrawSortGlyph(const ACanvas: ISkCanvas; const ACX, ACY, ASize: Single; const AAscending: Boolean; const AColor: TAlphaColor);
var
  LHalf, LQuarter: Single;
begin
  LHalf := ASize / 2;
  LQuarter := ASize / 4;
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1.6;
  FPaintStroke.Color := AColor;
  if AAscending then
  begin
    ACanvas.DrawLine(ACX - LHalf, ACY + LQuarter, ACX, ACY - LQuarter, FPaintStroke);
    ACanvas.DrawLine(ACX, ACY - LQuarter, ACX + LHalf, ACY + LQuarter, FPaintStroke);
  end
  else
  begin
    ACanvas.DrawLine(ACX - LHalf, ACY - LQuarter, ACX, ACY + LQuarter, FPaintStroke);
    ACanvas.DrawLine(ACX, ACY + LQuarter, ACX + LHalf, ACY - LQuarter, FPaintStroke);
  end;
end;
{ -------------------------------------------------------------------------- }
{ Header                                                                      }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.DrawHeader(const ACanvas: ISkCanvas);
var
  LX, LRight, LScreenLeft, LScreenRight: Single;
  I: Integer;
  LInsertCol: Integer;
  LColumn: TSkiaTreeColumn;
  LRect: TRectF;
  LText: string;
  LInsertX: Single;
begin
  if (not FHeaderVisible) or (FColumns = nil) or (FColumns.Count = 0) then
    Exit; // nothing to render - avoid an empty header bar
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := FColors.HeaderBackground;
  ACanvas.DrawRect(RectF(0, 0, Width, FHeaderHeight), FPaintFill);

  // Bottom border of the header.
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1;
  FPaintStroke.Color := FColors.HeaderBorder;
  ACanvas.DrawLine(0, FHeaderHeight - 0.5, Width, FHeaderHeight - 0.5, FPaintStroke);

  LX := 0; // content-space left edge; FScrollX applied per column
  for I := 0 to FColumns.Count - 1 do
  begin
    LColumn := FColumns[I];
    if not (coVisible in LColumn.Options) then
      Continue;
    LRight := LX + LColumn.Width;
    // ColumnScreenLeft centralizes the FixedColumns pinning rule.
    LScreenLeft := ColumnScreenLeft(I);
    LScreenRight := LScreenLeft + LColumn.Width;
    if (LScreenRight > 0) and (LScreenLeft < Width) then
    begin
      LRect := RectF(LScreenLeft, 0, LScreenRight, FHeaderHeight);
      // Header hover per HotTrackParts: pressed columns keep the classic
      // HeaderHot press tint; the hovered one can additionally light up its
      // background, border and/or font.
      if (I = FHeaderPressedIndex) or ((I = FHeaderHotIndex) and FHotTrack and ((htpHeaderBackground in FHotTrackParts) or (htpHeaderBorder in FHotTrackParts) or (htpHeaderFont in FHotTrackParts))) then
      begin
        if (I = FHeaderPressedIndex) or (htpHeaderBackground in FHotTrackParts) then
        begin
          FPaintFill.Style := TSkPaintStyle.Fill;
          if I = FHeaderPressedIndex then
            FPaintFill.Color := FColors.HeaderHot
          else
            FPaintFill.Color := SkTMulColor(FColors.HeaderHotBackground, FDrawOpacity);
          ACanvas.DrawRect(LRect, FPaintFill);
        end;
        if (I = FHeaderHotIndex) and FHotTrack and (htpHeaderBorder in FHotTrackParts) then
        begin
          FPaintStroke.Style := TSkPaintStyle.Stroke;
          FPaintStroke.StrokeWidth := 1;
          FPaintStroke.Color := SkTMulColor(FColors.HeaderHotBorder, FDrawOpacity);
          ACanvas.DrawRect(RectF(LRect.Left + 0.5, LRect.Top + 0.5, LRect.Right - 0.5, LRect.Bottom - 0.5), FPaintStroke);
        end;
      end;
      if LColumn.Text <> '' then
      begin
        FPaintFill.Style := TSkPaintStyle.Fill;
        if (I = FHeaderHotIndex) and FHotTrack and (htpHeaderFont in FHotTrackParts) then
          FPaintFill.Color := FColors.HeaderHotText
        else
          FPaintFill.Color := FColors.HeaderText;
        LText := EllipsizeText(LColumn.Text, LRect.Width - 2 * SKTREE_CELL_HPADDING - 14);
        ACanvas.Save;
        ACanvas.ClipRect(LRect);
        ACanvas.DrawSimpleText(LText, LRect.Left + SKTREE_CELL_HPADDING, (FHeaderHeight - FHeaderFontLineHeight) / 2 - FHeaderFontAscent, FSkHeaderFont, FPaintFill);
        ACanvas.Restore;
      end;
      if LColumn.SortDirection <> sdNone then
        DrawSortGlyph(ACanvas, LScreenRight - 12, FHeaderHeight / 2, 8, LColumn.SortDirection = sdAscending, FColors.HeaderText);
      if FShowGridLines then
      begin
        FPaintStroke.Style := TSkPaintStyle.Stroke;
        FPaintStroke.StrokeWidth := 1;
        FPaintStroke.Color := FColors.HeaderBorder;
        ACanvas.DrawLine(LScreenRight - 0.5, 6, LScreenRight - 0.5, FHeaderHeight - 6, FPaintStroke);
      end;
    end;
    LX := LRight;
  end;

  // Column reorder: ghost badge + insertion line.
  if (FHeaderDragIndex >= 0) and (FHeaderDragIndex < FColumns.Count) then
  begin
    LInsertX := 0;
    I := 0;
    // Map the visible insertion index back onto the collection index of the
    // visible column at that position - exactly like MouseUp does before it
    // moves the item - so hidden columns never shift the line.
    LInsertCol := -1;
    for var LCol := 0 to FColumns.Count - 1 do
    begin
      if not (coVisible in FColumns[LCol].Options) then
        Continue;
      if I = FHeaderInsertIndex then
      begin
        LInsertCol := LCol;
        Break;
      end;
      Inc(I);
    end;
    if LInsertCol >= 0 then
      // Screen position of that column's left edge (honours pinning).
      LInsertX := ColumnScreenLeft(LInsertCol)
    else
    begin
      // Past the last visible column: the line sits at the last visible
      // column's screen right edge (pinning-aware), or the content end.
      LInsertCol := -1;
      for var LCol2 := FColumns.Count - 1 downto 0 do
        if coVisible in FColumns[LCol2].Options then
        begin
          LInsertCol := LCol2;
          Break;
        end;
      if LInsertCol >= 0 then
        LInsertX := ColumnScreenLeft(LInsertCol) + FColumns[LInsertCol].Width
      else
        LInsertX := 0;
    end;

    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(FColors.Accent, 0.9);
    ACanvas.DrawRect(RectF(LInsertX - 1.5, 2, LInsertX + 1.5, FHeaderHeight - 2), FPaintFill);

    LRect := RectF(Max(4, FLastMousePos.X - 60), 4, Min(Width - 4, FLastMousePos.X + 60), FHeaderHeight - 4);
    FPaintFill.Color := SkTMulColor(FColors.Accent, 0.35);
    ACanvas.DrawRoundRect(LRect, 6, 6, FPaintFill);
    FPaintFill.Color := FColors.HeaderText;
    ACanvas.Save;
    ACanvas.ClipRect(LRect);
    ACanvas.DrawSimpleText(EllipsizeText(FColumns[FHeaderDragIndex].Text, LRect.Width - 12), LRect.Left + 6, (FHeaderHeight - FHeaderFontLineHeight) / 2 - FHeaderFontAscent, FSkHeaderFont, FPaintFill);
    ACanvas.Restore;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Header column-visibility popup (pure Skia, themed)                          }
{ -------------------------------------------------------------------------- }

{ Layout of the popup: one row per column, a fixed caption row on top. }
function TSkiaVirtualTree.HeaderMenuRect: TRectF;
const
  LRowH = 24;
  LPad = 6;
begin
  Result := RectF(0, 0, 0, 0);
  if not FMenuVisible then
    Exit;
  Result := RectF(FMenuAnchor.X, FMenuAnchor.Y, FMenuAnchor.X + 180, FMenuAnchor.Y + LPad * 2 + 20 + LRowH * Max(1, FColumns.Count));
  // Keep the menu inside the control.
  if Result.Right > Width - 4 then
    Result := RectF(Max(4, Width - 4 - Result.Width), Result.Top, Width - 4, Result.Bottom);
  if Result.Bottom > Height - 4 then
    Result := RectF(Result.Left, Max(4, Height - 4 - Result.Height), Result.Right, Height - 4);
end;
{ Index of the menu entry under the cursor, -1 when outside the list. }
function TSkiaVirtualTree.HeaderMenuEntryAt(const AX, AY: Single): Integer;
var
  LRect: TRectF;
  LRowH, LPad: Single;
  LRel: Single;
begin
  Result := -1;
  LRect := HeaderMenuRect;
  if LRect.IsEmpty then
    Exit;
  LRowH := 24;
  LPad := 6;
  LRel := AY - LRect.Top - LPad - 20; // below the caption
  if (LRel < 0) or (AX < LRect.Left + 4) or (AX > LRect.Right - 4) then
    Exit;
  Result := Trunc(LRel / LRowH);
  if Result >= FColumns.Count then
    Result := -1;
end;

procedure TSkiaVirtualTree.CloseHeaderMenu;
begin
  if FMenuVisible then
  begin
    FMenuVisible := False;
    FMenuHotIndex := -1;
    VisualChanged;
  end;
end;
{ Renders the popup with the active theme colors: panel in HeaderBackground,
  border in HeaderBorder, the hovered entry in HotTrackColor. No FMX menus
  and no screen-coordinate conversion are involved. }
procedure TSkiaVirtualTree.DrawHeaderMenu(const ACanvas: ISkCanvas);
const
  LRowH = 24;
  LPad = 6;
var
  LRect: TRectF;
  I: Integer;
  LEntryRect: TRectF;
  LText: string;
begin
  if not FMenuVisible then
    Exit;
  LRect := HeaderMenuRect;
  if LRect.IsEmpty then
    Exit;

  // Panel with border and a soft drop shadow suggestion.
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor($FF000000, FDrawOpacity * 0.35);
  ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + 3, LRect.Right + 2, LRect.Bottom + 3), 8, 8, FPaintFill);
  FPaintFill.Color := SkTMulColor(FColors.HeaderBackground, FDrawOpacity);
  ACanvas.DrawRoundRect(LRect, 8, 8, FPaintFill);
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1;
  FPaintStroke.Color := SkTMulColor(FColors.HeaderBorder, FDrawOpacity);
  ACanvas.DrawRoundRect(LRect, 8, 8, FPaintStroke);

  // Caption.
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(FColors.HeaderText, FDrawOpacity * 0.8);
  ACanvas.DrawSimpleText('Columns', LRect.Left + LPad + 4, LRect.Top + LPad + 14 - FFontAscent, FFont, FPaintFill);

  for I := 0 to FColumns.Count - 1 do
  begin
    LEntryRect := RectF(LRect.Left + LPad, LRect.Top + LPad + 20 + I * LRowH, LRect.Right - LPad, LRect.Top + LPad + 20 + (I + 1) * LRowH);
    if (FMenuHotIndex = I) and FHotTrack then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.HotTrackColor, FDrawOpacity * 0.9);
      ACanvas.DrawRoundRect(LEntryRect, 5, 5, FPaintFill);
    end;
    // Visibility tick box.
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1.4;
    if coVisible in FColumns[I].Options then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.Accent, FDrawOpacity);
      ACanvas.DrawRoundRect(RectF(LEntryRect.Left + 6, LEntryRect.Top + 6, LEntryRect.Left + 18, LEntryRect.Top + 18), 3, 3, FPaintFill);
    end
    else
    begin
      FPaintStroke.Color := SkTMulColor(FColors.Text, FDrawOpacity * 0.4);
      ACanvas.DrawRoundRect(RectF(LEntryRect.Left + 6, LEntryRect.Top + 6, LEntryRect.Left + 18, LEntryRect.Top + 18), 3, 3, FPaintStroke);
    end;
    // Column title (fallback when the column has no caption yet).
    if FColumns[I].Text <> '' then
      LText := FColumns[I].Text
    else
      LText := 'Column ' + IntToStr(I);
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(FColors.Text, FDrawOpacity);
    ACanvas.Save;
    ACanvas.ClipRect(LEntryRect);
    ACanvas.DrawSimpleText(EllipsizeText(LText, LEntryRect.Width - 34), LEntryRect.Left + 26, LEntryRect.Top + (LRowH - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
    ACanvas.Restore;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Cell-type painters (combo / rating / progress / sparkline / toolbar)      }
{ -------------------------------------------------------------------------- }

{ Effective cell type of a column honouring both the CellType property and }
{ the coXXX mirror flags in Options.                                       }
class function TSkiaVirtualTree.CellTypeOf(const AColumn: TSkiaTreeColumn): TSkCellType;
begin
  if AColumn = nil then
    Exit(sctText);
  Result := AColumn.EffectiveCellType;
end;
{ The combo cells look like slim pickers: text on the left, a chevron on  }
{ the right. The chevron box doubles as the whole-cell click target for   }
{ opening the popup; MouseDown tests against this rect.                    }
function TSkiaVirtualTree.CellComboButtonRect(const ACellRect: TRectF): TRectF;
const
  LBtnW = 22;
begin
  Result := RectF(ACellRect.Right - LBtnW, ACellRect.Top + 2, ACellRect.Right - 2, ACellRect.Bottom - 2);
  if Result.Height < 6 then
    Result := RectF(0, 0, 0, 0);
end;
{ One square hit rect per star, evenly distributed over the cell width.  }
function TSkiaVirtualTree.RatingStarRects(const ACellRect: TRectF; AColumn: Integer): TArray<TRectF>;
var
  LCount, I: Integer;
  LSize, LGap, LTotal, LLeft, LTop: Single;
  LColumn: TSkiaTreeColumn;
begin
  LColumn := nil;
  if (AColumn >= 0) and (AColumn < FColumns.Count) then
    LColumn := FColumns[AColumn];
  if LColumn <> nil then
    LCount := LColumn.MaxRating
  else
    LCount := 5;
  if (LCount < 1) or (ACellRect.Width < 8) or (ACellRect.Height < 8) then
    Exit(nil);
  LSize := Min(16, Min(ACellRect.Height - 6, (ACellRect.Width - 8) / LCount));
  if LSize < 4 then
    LSize := 4;
  LGap := 2;
  LTotal := LCount * LSize + (LCount - 1) * LGap;
  LLeft := ACellRect.Left + Max(2, (ACellRect.Width - LTotal) / 2);
  LTop := (ACellRect.Top + ACellRect.Bottom - LSize) / 2;
  SetLength(Result, LCount);
  for I := 0 to LCount - 1 do
    Result[I] := RectF(LLeft + I * (LSize + LGap), LTop, LLeft + I * (LSize + LGap) + LSize, LTop + LSize);
end;
{ Evenly distributed buttons; each is 26 px wide (or less when the cell }
{ is too narrow, buttons are then simply cut off).                       }
function TSkiaVirtualTree.ToolbarButtonRects(const ACellRect: TRectF; AColumn: Integer): TArray<TRectF>;
const
  LBtnW = 26;
  LBtnH = 18;
  LGap = 4;
var
  LItems: TArray<TSkCellToolbarItem>;
  I: Integer;
  LLeft, LTop: Single;
begin
  Result := nil;
  if (AColumn < 0) or (AColumn >= FColumns.Count) then
    Exit;
  LItems := FColumns[AColumn].ToolbarItems;
  if (Length(LItems) = 0) or (ACellRect.Width < LBtnW) then
    Exit;
  LTop := (ACellRect.Top + ACellRect.Bottom - LBtnH) / 2;
  SetLength(Result, Length(LItems));
  for I := 0 to High(LItems) do
  begin
    LLeft := ACellRect.Left + 2 + I * (LBtnW + LGap);
    if LLeft + LBtnW > ACellRect.Right then
    begin
      SetLength(Result, I);
      Break;
    end;
    Result[I] := RectF(LLeft, LTop, LLeft + LBtnW, LTop + LBtnH);
  end;
end;
{ Popup geometry: anchored below the combo cell, flipped above when it   }
{ would overflow the control, clamped horizontally and vertically like  }
{ the header menu.                                                        }
function TSkiaVirtualTree.ComboPopupRect: TRectF;
const
  LRowH = 24;
  LPad = 4;
  LMinW = 140;
var
  LCell: TRectF;
  LW: Single;
begin
  Result := RectF(0, 0, 0, 0);
  if (not FComboVisible) or (FComboNode = nil) then
    Exit;
  LCell := CellRect(FComboNode, FComboColumn);
  if LCell.IsEmpty then
    Exit;
  LW := Max(LMinW, LCell.Width);
  Result := RectF(LCell.Left, LCell.Bottom + 1, LCell.Left + LW, LCell.Bottom + 1 + LPad * 2 + LRowH * Max(1, FComboItems.Count));
  if Result.Right > Width - 4 then
    Result := RectF(Max(4, Width - 4 - LW), Result.Top, Width - 4, Result.Bottom);
  if Result.Bottom > Height - 4 then
    Result := RectF(Result.Left, LCell.Top - 1 - Result.Height, Result.Right, LCell.Top - 1);
  if Result.Top < 4 then
    Result := RectF(Result.Left, 4, Result.Right, 4 + Result.Height);
end;
{ Index of the popup entry under the cursor, -1 when outside. }
function TSkiaVirtualTree.ComboEntryAt(const AX, AY: Single): Integer;
const
  LRowH = 24;
  LPad = 4;
var
  LRect: TRectF;
  LRel: Single;
begin
  Result := -1;
  LRect := ComboPopupRect;
  if LRect.IsEmpty then
    Exit;
  LRel := AY - LRect.Top - LPad;
  if (LRel < 0) or (AX < LRect.Left + 4) or (AX > LRect.Right - 4) then
    Exit;
  Result := Trunc(LRel / LRowH);
  if Result >= FComboItems.Count then
    Result := -1;
end;
{ Builds the item list via OnGetCellItems and opens the popup. Runs on    }
{ the main thread inside MouseDown/KeyDown with FTreeLock held; the list   }
{ is only read by the worker afterwards. FComboWasCaptured makes the      }
{ opening mouse-up a no-op so the click that opened does not pick.        }
procedure TSkiaVirtualTree.OpenComboPopup(ANode: PVirtualNode; AColumn: Integer);
var
  LAllowed: Boolean;
begin
  if (ANode = nil) or FReadOnly then
    Exit;
  if (AColumn < 0) or (AColumn >= FColumns.Count) then
    Exit;
  if CellTypeOf(FColumns[AColumn]) <> sctDropDown then
    Exit;
  LAllowed := True;
  if Assigned(FOnCellDropDown) then
    FOnCellDropDown(Self, ANode, AColumn, LAllowed);
  if not LAllowed then
    Exit;
  if FComboItems = nil then
    FComboItems := TStringList.Create;
  FComboItems.Clear;
  if Assigned(FOnGetCellItems) then
    FOnGetCellItems(Self, ANode, AColumn, FComboItems);
  if FComboItems.Count = 0 then
    Exit;
  FComboVisible := True;
  FComboNode := ANode;
  FComboColumn := AColumn;
  FComboHotIndex := FComboItems.IndexOf(GetNodeText(ANode, AColumn));
  if FComboHotIndex < 0 then
    FComboHotIndex := 0;
  FComboWasCaptured := FMouseCapture or FMouseIsDown;
  VisualChanged;
  NotifyActivity;
end;
{ Closes the popup. ACommit = True picks FComboHotIndex first. }
procedure TSkiaVirtualTree.CloseComboPopup(const ACommit: Boolean);
var
  LIndex: Integer;
  LNode: PVirtualNode;
  LColumn: Integer;
begin
  if not FComboVisible then
    Exit;
  LIndex := FComboHotIndex;
  LNode := FComboNode;
  LColumn := FComboColumn;
  if ACommit and (LNode <> nil) and (LIndex >= 0) and (LIndex < FComboItems.Count) then
  begin
    FComboVisible := False;
    FComboHotIndex := -1;
    FComboWasCaptured := False;
    CommitComboPick(LIndex);
    FComboNode := nil;
    FComboColumn := -1;
  end
  else
  begin
    FComboVisible := False;
    FComboNode := nil;
    FComboColumn := -1;
    FComboHotIndex := -1;
    FComboWasCaptured := False;
    VisualChanged;
    NotifyActivity;
  end;
end;


{ Applies a picked item: OnCellPick may veto; the accepted text is stored }
{ through the same OnNewText / OnEdited chain as the inline editor.       }
procedure TSkiaVirtualTree.CommitComboPick(AIndex: Integer);
var
  LAccept: Boolean;
begin
  if (FComboNode = nil) or (AIndex < 0) or (AIndex >= FComboItems.Count) then
    Exit;
  LAccept := True;
  if Assigned(FOnCellPick) then
    FOnCellPick(Self, FComboNode, FComboColumn, FComboItems, AIndex, LAccept);
  if not LAccept then
    Exit;
  SetCellText(FComboNode, FComboColumn, FComboItems[AIndex]);
  if Assigned(FOnEdited) then
    FOnEdited(Self, FComboNode, FComboColumn);
  FFocusedNode := FComboNode;
  VisualChanged;
  NotifyActivity;
end;
{ Central dispatch used by DrawRow: replaces DrawCellText for the         }
{ dedicated cell types. OnPaintText is NOT called for them (their "text"  }
{ is a value carrier, not prose).                                        }
procedure TSkiaVirtualTree.DrawCellByType(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellType: TSkCellType; const AText: string; const ACellRect, AContentRect: TRectF; const AAlphaMul: Single);
begin
  case ACellType of
    sctDropDown:
      DrawComboCell(ACanvas, ANode, AColumn, AText, ACellRect, AAlphaMul);
    sctRating:
      DrawRatingCell(ACanvas, ANode, AColumn, AText, ACellRect, AAlphaMul);
    sctProgress:
      DrawProgressCell(ACanvas, ANode, AColumn, AText, AContentRect, AAlphaMul);
    sctSparkline:
      DrawSparklineCell(ACanvas, ANode, AColumn, AText, AContentRect, AAlphaMul);
    sctToolbar:
      DrawToolbarCell(ACanvas, ANode, AColumn, ACellRect, AAlphaMul);
  else
    DrawCellText(ACanvas, ANode, AColumn, AText, AContentRect, AAlphaMul);
  end;
end;
{ Combo cell: the current value plus a chevron button. Hot state uses    }
{ FHotCellPartIndex = 0 while the cursor is over the button.              }
procedure TSkiaVirtualTree.DrawComboCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const ACellRect: TRectF; const AAlphaMul: Single);
var
  LBtn: TRectF;
  LRect: TRectF;
  LText: string;
  LMidY: Single;
begin
 LBtn := CellComboButtonRect(ACellRect);
  if LBtn.IsEmpty then
    LRect := RectF(ACellRect.Left + SKTREE_CELL_HPADDING, ACellRect.Top, ACellRect.Right - SKTREE_CELL_HPADDING, ACellRect.Bottom)
  else
    LRect := RectF(ACellRect.Left + SKTREE_CELL_HPADDING, ACellRect.Top, LBtn.Left - 2, ACellRect.Bottom);
  LText := EllipsizeText(AText, LRect.Width);
  FPaintFill.Style := TSkPaintStyle.Fill;
  if vsDisabled in ANode.States then
    FPaintFill.Color := SkTMulColor(FColors.TextDisabled, AAlphaMul)
  else
    FPaintFill.Color := SkTMulColor(FColors.Text, AAlphaMul);
  ACanvas.Save;
  ACanvas.ClipRect(LRect);
  ACanvas.DrawSimpleText(LText, LRect.Left, LRect.Top + (LRect.Height - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
  ACanvas.Restore;

  if not LBtn.IsEmpty then
  begin
    // Button chrome: subtle panel, border, chevron; hot accent when hovered.
    if (ANode = FHotNode) and (FHotColumnIndex = AColumn) and (FHotCellPartIndex >= 0) then
    begin
      FPaintFill.Color := SkTMulColor(FColors.HotTrackColor, AAlphaMul * FDrawOpacity);
      ACanvas.DrawRoundRect(LBtn, 4, 4, FPaintFill);
    end
    else
    begin
      FPaintFill.Color := SkTMulColor(FColors.HeaderBackground, AAlphaMul);
      ACanvas.DrawRoundRect(LBtn, 4, 4, FPaintFill);
    end;
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1;
    FPaintStroke.Color := SkTMulColor(FColors.HeaderBorder, AAlphaMul);
    ACanvas.DrawRoundRect(LBtn, 4, 4, FPaintStroke);
    if (ANode = FComboNode) and (AColumn = FComboColumn) and FComboVisible then
      FPaintStroke.Color := SkTMulColor(FColors.Accent, AAlphaMul)
    else
      FPaintStroke.Color := SkTMulColor(FColors.ArrowColor, AAlphaMul);
    LMidY := (LBtn.Top + LBtn.Bottom) / 2;
    if FComboVisible and (ANode = FComboNode) and (AColumn = FComboColumn) then
    begin
      // open: the chevron points up
      ACanvas.DrawLine(LBtn.Left + 6, LMidY + 1.5, (LBtn.Left + LBtn.Right) / 2, LMidY - 2.5, FPaintStroke);
      ACanvas.DrawLine((LBtn.Left + LBtn.Right) / 2, LMidY - 2.5, LBtn.Right - 6, LMidY + 1.5, FPaintStroke);
    end
    else
    begin
      // closed: the chevron points down
      ACanvas.DrawLine(LBtn.Left + 6, LMidY - 1.5, (LBtn.Left + LBtn.Right) / 2, LMidY + 2.5, FPaintStroke);
      ACanvas.DrawLine((LBtn.Left + LBtn.Right) / 2, LMidY + 2.5, LBtn.Right - 6, LMidY - 1.5, FPaintStroke);
    end;
  end;
end;
{ Rating cell: MaxRating five-point stars. The cell text carries the     }
{ rating as a plain integer ("3" = three stars, "0" or "" = none). The    }
{ star under the cursor and everything left of it light up (hot preview). }
procedure TSkiaVirtualTree.DrawRatingCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const ACellRect: TRectF; const AAlphaMul: Single);
var
  LRects: TArray<TRectF>;
  LValue, I: Integer;
  LHotStar: Integer;
  LCenterX, LCenterY, LHalf: Single;
  LStarColor: TAlphaColor;
begin
  LRects := RatingStarRects(ACellRect, AColumn);
  if Length(LRects) = 0 then
    Exit;
  LValue := StrToIntDef(Trim(AText), 0);
  if (ANode = FHotNode) and (FHotColumnIndex = AColumn) and (FHotCellPartIndex >= 0) then
    LHotStar := FHotCellPartIndex
  else
    LHotStar := -1;
  LHalf := Min(LRects[0].Width, LRects[0].Height) / 2;
  for I := 0 to High(LRects) do
  begin
    LCenterX := (LRects[I].Left + LRects[I].Right) / 2;
    LCenterY := (LRects[I].Top + LRects[I].Bottom) / 2;
    if (I < LValue) or (LHotStar >= 0) and (I <= LHotStar) then
      LStarColor := SkTMulColor(FColors.Accent, AAlphaMul)
    else
      LStarColor := SkTMulColor(FColors.Text, AAlphaMul * 0.35);
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1.3;
    FPaintStroke.Color := LStarColor;
    // Five-point star as a 10-segment polyline (star polygon outline):
    // alternate outer radius LHalf and inner radius LHalf * 0.42.
    ACanvas.DrawLine(LCenterX, LRects[I].Top, LCenterX + LHalf * 0.22, LCenterY - LHalf * 0.28, FPaintStroke);
    ACanvas.DrawLine(LCenterX + LHalf * 0.22, LCenterY - LHalf * 0.28, LRects[I].Right, LCenterY - LHalf * 0.28, FPaintStroke);
    ACanvas.DrawLine(LRects[I].Right, LCenterY - LHalf * 0.28, LCenterX + LHalf * 0.62, LCenterY + LHalf * 0.22, FPaintStroke);
    ACanvas.DrawLine(LCenterX + LHalf * 0.62, LCenterY + LHalf * 0.22, LCenterX + LHalf * 0.36, LRects[I].Bottom - 1, FPaintStroke);
    ACanvas.DrawLine(LCenterX + LHalf * 0.36, LRects[I].Bottom - 1, LCenterX, LCenterY + LHalf * 0.34, FPaintStroke);
    ACanvas.DrawLine(LCenterX, LCenterY + LHalf * 0.34, LCenterX - LHalf * 0.36, LRects[I].Bottom - 1, FPaintStroke);
    ACanvas.DrawLine(LCenterX - LHalf * 0.36, LRects[I].Bottom - 1, LCenterX - LHalf * 0.62, LCenterY + LHalf * 0.22, FPaintStroke);
    ACanvas.DrawLine(LCenterX - LHalf * 0.62, LCenterY + LHalf * 0.22, LRects[I].Left, LCenterY - LHalf * 0.28, FPaintStroke);
    ACanvas.DrawLine(LRects[I].Left, LCenterY - LHalf * 0.28, LCenterX - LHalf * 0.22, LCenterY - LHalf * 0.28, FPaintStroke);
    ACanvas.DrawLine(LCenterX - LHalf * 0.22, LCenterY - LHalf * 0.28, LCenterX, LRects[I].Top, FPaintStroke);
  end;
end;
{ Progress cell: the text carries the percentage ("45" = 45%). A slim    }
{ rounded track fills with the accent color; ShowProgressText adds the   }
{ numeric label centred on the bar.                                       }
procedure TSkiaVirtualTree.DrawProgressCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const AContentRect: TRectF; const AAlphaMul: Single);
var
  LPct: Single;
  LTrack: TRectF;
  LFill: TRectF;
  LColumn: TSkiaTreeColumn;
begin
  if AContentRect.Width < 8 then
    Exit;
  LPct := EnsureRange(StrToIntDef(Trim(AText), 0), 0, 100);
  LColumn := nil;
  if (AColumn >= 0) and (AColumn < FColumns.Count) then
    LColumn := FColumns[AColumn];
  LTrack := RectF(AContentRect.Left, AContentRect.Top + 3, AContentRect.Right, AContentRect.Bottom - 3);
  if LTrack.Height < 4 then
    LTrack := RectF(LTrack.Left, AContentRect.Top, LTrack.Right, AContentRect.Bottom);
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(FColors.GridLine, AAlphaMul);
  ACanvas.DrawRoundRect(LTrack, LTrack.Height / 2, LTrack.Height / 2, FPaintFill);
  if LPct > 0 then
  begin
    LFill := RectF(LTrack.Left, LTrack.Top, LTrack.Left + Max(2, LTrack.Width * LPct / 100), LTrack.Bottom);
    if (ANode = FHotNode) and (FHotColumnIndex = AColumn) then
      FPaintFill.Color := SkTMulColor(FColors.Accent, AAlphaMul)
    else
      FPaintFill.Color := SkTMulColor(FColors.Accent, AAlphaMul * 0.85);
    ACanvas.Save;
    ACanvas.ClipRect(LTrack);
    ACanvas.DrawRoundRect(LFill, LTrack.Height / 2, LTrack.Height / 2, FPaintFill);
    ACanvas.Restore;
  end;
  if (LColumn <> nil) and LColumn.ShowProgressText then
  begin
    // The label needs contrast on both track and fill: white text with a
    // dark shadow underneath reads on light and dark themes alike.
    ACanvas.Save;
    ACanvas.ClipRect(LTrack);
    FPaintFill.Color := SkTMulColor($FF0A0A0A, AAlphaMul * 0.55);
    ACanvas.DrawSimpleText(IntToStr(Round(LPct)) + '%', (LTrack.Left + LTrack.Right) / 2 - TextWidth(IntToStr(Round(LPct)) + '%') / 2 + 0.5, LTrack.Top + (LTrack.Height - FFontLineHeight) / 2 - FFontAscent + 0.5, FFont, FPaintFill);
    FPaintFill.Color := SkTMulColor($FFFFFFFF, AAlphaMul);
    ACanvas.DrawSimpleText(IntToStr(Round(LPct)) + '%', (LTrack.Left + LTrack.Right) / 2 - TextWidth(IntToStr(Round(LPct)) + '%') / 2, LTrack.Top + (LTrack.Height - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
    ACanvas.Restore;
  end;
end;
{ Sparkline cell: the text carries the samples separated by '|'          }
{ ("12|17|9|22"); OnGetSparkline can supply TArray<Single> instead. The   }
{ line is normalized min..max into the content rect and drawn as a        }
{ polyline with an accent gradient stroke (two-stop horizontal).          }
procedure TSkiaVirtualTree.DrawSparklineCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const AText: string; const AContentRect: TRectF; const AAlphaMul: Single);
var
  LValues: TArray<Single>;
  LParts: TStringList;
  I: Integer;
  LMin, LMax, LRange: Single;
  LPoints: TArray<TPointF>;
  LStepX, LY: Single;
begin
  if AContentRect.Width < 8 then
    Exit;
  if Assigned(FOnGetSparkline) then
  begin
    LValues := nil;
    FOnGetSparkline(Self, ANode, AColumn, LValues)
  end
  else
    LValues := nil;
  if Length(LValues) = 0 then
  begin
    // Fall back to the pipe-separated cell text.
    LParts := TStringList.Create;
    try
      LParts.LineBreak := '|';
      LParts.Text := AText;
      if LParts.Count = 0 then
        Exit;
      SetLength(LValues, LParts.Count);
      for I := 0 to LParts.Count - 1 do
        LValues[I] := StrToFloatDef(Trim(LParts[I]), 0, TFormatSettings.Invariant);
    finally
      LParts.Free;
    end;
  end;
  if Length(LValues) < 2 then
  begin
    // A single sample draws as a flat dot instead of a line.
    if Length(LValues) = 1 then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.Accent, AAlphaMul);
      ACanvas.DrawCircle((AContentRect.Left + AContentRect.Right) / 2, (AContentRect.Top + AContentRect.Bottom) / 2, 2, FPaintFill);
    end;
    Exit;
  end;
  LMin := LValues[0];
  LMax := LMin;
  for I := 1 to High(LValues) do
  begin
    if LValues[I] < LMin then
      LMin := LValues[I];
    if LValues[I] > LMax then
      LMax := LValues[I];
  end;
  LRange := LMax - LMin;
  if LRange < 0.0001 then
    LRange := 1;
  SetLength(LPoints, Length(LValues));
  LStepX := AContentRect.Width / (Length(LValues) - 1);
  for I := 0 to High(LValues) do
  begin
    if LValues[I] <= LMin then
      LY := AContentRect.Bottom - 2
    else if LValues[I] >= LMax then
      LY := AContentRect.Top + 2
    else
      LY := AContentRect.Bottom - 2 - (AContentRect.Height - 4) * ((LValues[I] - LMin) / LRange);
    LPoints[I] := PointF(AContentRect.Left + I * LStepX, LY);
  end;
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1.6;
  FPaintStroke.StrokeCap := TSkStrokeCap.Round;
  if (ANode = FHotNode) and (FHotColumnIndex = AColumn) then
    FPaintStroke.Color := SkTMulColor(FColors.Accent, AAlphaMul)
  else
    FPaintStroke.Color := SkTMulColor(FColors.Accent, AAlphaMul * 0.8);
  ACanvas.Save;
  ACanvas.ClipRect(AContentRect);
  ACanvas.DrawPoints(TSkDrawPointsMode.Polygon, LPoints, FPaintStroke);

  // End marker dot on the last sample so the "current" value stands out.
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(FColors.Accent, AAlphaMul);
  ACanvas.DrawCircle(LPoints[High(LPoints)].X, LPoints[High(LPoints)].Y, 2.4, FPaintFill);
  ACanvas.Restore;
end;
{ Toolbar cell: the column's buttons, each a slim rounded chip. The hot  }
{ button (FHotCellPartIndex) is highlighted; clicks report the item ID.    }
procedure TSkiaVirtualTree.DrawToolbarCell(const ACanvas: ISkCanvas; ANode: PVirtualNode; AColumn: Integer; const ACellRect: TRectF; const AAlphaMul: Single);
var
  LRects: TArray<TRectF>;
  LItems: TArray<TSkCellToolbarItem>;
  I: Integer;
  LCaption: string;
begin
  LRects := ToolbarButtonRects(ACellRect, AColumn);
  if Length(LRects) = 0 then
    Exit;
  LItems := FColumns[AColumn].ToolbarItems;
  for I := 0 to High(LRects) do
  begin
    if (ANode = FHotNode) and (FHotColumnIndex = AColumn) and (FHotCellPartIndex = I) then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.HotTrackColor, AAlphaMul * FDrawOpacity);
      ACanvas.DrawRoundRect(LRects[I], 4, 4, FPaintFill);
      FPaintStroke.Style := TSkPaintStyle.Stroke;
      FPaintStroke.StrokeWidth := 1;
      FPaintStroke.Color := SkTMulColor(FColors.Accent, AAlphaMul * 0.7);
      ACanvas.DrawRoundRect(LRects[I], 4, 4, FPaintStroke);
    end
    else
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.HeaderBackground, AAlphaMul);
      ACanvas.DrawRoundRect(LRects[I], 4, 4, FPaintFill);
      FPaintStroke.Style := TSkPaintStyle.Stroke;
      FPaintStroke.StrokeWidth := 1;
      FPaintStroke.Color := SkTMulColor(FColors.HeaderBorder, AAlphaMul);
      ACanvas.DrawRoundRect(LRects[I], 4, 4, FPaintStroke);
    end;
    if vsDisabled in ANode.States then
      FPaintFill.Color := SkTMulColor(FColors.TextDisabled, AAlphaMul)
    else
      FPaintFill.Color := SkTMulColor(FColors.Text, AAlphaMul);
    LCaption := EllipsizeText(LItems[I].Caption, LRects[I].Width - 6);
    ACanvas.Save;
    ACanvas.ClipRect(LRects[I]);
    ACanvas.DrawSimpleText(LCaption, LRects[I].Left + (LRects[I].Width - TextWidth(LCaption)) / 2, LRects[I].Top + (LRects[I].Height - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
    ACanvas.Restore;
  end;
end;
{ The open combo popup: themed like the header menu (panel, border,     }
{ soft shadow), one row per item, the hot item on HotTrackColor, the     }
{ currently selected value with an accent tick on its left.              }
procedure TSkiaVirtualTree.DrawComboPopup(const ACanvas: ISkCanvas);
const
  LRowH = 24;
  LPad = 4;
var
  LRect: TRectF;
  I: Integer;
  LEntryRect: TRectF;
  LText: string;
  LSelected: string;
begin
  if (not FComboVisible) or (FComboNode = nil) then
    Exit;
  LRect := ComboPopupRect;
  if LRect.IsEmpty then
    Exit;
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor($FF000000, FDrawOpacity * 0.35);
  ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + 3, LRect.Right + 2, LRect.Bottom + 3), 8, 8, FPaintFill);
  FPaintFill.Color := SkTMulColor(FColors.HeaderBackground, FDrawOpacity);
  ACanvas.DrawRoundRect(LRect, 8, 8, FPaintFill);
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1;
  FPaintStroke.Color := SkTMulColor(FColors.HeaderBorder, FDrawOpacity);
  ACanvas.DrawRoundRect(LRect, 8, 8, FPaintStroke);
  LSelected := GetNodeText(FComboNode, FComboColumn);
  for I := 0 to FComboItems.Count - 1 do
  begin
    LEntryRect := RectF(LRect.Left + LPad, LRect.Top + LPad + I * LRowH, LRect.Right - LPad, LRect.Top + LPad + (I + 1) * LRowH);
    if (FComboHotIndex = I) and FHotTrack then
    begin
      FPaintFill.Style := TSkPaintStyle.Fill;
      FPaintFill.Color := SkTMulColor(FColors.HotTrackColor, FDrawOpacity * 0.9);
      ACanvas.DrawRoundRect(LEntryRect, 5, 5, FPaintFill);
    end;
    if FComboItems[I] = LSelected then
    begin
      // Accent tick marks the committed value.
      FPaintStroke.Style := TSkPaintStyle.Stroke;
      FPaintStroke.StrokeWidth := 1.8;
      FPaintStroke.Color := SkTMulColor(FColors.Accent, FDrawOpacity);
      ACanvas.DrawLine(LEntryRect.Left + 4, LEntryRect.Top + LRowH / 2 - 2, LEntryRect.Left + 8, LEntryRect.Top + LRowH / 2 + 2, FPaintStroke);
      ACanvas.DrawLine(LEntryRect.Left + 8, LEntryRect.Top + LRowH / 2 + 2, LEntryRect.Left + 14, LEntryRect.Top + LRowH / 2 - 4, FPaintStroke);
    end;
    LText := EllipsizeText(FComboItems[I], LEntryRect.Width - 24);
    FPaintFill.Style := TSkPaintStyle.Fill;
    if FComboItems[I] = LSelected then
      FPaintFill.Color := SkTMulColor(FColors.Accent, FDrawOpacity)
    else
      FPaintFill.Color := SkTMulColor(FColors.Text, FDrawOpacity);
    ACanvas.Save;
    ACanvas.ClipRect(LEntryRect);
    ACanvas.DrawSimpleText(LText, LEntryRect.Left + 20, LEntryRect.Top + (LRowH - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
    ACanvas.Restore;
  end;
end;
{ Star index under the cursor inside a rating cell, -1 when outside. }
function TSkiaVirtualTree.RatingHitPart(ANode: PVirtualNode; AColumn: Integer; const AX, AY: Single): Integer;
var
  LRects: TArray<TRectF>;
  I: Integer;
begin
  Result := -1;
  LRects := RatingStarRects(CellRect(ANode, AColumn), AColumn);
  for I := 0 to High(LRects) do
    if (AX >= LRects[I].Left - 1) and (AX <= LRects[I].Right + 1) and (AY >= LRects[I].Top - 1) and (AY <= LRects[I].Bottom + 1) then
      Exit(I);
end;
{ Toolbar button index under the cursor, -1 when outside every chip. }
function TSkiaVirtualTree.ToolbarHitPart(ANode: PVirtualNode; AColumn: Integer; const AX, AY: Single): Integer;
var
  LRects: TArray<TRectF>;
  I: Integer;
begin
  Result := -1;
  LRects := ToolbarButtonRects(CellRect(ANode, AColumn), AColumn);
  for I := 0 to High(LRects) do
    if (AX >= LRects[I].Left) and (AX <= LRects[I].Right) and (AY >= LRects[I].Top) and (AY <= LRects[I].Bottom) then
      Exit(I);
end;
{ Percentage corresponding to a click X inside a progress cell, -1 when  }
{ the column is not a progress column.                                    }
function TSkiaVirtualTree.ProgressPercentAt(ANode: PVirtualNode; AColumn: Integer; const AX: Single): Integer;
var
  LRect: TRectF;
begin
  Result := -1;
  LRect := CellRect(ANode, AColumn);
  if (LRect.IsEmpty) or (LRect.Width < 8) then
    Exit;
  Result := Round(EnsureRange((AX - LRect.Left) / LRect.Width, 0, 1) * 100);
end;
{ Unified MouseMove hot-part lookup: combo chevron -> 0, star N -> N,   }
{ toolbar chip N -> N; everything else -1. Only runs outside the         }
{ toggle / check zones.                                                   }
function TSkiaVirtualTree.CellPartAt(ANode: PVirtualNode; AColumn: Integer; const AInToggle, AInCheck: Boolean; const AX, AY: Single): Integer;
begin
  Result := -1;
  if (ANode = nil) or AInToggle or AInCheck or (AColumn < 0) or (AColumn >= FColumns.Count) then
    Exit;
  case CellTypeOf(FColumns[AColumn]) of
    sctDropDown:
      if CellComboButtonRect(CellRect(ANode, AColumn)).Contains(PointF(AX, AY)) then
        Result := 0;
    sctRating:
      Result := RatingHitPart(ANode, AColumn, AX, AY);
    sctToolbar:
      Result := ToolbarHitPart(ANode, AColumn, AX, AY);
  else
    Result := -1; // text / progress / sparkline have no hot sub-part
  end;
end;
{ Stores ARating (0 clears) into the cell text and fires OnCellRating. }
procedure TSkiaVirtualTree.ApplyCellRating(ANode: PVirtualNode; AColumn: Integer; ARating: Integer);
var
  LColumn: Integer;
begin
  if (ANode = nil) or FReadOnly then
    Exit;
  if (AColumn < 0) or (AColumn >= FColumns.Count) then
    LColumn := FMainColumn
  else
    LColumn := AColumn;
  if (LColumn < 0) or (LColumn >= FColumns.Count) then
    Exit;
  ARating := EnsureRange(ARating, 0, FColumns[LColumn].MaxRating);
  SetCellText(ANode, LColumn, IntToStr(ARating));
  if Assigned(FOnCellRating) then
    FOnCellRating(Self, ANode, LColumn, ARating);
end;
{ -------------------------------------------------------------------------- }
{ Effect overlays                                                             }
{ -------------------------------------------------------------------------- }

{ Draws the two full-image overlays: the shrinking snapshot of a collapsing }
{ subtree and the fade/slide-away snapshot of deleted rows.                 }
procedure TSkiaVirtualTree.DrawOverlayImage(const ACanvas: ISkCanvas);
var
  LP: Single;
  LTop, LClipHeight: Single;
  LRect: TRectF;
begin
  if FExpandAnim.Active and (not FExpandAnim.Expanding) and (FExpandAnim.Image <> nil) then
  begin
    LP := SkTEaseOutCubic(FExpandAnim.Progress);
    LTop := FExpandAnim.AnchorY - FScrollY + ContentTop;
    LClipHeight := FExpandAnim.Height * (1 - LP);
    if LClipHeight > 0.5 then
    begin
      ACanvas.Save;
      ACanvas.ClipRect(RectF(0, LTop, Width, LTop + LClipHeight));
      FPaintImage.Alpha := 255;
      if FEffects.ExpandEffect = eeFadeSlide then
        FPaintImage.Alpha := Round(255 * (1 - LP));
      ACanvas.DrawImage(FExpandAnim.Image, 0, LTop, FPaintImage);
      ACanvas.Restore;
    end;
  end;

  for var J := 0 to FOverlayAnims.Count - 1 do
    if FOverlayAnims.List[J].Active and (FOverlayAnims.List[J].Image <> nil) then
    begin
      LP := FOverlayAnims.List[J].Progress;
      LRect := FOverlayAnims.List[J].Rect;
      if FOverlayAnims.List[J].Slide then
        LRect := SkTOffsetRect(LRect, SkTEaseInQuad(LP) * (Width * 0.9 + 120), 0);
      FPaintImage.Alpha := Round(255 * Max(0, 1 - LP));
      if (LRect.Left < Width) and (LRect.Right > 0) then
        ACanvas.DrawImage(FOverlayAnims.List[J].Image, LRect.Left, LRect.Top, FPaintImage);
    end;
end;
{ -------------------------------------------------------------------------- }
{ Drag & drop visuals                                                         }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.DrawDropMark(const ACanvas: ISkCanvas);
var
  LRect: TRectF;
  LMidY: Single;
begin
  if (FDragTargetNode = nil) or (not (FDragActive or FExternalDrag)) then
    Exit;
  LRect := NodeRect(FDragTargetNode);
  if LRect.IsEmpty then
    Exit;
  if FDropMode = dmOnNode then
  begin
    // Rounded outline around the whole target row.
    FPaintStroke.Style := TSkPaintStyle.Stroke;
    FPaintStroke.StrokeWidth := 1.8;
    FPaintStroke.Color := FColors.Accent;
    ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + 2, LRect.Right - 2, LRect.Bottom - 2), 6, 6, FPaintStroke);
  end
  else if FDropMode in [dmAbove, dmBelow] then
  begin
    // Insertion line with small round endpoints (drop above / below).
    if FDropMode = dmAbove then
      LMidY := LRect.Top - 1
    else
      LMidY := LRect.Bottom + 1;
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := FColors.Accent;
    ACanvas.DrawRect(RectF(10, LMidY - 1, Width - 10, LMidY + 1), FPaintFill);
    ACanvas.DrawCircle(7, LMidY, 2.6, FPaintFill);
    ACanvas.DrawCircle(Width - 7, LMidY, 2.6, FPaintFill);
  end;
end;

procedure TSkiaVirtualTree.DrawDragImage(const ACanvas: ISkCanvas);
var
  LX, LY: Single;
begin
  if (not FDragActive) or (FDragImage = nil) then
    Exit;
  LX := EnsureRange(FLastMousePos.X + 14, 4, Max(4, Width - FDragImage.Width - 4));
  LY := EnsureRange(FLastMousePos.Y - FDragImage.Height / 2, ContentTop + 2, Max(ContentTop + 4, Height - FDragImage.Height - 2));
  FPaintImage.Alpha := Round(215 * FDrawOpacity);
  ACanvas.DrawImage(FDragImage, LX, LY, FPaintImage);
end;
{ -------------------------------------------------------------------------- }
{ Bookmark / match markers in the scrollbar track                             }
{ -------------------------------------------------------------------------- }

{ Rebuilds the proportional ticks of every visible bookmarked / matched }
{ row. Ticks exist for rows anywhere in the (expanded) tree, far        }
{ offscreen included; their position is the row center mapped onto the  }
{ vertical scrollbar track.                                             }
procedure TSkiaVirtualTree.CollectTrackTicks;
var
  I: Integer;
  LNode: PVirtualNode;
  LTick: TSkTrackTick;
  LScale: Single;
begin
  FTrackTicks.Clear;
  if (FVisibleNodes.Count = 0) or (ViewHeight <= 8) or (ContentHeight <= 0) then
    Exit;
  LScale := ViewHeight / ContentHeight;
  for I := 0 to FVisibleNodes.Count - 1 do
  begin
    LNode := FVisibleNodes[I];
    LTick.IsBookmark := vsBookmarked in LNode.States;
    LTick.IsMatch := (FFilterText <> '') and (vsMatched in LNode.States);
    if not (LTick.IsBookmark or LTick.IsMatch) then
      Continue;
    LTick.TrueY := ContentTop + (FVisibleY[I] + LNode.NodeHeight / 2) * LScale;
    LTick.DrawY := LTick.TrueY;
    LTick.Node := LNode;
    FTrackTicks.Add(LTick);
  end;
end;
{ Fisheye fan-out around fixed cluster midpoints. Neighbouring ticks whose }
{ true positions lie within SKTREE_TICK_CLUSTER_GAP form one cluster; when }
{ the cursor is anywhere inside the cluster's capture zone the cluster is  }
{ laid into slots around its own midpoint (the average of the outermost    }
{ true positions), never around the cursor itself. The slots are spaced    }
{ SKTREE_TICK_FAN_PITCH apart, the whole block is clamped to the track     }
{ bounds, and every displacement is blended by the eased FMarkerFan so the }
{ fan opens and closes smoothly. Because the anchor is the cluster, the    }
{ fanned positions are identical for hovering and for clicking - the ticks }
{ stay put under the cursor.                                               }
procedure TSkiaVirtualTree.ApplyTrackTickFanout(const ACursorY: Single);
var
  I, J, LFirst, LLast, LCount, LAnchor: Integer;
  LSlot, LShift, LPitch, LBlock, LCenter, LBest, LDist: Single;
  LTrackTop, LTrackBottom: Single;
begin
  if FTrackTicks.Count = 0 then
    Exit;
  LFirst := -1;
  LLast := -1;
  for I := 0 to FTrackTicks.Count - 1 do
  begin
    // Outside the cursor range ticks always keep their true position.
    FTrackTicks.List[I].DrawY := FTrackTicks.List[I].TrueY;
    if Abs(FTrackTicks.List[I].TrueY - ACursorY) <= SKTREE_TICK_FAN_RANGE then
    begin
      if LFirst < 0 then
        LFirst := I;
      LLast := I;
    end;
  end;
  if (LFirst < 0) or (FMarkerFan <= 0.01) then
    Exit;
  // Locate the in-range tick closest to the cursor; its contiguous cluster
  // (neighbours no further than SKTREE_TICK_CLUSTER_GAP apart in true
  // positions) is the one that fans. Other clusters inside the capture
  // radius stay at their true positions.
  LBest := MaxSingle;
  LAnchor := LFirst;
  for I := LFirst to LLast do
  begin
    LDist := Abs(FTrackTicks.List[I].TrueY - ACursorY);
    if LDist < LBest then
    begin
      LBest := LDist;
      LAnchor := I;
    end;
  end;
  LFirst := LAnchor;
  LLast := LAnchor;
  while (LLast + 1 < FTrackTicks.Count) and (Abs(FTrackTicks.List[LLast + 1].TrueY - FTrackTicks.List[LLast].TrueY) <= SKTREE_TICK_CLUSTER_GAP) do
    Inc(LLast);
  while (LFirst - 1 >= 0) and (Abs(FTrackTicks.List[LFirst].TrueY - FTrackTicks.List[LFirst - 1].TrueY) <= SKTREE_TICK_CLUSTER_GAP) do
    Dec(LFirst);
  LCount := LLast - LFirst + 1;
  // A lone tick in range has no neighbour to fan out against.
  if LCount < 2 then
    Exit;

  LTrackTop := ContentTop + 3;
  LTrackBottom := ContentTop + ViewHeight - 3;
  // Fixed anchor: the midpoint of the cluster's outermost true positions.
  // It does not move with the cursor, so the fanned ticks stay exactly
  // where DrawTrackMarkers painted them while the user aims at them.
  LCenter := (FTrackTicks.List[LFirst].TrueY + FTrackTicks.List[LLast].TrueY) / 2;
  // One pitch per tick; when the block cannot fit between the track
  // bounds the pitch squeezes instead so the fan never leaves the track.
  LPitch := SKTREE_TICK_FAN_PITCH;
  if LCount * LPitch > (LTrackBottom - LTrackTop) then
    LPitch := (LTrackBottom - LTrackTop) / LCount;
  LBlock := (LCount - 1) / 2 * LPitch;
  // Slots are centered on the cluster midpoint, shifted as a whole when
  // that would push the block past either track bound.
  LShift := 0;
  if LCenter - LBlock < LTrackTop then
    LShift := LTrackTop - (LCenter - LBlock)
  else if LCenter + LBlock > LTrackBottom then
    LShift := LTrackBottom - (LCenter + LBlock);
  for J := 0 to LCount - 1 do
  begin
    LSlot := EnsureRange(LCenter + (J - (LCount - 1) / 2) * LPitch + LShift, LTrackTop, LTrackBottom);
    // Glide from the true proportional position into the fanned slot.
    FTrackTicks.List[LFirst + J].DrawY := FTrackTicks.List[LFirst + J].TrueY + (LSlot - FTrackTicks.List[LFirst + J].TrueY) * FMarkerFan;
  end;
end;
{ Index of the tick at the given position against the fanned-out display }
{ positions. The fan anchors on the fixed cluster midpoint, so the slots }
{ computed here are identical to the ones DrawTrackMarkers painted while }
{ the cursor hovered the same cluster - hovered ticks stay put on click. }
function TSkiaVirtualTree.TrackTickAt(const AX, AY: Single): Integer;
var
  I: Integer;
  LBest, LDist: Single;
begin
  Result := -1;
  if not FShowScrollBars then
    Exit;
  if (AX < Width - 18) or (AX > Width) or (AY < ContentTop - 4) or (AY > ContentTop + ViewHeight + 4) then
    Exit;
  CollectTrackTicks;
  if FTrackTicks.Count = 0 then
    Exit;
  ApplyTrackTickFanout(AY);
  LBest := 8;
  for I := 0 to FTrackTicks.Count - 1 do
  begin
    LDist := Abs(FTrackTicks.List[I].DrawY - AY);
    if LDist < LBest then
    begin
      LBest := LDist;
      Result := I;
    end;
  end;
end;
{ Draws the marker lane, the aqua ticks and the hairline leader lines    }
{ connecting every fanned tick back to its true proportional track       }
{ position. Ticks draw below the thumb, which passes over them with its  }
{ translucent fill.                                                      }
procedure TSkiaVirtualTree.DrawTrackMarkers(const ACanvas: ISkCanvas; const AAlpha: Single);
var
  I: Integer;
  LCX: Single;
begin
  if (AAlpha <= 0.02) or (FTrackTicks.Count = 0) then
    Exit;
  // Faint lane so the markers have a visible home even while the thumb
  // itself has faded out.
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTAlphaMul(TAlphaColors.Aqua, 0.10 * AAlpha);
  ACanvas.DrawRoundRect(RectF(Width - 14, ContentTop, Width - 2, ContentTop + ViewHeight), 5, 5, FPaintFill);

  LCX := Width - 8;
  for I := 0 to FTrackTicks.Count - 1 do
  begin
    // Hairline leader back to the true proportional position whenever the
    // fan-out moved the tick.
    if Abs(FTrackTicks.List[I].DrawY - FTrackTicks.List[I].TrueY) > 1 then
    begin
      FPaintStroke.Style := TSkPaintStyle.Stroke;
      FPaintStroke.StrokeWidth := 0.75;
      FPaintStroke.Color := SkTAlphaMul(TAlphaColors.Aqua, 0.45 * AAlpha);
      ACanvas.DrawLine(LCX, FTrackTicks.List[I].TrueY, LCX, FTrackTicks.List[I].DrawY, FPaintStroke);
    end;
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTAlphaMul(TAlphaColors.Aqua, AAlpha);
    if I = FHotTrackTickIndex then
      // The hovered tick grows so the tooltip target is unmistakable.
      ACanvas.DrawRoundRect(RectF(Width - 13, FTrackTicks.List[I].DrawY - 2, Width - 3, FTrackTicks.List[I].DrawY + 2), 2, 2, FPaintFill)
    else
      ACanvas.DrawRoundRect(RectF(Width - 12, FTrackTicks.List[I].DrawY - 1.4, Width - 4, FTrackTicks.List[I].DrawY + 1.4), 1.4, 1.4, FPaintFill);
  end;
end;
{ Caption tooltip of the tick under the cursor. With hoTrackTicks active the }
{ tick is already a hover target of the shared hint pipeline (UpdateHintHover }
{ resolves it first), so this legacy painter only runs when the option is    }
{ off - keeping the old behaviour available for custom setups.               }
procedure TSkiaVirtualTree.DrawTrackTickTooltip(const ACanvas: ISkCanvas);
var
  LCaption, LText: string;
  LW, LH, LAlpha: Single;
  LRect: TRectF;
begin
  if (FHotTrackTickIndex < 0) or (FHotTrackTickIndex >= FTrackTicks.Count) then
    Exit;
  if hoTrackTicks in FHintOptions then
    Exit; // the shared hint renderer owns the tick caption
  if FTrackTicks.List[FHotTrackTickIndex].Node = nil then
    Exit;
  LAlpha := FDrawOpacity;
  if LAlpha <= 0.02 then
    Exit;
  LCaption := GetNodeText(FTrackTicks.List[FHotTrackTickIndex].Node, FMainColumn);
  if LCaption = '' then
    Exit;
  LText := EllipsizeText(LCaption, 200);
  LW := TextWidth(LText) + 16;
  LH := 22;
  LRect := RectF(Width - 16 - LW, FTrackTicks.List[FHotTrackTickIndex].DrawY - LH / 2, Width - 16, FTrackTicks.List[FHotTrackTickIndex].DrawY + LH / 2);
  if LRect.Top < ContentTop then
    LRect.Offset(0, ContentTop - LRect.Top);
  if LRect.Bottom > Height - 2 then
    LRect.Offset(0, Height - 2 - LRect.Bottom);
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTAlphaMul($FF20202A, LAlpha);
  ACanvas.DrawRoundRect(LRect, 5, 5, FPaintFill);
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1;
  FPaintStroke.Color := SkTAlphaMul(TAlphaColors.Aqua, 0.7 * LAlpha);
  ACanvas.DrawRoundRect(LRect, 5, 5, FPaintStroke);
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTAlphaMul($FFF2F4FF, LAlpha);
  ACanvas.DrawSimpleText(LText, LRect.Left + 8, LRect.Top + (LH - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
end;
{ Hover handling of the marker lane: arms the fisheye fan-out while the }
{ cursor is near the ticks (keeping the thumb alive at the same time)  }
{ and tracks the tick under the cursor for the caption tooltip. The    }
{ eased fan progress itself animates in StepAnimations.                }
procedure TSkiaVirtualTree.UpdateTrackMarkerHover(const AX, AY: Single);
var
  I, LHot: Integer;
  LNear: Boolean;
  LBest, LDist: Single;
begin
  if (not FShowScrollBars) or (AX < Width - SKTREE_SCROLLBAR_WIDTH - 8) or (AX > Width) or (AY < ContentTop) or (AY > ContentTop + ViewHeight) then
  begin
    FMarkerFanTarget := 0;
    FHotTrackTickIndex := -1;
    Exit;
  end;
  CollectTrackTicks;
  if FTrackTicks.Count = 0 then
  begin
    FMarkerFanTarget := 0;
    FHotTrackTickIndex := -1;
    Exit;
  end;
  // Fan out as soon as any tick is near the cursor; the actual displacement
  // needs at least two ticks in range, a lone one keeps its position.
  LNear := False;
  for I := 0 to FTrackTicks.Count - 1 do
    if Abs(FTrackTicks.List[I].TrueY - AY) <= SKTREE_TICK_FAN_RANGE then
    begin
      LNear := True;
      Break;
    end;
  if LNear then
  begin
    FMarkerFanTarget := 1;
    MarkScrollbarUse;
  end
  else
    FMarkerFanTarget := 0;
  // Tooltip target: the tick whose display position is nearest the cursor.
  ApplyTrackTickFanout(AY);
  LHot := -1;
  LBest := 9;
  for I := 0 to FTrackTicks.Count - 1 do
  begin
    LDist := Abs(FTrackTicks.List[I].DrawY - AY);
    if LDist < LBest then
    begin
      LBest := LDist;
      LHot := I;
    end;
  end;
  FHotTrackTickIndex := LHot;
end;
{ -------------------------------------------------------------------------- }
{ Custom Skia hints                                                           }
{ -------------------------------------------------------------------------- }

{ Drops the running hint immediately. Called on target changes, clicks, wheel }
{ scrolls and DoMouseLeave; the next hover starts a fresh delay cycle.        }
procedure TSkiaVirtualTree.ResetHint;
begin
  if FHint.Target = htNone then
    Exit;
  FHint.Target := htNone;
  FHint.Node := nil;
  FHint.Column := -1;
  FHint.Text := '';
  FHint.Shown := False;
  VisualChanged;
end;

{ Greedy word wrap of AText into lines no wider than FHintMaxWidth; the      }
{ result joins the lines with #10 so DrawHint can walk them cheaply. Words   }
{ longer than the whole budget are hard-split so the panel never overflows.  }
function TSkiaVirtualTree.WrapHintText(const AText: string): string;
var
  LLines: TStringList;
  LLine, LWord, LRest: string;

  { Hard-splits a word wider than the budget, appending complete chunks; }
  { the final fitting remainder becomes a line of its own.               }
  procedure SplitLongWord(const AWord: string);
  var
    LChunk: string;
  begin
    LRest := AWord;
    while TextWidth(LRest) > FHintMaxWidth - 2 * SKTREE_HINT_PAD_X do
    begin
      LChunk := '';
      while (LRest <> '') and (TextWidth(LChunk + LRest[1]) <= FHintMaxWidth - 2 * SKTREE_HINT_PAD_X) do
      begin
        LChunk := LChunk + LRest[1];
        Delete(LRest, 1, 1);
      end;
      if LChunk = '' then
      begin
        LChunk := LRest;
        LRest := '';
      end;
      LLines.Add(LChunk);
    end;
    if LRest <> '' then
      LLines.Add(LRest);
  end;

begin
  Result := '';
  if AText = '' then
    Exit;
  LLines := TStringList.Create;
  try
    LLine := '';
    for LWord in AText.Split([' ']) do
    begin
      if TextWidth(LWord) > FHintMaxWidth - 2 * SKTREE_HINT_PAD_X then
      begin
        // Close the running line first, then split the oversized word.
        if LLine <> '' then
        begin
          LLines.Add(LLine);
          LLine := '';
        end;
        SplitLongWord(LWord);
        Continue;
      end;
      if LLine = '' then
        LLine := LWord
      else if TextWidth(LLine + ' ' + LWord) <= FHintMaxWidth - 2 * SKTREE_HINT_PAD_X then
        LLine := LLine + ' ' + LWord
      else
      begin
        LLines.Add(LLine);
        LLine := LWord;
      end;
    end;
    if LLine <> '' then
      LLines.Add(LLine);
    Result := string.Join(#10, LLines.ToStringArray);
  finally
    LLines.Free;
  end;
end;

{ Resolves the hover target under the cursor (cell, header, footer or       }
{ scrollbar tick) and manages the delay timer: a new target restarts it, the }
{ same target keeps it running. Runs on the UI thread inside MouseMove under }
{ FTreeLock; everything it touches is plain data, so the worker only reads   }
{ the resulting FHint record while rendering.                                }
procedure TSkiaVirtualTree.UpdateHintHover(const AX, AY: Single);
var
  LTarget: TSkHintTarget;
  LNode: PVirtualNode;
  LColumn: Integer;
  LInToggle, LInCheck: Boolean;
  LText: string;
  LAllow: Boolean;
  LCustomHint: Boolean;
  LTruncated: Boolean;
  LRect, LCellRect: TRectF;
  LColumnIndex, LIndex: Integer;
  LBorder: TAlphaColor;
begin
  if not (hoShowHints in FHintOptions) then
  begin
    ResetHint;
    Exit;
  end;
  LTarget := htNone;
  LNode := nil;
  LColumn := -1;
  LBorder := 0;
  LText := '';

  // Scrollbar tick captions run through the same hint pipeline.
  if (hoTrackTicks in FHintOptions) and FShowScrollBars and
     (AX >= Width - SKTREE_SCROLLBAR_WIDTH - 8) and (AX <= Width) and
     (AY >= ContentTop) and (AY <= ContentTop + ViewHeight) then
  begin
    LIndex := TrackTickAt(AX, AY);
    if LIndex >= 0 then
    begin
      LTarget := htTrackTick;
      LNode := FTrackTicks.List[LIndex].Node;
      LColumn := -1;
    end;
  end;

  // Header cells.
  if (LTarget = htNone) and (hoHeaderHints in FHintOptions) and
     FHeaderVisible and (FColumns.Count > 0) and (AY < FHeaderHeight) then
  begin
    LColumnIndex := ColumnAtScreenX(AX);
    if LColumnIndex >= 0 then
    begin
      LTarget := htHeader;
      LNode := nil;
      LColumn := LColumnIndex;
    end;
  end;

  // Footer cells.
  if (LTarget = htNone) and (hoFooterHints in FHintOptions) and
     FooterVisible and (AY >= FooterTop) then
  begin
    if HitTestFooter(AX, AY, LColumnIndex) then
    begin
      LTarget := htFooter;
      LNode := nil;
      LColumn := LColumnIndex;
    end;
  end;

  // Data cells (including the toggle / check zones of the main column).
  if (LTarget = htNone) and (AY >= ContentTop) and (AY < FooterTop) and
     GetHitInfo(AX, AY, LNode, LColumn, LInToggle, LInCheck) and (LNode <> nil) then
    LTarget := htCell;

  if LTarget = htNone then
  begin
    ResetHint;
    Exit;
  end;

  // Same target: keep the running timer, only hoFollowCursor moves the panel.
  if (FHint.Target = LTarget) and (FHint.Node = LNode) and (FHint.Column = LColumn) then
  begin
    if (hoFollowCursor in FHintOptions) and FHint.Shown then
    begin
      FHint.Anchor := PointF(AX + SKTREE_HINT_OFFSET, AY + SKTREE_HINT_OFFSET);
      VisualChanged;
    end;
    Exit;
  end;

  // New target: reset and arm the delay timer.
  FHint.Target := LTarget;
  FHint.Node := LNode;
  FHint.Column := LColumn;
  FHint.Anchor := PointF(AX + SKTREE_HINT_OFFSET, AY + SKTREE_HINT_OFFSET);
  FHint.StartStamp := FAnimClock;
  FHint.RevealStamp := -1;
  FHint.Shown := False;
  FHint.Text := '';

  // Resolve the border color of the hovered area (Colors.HintBorder = 0 is
  // the sentinel for "follow the active hot border color").
  if FColors.HintBorder <> 0 then
    LBorder := FColors.HintBorder
  else
    case LTarget of
      htCell, htTrackTick:
        LBorder := FColors.CellHotBorder;
      htHeader:
        LBorder := FColors.HeaderHotBorder;
      htFooter:
        LBorder := FColors.FooterHotBorder;
    else
      LBorder := FColors.RowHotBorder;
    end;
  if LBorder = 0 then
    LBorder := FColors.HotTrackColor;
  FHint.BorderColor := LBorder;

  // Resolve the text right away so the delay only times the reveal.
  LAllow := True;
  LText := '';
  // Remembers whether OnGetHint supplied its own text: an explicit hint text
  // always shows, even with hoTruncatedOnly active.
  LCustomHint := False;
  if Assigned(FOnGetHint) then
  begin
    FOnGetHint(Self, LNode, LColumn, LText, LAllow);
    if not LAllow then
    begin
      FHint.Target := htNone;
      Exit;
    end;
    LCustomHint := LText <> '';
  end;
  // An explicit OnGetHint text always shows, even with hoTruncatedOnly.
  if LText = '' then
    case LTarget of
      htCell:
        LText := GetNodeText(LNode, LColumn);
      htTrackTick:
        LText := GetNodeText(LNode, FMainColumn);
      htHeader:
        if (LColumn >= 0) and (LColumn < FColumns.Count) then
          LText := FColumns[LColumn].Text;
      htFooter:
        begin
          LText := '';
          if Assigned(FOnGetFooterText) then
            FOnGetFooterText(Self, LColumn, LText);
        end;
    end;

  // hoTruncatedOnly: data cells only hint when the text does not fit. The
  // check runs only when OnGetHint did not supply its own text, so an
  // explicit custom hint on an untruncated data cell still opens.
  if (LTarget = htCell) and (not LCustomHint) and (hoTruncatedOnly in FHintOptions) then
  begin
    LTruncated := False;
    LCellRect := CellRect(LNode, LColumn);
    if not LCellRect.IsEmpty then
    begin
      if (LColumn = FMainColumn) and (FColumns.VisibleCount > 0) then
      begin
        // The main column starts right of the expander / check / icon zones.
        LIndex := VisibleIndexOf(LNode);
        if LIndex >= 0 then
        begin
          LRect := RectF(
            LCellRect.Left + 4 + (FVisibleLevels[LIndex] + 1) * FIndentWidth +
            SKTREE_TOGGLE_AREA + SKTREE_CHECK_AREA + IfThen(FShowIcons, SKTREE_ICON_AREA, 0) + SKTREE_CELL_HPADDING,
            LCellRect.Top, LCellRect.Right - SKTREE_CELL_HPADDING, LCellRect.Bottom);
          LTruncated := TextWidth(GetNodeText(LNode, LColumn)) > LRect.Width;
        end;
      end
      else
        LTruncated := TextWidth(GetNodeText(LNode, LColumn)) > LCellRect.Width - 2 * SKTREE_CELL_HPADDING;
    end;
    if not LTruncated then
    begin
      FHint.Target := htNone;
      Exit;
    end;
  end;

  if LText = '' then
    LText := GetNodeText(LNode, LColumn);
  if LText = '' then
  begin
    FHint.Target := htNone;
    Exit;
  end;
  FHint.Text := WrapHintText(LText);
  VisualChanged;
end;

{ Advances the hint state machine on the worker thread: after HintDelay      }
{ seconds of rest the panel appears and fades / slides / pops in over        }
{ HintAnimDuration seconds (SkTEaseOutCubic). AnimationsActive keeps the     }
{ worker awake until the reveal finished.                                    }
procedure TSkiaVirtualTree.StepHint(const ADeltaSeconds: Double);
begin
  if FHint.Target = htNone then
    Exit;
  if not FHint.Shown then
  begin
    if (FHint.RevealStamp < 0) and (FAnimClock - FHint.StartStamp >= FHintDelay) then
      FHint.RevealStamp := FAnimClock;
    if FHint.RevealStamp >= 0 then
    begin
      FHint.Shown := True;
      VisualChanged;
    end;
  end;
end;

{ Draws the hint panel as the topmost overlay: rounded rect with a subtle   }
{ shadow, the resolved border color, and the word-wrapped text. The reveal   }
{ animation applies the same effect math as the add-node effects (fade,      }
{ vertical / horizontal slide, pop scale), eased by SkTEaseOutCubic and      }
{ clamped inside the control bounds.                                         }
procedure TSkiaVirtualTree.DrawHint(const ACanvas: ISkCanvas);
var
  LProgress, LEase, LAlpha, LScale: Single;
  LRect: TRectF;
  LCenter: TPointF;
  LLines: TArray<string>;
  LW, LH, LMaxW: Single;
  I: Integer;
  LLineY: Single;
begin
  if (FHint.Target = htNone) or (not FHint.Shown) or (FHint.Text = '') then
    Exit;
  if FHint.RevealStamp < 0 then
    Exit;
  LProgress := EnsureRange((FAnimClock - FHint.RevealStamp) / Max(0.01, FHintAnimDuration), 0, 1);
  LEase := SkTEaseOutCubic(LProgress);
  LAlpha := 1;

  ACanvas.Save;
  case FHintEffect of
    aeFadeIn:
      LAlpha := LEase;
    aeSlideIn:
      begin
        // Slide in from below (+Y) and from the left (-X) like the add effect.
        LAlpha := Min(1, LEase * 1.6);
        ACanvas.Translate(-12 * (1 - LEase), 10 * (1 - LEase));
      end;
    aePopScale:
      begin
        LAlpha := Min(1, LProgress * 1.4);
        LScale := 0.88 + 0.12 * LEase;
        LCenter := PointF(FHint.Anchor.X, FHint.Anchor.Y);
        ACanvas.Translate(LCenter.X, LCenter.Y);
        ACanvas.Scale(LScale, LScale);
        ACanvas.Translate(-LCenter.X, -LCenter.Y);
      end;
  end;

  // Measure the wrapped lines to size the panel.
  LLines := FHint.Text.Split([#10]);
  LW := 0;
  for I := 0 to High(LLines) do
    LW := Max(LW, TextWidth(LLines[I]));
  LW := Min(LW + 2 * SKTREE_HINT_PAD_X, FHintMaxWidth);
  LH := Length(LLines) * (FFontLineHeight + SKTREE_HINT_LINE_GAP) +
    2 * SKTREE_HINT_PAD_Y - SKTREE_HINT_LINE_GAP;
  LRect := RectF(FHint.Anchor.X, FHint.Anchor.Y, FHint.Anchor.X + LW, FHint.Anchor.Y + LH);

  // Clamp the panel inside the control bounds, preferring the other side of
  // the anchor when it would overflow the right / bottom edge.
  if LRect.Right > Width - 3 then
    LRect.Offset(Width - 3 - LRect.Right, 0);
  if LRect.Left < 3 then
    LRect.Offset(3 - LRect.Left, 0);
  if LRect.Bottom > Height - 3 then
    LRect.Offset(0, Height - 3 - LRect.Bottom);
  if LRect.Top < 3 then
    LRect.Offset(0, 3 - LRect.Top);

  // Subtle drop shadow behind the panel.
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor($FF000000, FDrawOpacity * LAlpha * 0.30);
  ACanvas.DrawRoundRect(RectF(LRect.Left + 2, LRect.Top + 3, LRect.Right + 2, LRect.Bottom + 3),
    SKTREE_HINT_RADIUS, SKTREE_HINT_RADIUS, FPaintFill);

  // Panel background + 1 px border in the resolved hot border color.
  FPaintFill.Color := SkTMulColor(FColors.HintBackground, FDrawOpacity * LAlpha);
  ACanvas.DrawRoundRect(LRect, SKTREE_HINT_RADIUS, SKTREE_HINT_RADIUS, FPaintFill);
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1;
  FPaintStroke.Color := SkTMulColor(FHint.BorderColor, FDrawOpacity * LAlpha);
  ACanvas.DrawRoundRect(LRect, SKTREE_HINT_RADIUS, SKTREE_HINT_RADIUS, FPaintStroke);

  // Word-wrapped text lines.
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(FColors.HintText, FDrawOpacity * LAlpha);
  LMaxW := LRect.Width - 2 * SKTREE_HINT_PAD_X;
  LLineY := LRect.Top + SKTREE_HINT_PAD_Y;
  for I := 0 to High(LLines) do
  begin
    ACanvas.DrawSimpleText(EllipsizeText(LLines[I], LMaxW),
      LRect.Left + SKTREE_HINT_PAD_X, LLineY - FFontAscent, FFont, FPaintFill);
    LLineY := LLineY + FFontLineHeight + SKTREE_HINT_LINE_GAP;
  end;
  ACanvas.Restore;
end;

{ -------------------------------------------------------------------------- }
{ Overlay scrollbars (VS Code / macOS style)                                  }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.DrawScrollbars(const ACanvas: ISkCanvas);
var
  LAlpha: Single;
  LBarW, LThumbH, LThumbTop, LThumbLeft: Single;
  LColor: TAlphaColor;
begin
  if not FShowScrollBars then
    Exit;
  LAlpha := FScrollbarAlpha * FDrawOpacity;

  // Bookmark / match markers live inside the vertical track. The lane keeps
  // a minimum visibility whenever marks exist, even after the thumb itself
  // has faded out - it is the only hint that offscreen rows carry marks.
  CollectTrackTicks;
  if FTrackTicks.Count > 0 then
  begin
    ApplyTrackTickFanout(FLastMousePos.Y);
    DrawTrackMarkers(ACanvas, Max(LAlpha, 0.55 * FDrawOpacity));
  end;

  if LAlpha <= 0.01 then
  begin
    DrawTrackTickTooltip(ACanvas);
    Exit;
  end;

  if (MaxScrollY > 0.1) and (ViewHeight > 8) then
  begin
    if (FHoverBarKind = bkVertical) or (FBarDragKind = bkVertical) then
      LBarW := SKTREE_SCROLLBAR_WIDTH
    else
      LBarW := SKTREE_SCROLLBAR_WIDTH - 5;
    LThumbH := Max(SKTREE_SCROLLBAR_MIN_THUMB, ViewHeight * ViewHeight / Max(1, ContentHeight));
    LThumbTop := ContentTop + (FScrollY / Max(0.1, MaxScrollY)) * Max(0, ViewHeight - LThumbH);
    if (FHoverBarKind = bkVertical) or (FBarDragKind = bkVertical) then
      LColor := FColors.ScrollBarHot
    else
      LColor := FColors.ScrollBar;
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(LColor, LAlpha * 0.6);
    ACanvas.DrawRoundRect(RectF(Width - LBarW - 3, LThumbTop, Width - 3, LThumbTop + LThumbH), LBarW / 2, LBarW / 2, FPaintFill);
  end;

  if (MaxScrollX > 0.1) and (Width > 8) then
  begin
    if (FHoverBarKind = bkHorizontal) or (FBarDragKind = bkHorizontal) then
      LBarW := SKTREE_SCROLLBAR_WIDTH
    else
      LBarW := SKTREE_SCROLLBAR_WIDTH - 5;
    LThumbH := Max(SKTREE_SCROLLBAR_MIN_THUMB, Width * Width / Max(1, ContentWidth));
    LThumbLeft := (FScrollX / Max(0.1, MaxScrollX)) * Max(0, Width - LThumbH);
    if (FHoverBarKind = bkHorizontal) or (FBarDragKind = bkHorizontal) then
      LColor := FColors.ScrollBarHot
    else
      LColor := FColors.ScrollBar;
    FPaintFill.Style := TSkPaintStyle.Fill;
    FPaintFill.Color := SkTMulColor(LColor, LAlpha * 0.6);
    // The horizontal bar sits directly above the footer band (or the bottom
    // edge) so it never covers footer text.
    ACanvas.DrawRoundRect(RectF(LThumbLeft, FooterTop - LBarW - 3, LThumbLeft + LThumbH, FooterTop - 3), LBarW / 2, LBarW / 2, FPaintFill);
  end;

  // The tooltip of the tick under the cursor floats above the thumbs.
  DrawTrackTickTooltip(ACanvas);
end;
{ -------------------------------------------------------------------------- }
{ Footer                                                                      }
{ -------------------------------------------------------------------------- }

{ Draws the per-column footer band. Each visible column gets its own cell
  aligned to that column's on-screen X/Width: pinned (fixed) columns are
  drawn at their pinned position, scrollable columns follow FScrollX with
  the fixed columns' width subtracted so they slide under the pinned area. }
procedure TSkiaVirtualTree.DrawFooter(const ACanvas: ISkCanvas);
var
  LX, LRight, LScreenLeft, LScreenRight: Single;
  I: Integer;
  LColumn: TSkiaTreeColumn;
  LRect: TRectF;
  LText: string;
begin
  if (not FShowFooter) or (FColumns = nil) then
    Exit;
  LRect := RectF(0, FooterTop, Width, Height);

  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := FColors.HeaderBackground;
  ACanvas.DrawRect(LRect, FPaintFill);

  // Top border of the footer mirrors the header's bottom border.
  FPaintStroke.Style := TSkPaintStyle.Stroke;
  FPaintStroke.StrokeWidth := 1;
  FPaintStroke.Color := FColors.HeaderBorder;
  ACanvas.DrawLine(0, FooterTop + 0.5, Width, FooterTop + 0.5, FPaintStroke);

  LX := 0; // content-space left edge; fixed columns ignore FScrollX
  for I := 0 to FColumns.Count - 1 do
  begin
    LColumn := FColumns[I];
    if not (coVisible in LColumn.Options) then
      Continue;
    LRight := LX + LColumn.Width;
    // ColumnScreenLeft centralizes the FixedColumns pinning rule.
    LScreenLeft := ColumnScreenLeft(I);
    LScreenRight := LScreenLeft + LColumn.Width;
    if (LScreenRight > 0) and (LScreenLeft < Width) then
    begin
      LRect := RectF(LScreenLeft, FooterTop, LScreenRight, Height);
      // Footer hover per HotTrackParts: translucent fill, 1 px border and/or
      // the dedicated hot font color of the hovered footer cell.
      if FHotTrack and FHotFooter and (FHotFooterColumn = I) then
      begin
        if htpFooterBackground in FHotTrackParts then
        begin
          FPaintFill.Style := TSkPaintStyle.Fill;
          FPaintFill.Color := SkTMulColor(FColors.FooterHotBackground, FDrawOpacity);
          ACanvas.DrawRect(LRect, FPaintFill);
        end;
        if htpFooterBorder in FHotTrackParts then
        begin
          FPaintStroke.Style := TSkPaintStyle.Stroke;
          FPaintStroke.StrokeWidth := 1;
          FPaintStroke.Color := SkTMulColor(FColors.FooterHotBorder, FDrawOpacity);
          ACanvas.DrawRect(RectF(LRect.Left + 0.5, LRect.Top + 0.5, LRect.Right - 0.5, LRect.Bottom - 0.5), FPaintStroke);
        end;
      end;
      if FShowGridLines then
      begin
        FPaintStroke.Style := TSkPaintStyle.Stroke;
        FPaintStroke.StrokeWidth := 1;
        FPaintStroke.Color := FColors.HeaderBorder;
        ACanvas.DrawLine(LScreenRight - 0.5, FooterTop + 4, LScreenRight - 0.5, Height - 4, FPaintStroke);
      end;
      // Per-column footer text from OnGetFooterText.
      LText := '';
      if Assigned(FOnGetFooterText) then
        FOnGetFooterText(Self, I, LText);
      if LText <> '' then
      begin
        FPaintFill.Style := TSkPaintStyle.Fill;
        if FHotTrack and FHotFooter and (FHotFooterColumn = I) and (htpFooterFont in FHotTrackParts) then
          FPaintFill.Color := FColors.FooterHotText
        else
          FPaintFill.Color := FColors.HeaderText;
        LText := EllipsizeText(LText, Max(4, LRect.Width - 2 * SKTREE_CELL_HPADDING));
        ACanvas.Save;
        ACanvas.ClipRect(LRect);
        case LColumn.Alignment of
          taRightJustify:
            ACanvas.DrawSimpleText(LText, LRect.Right - SKTREE_CELL_HPADDING - TextWidth(LText), FooterTop + (FFooterHeight - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
          taCenter:
            ACanvas.DrawSimpleText(LText, (LRect.Left + LRect.Right - TextWidth(LText)) / 2, FooterTop + (FFooterHeight - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
        else
          ACanvas.DrawSimpleText(LText, LRect.Left + SKTREE_CELL_HPADDING, FooterTop + (FFooterHeight - FFontLineHeight) / 2 - FFontAscent, FFont, FPaintFill);
        end;
        ACanvas.Restore;
      end;
    end;
    LX := LRight;
  end;
end;
{ -------------------------------------------------------------------------- }
{ Incremental search badge                                                    }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.DrawSearchBadge(const ACanvas: ISkCanvas);
var
  LAge, LAlpha: Single;
  LText: string;
  LW, LH: Single;
begin
  if FSearchText = '' then
    Exit;
  LAge := FAnimClock - FSearchStamp;
  if LAge > SKTREE_SEARCH_TIMEOUT + 0.5 then
    Exit;
  if LAge > SKTREE_SEARCH_TIMEOUT then
    LAlpha := EnsureRange(1 - (LAge - SKTREE_SEARCH_TIMEOUT) * 2, 0, 1)
  else
    LAlpha := 1;
  LAlpha := LAlpha * FDrawOpacity;
  if LAlpha < 0.02 then
    Exit;

  LText := 'Search: ' + FSearchText;
  LW := TextWidth(LText) + 26;
  LH := 26;
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(FColors.Accent, LAlpha);
  ACanvas.DrawRoundRect(RectF((Width - LW) / 2, Height - LH - 10, (Width + LW) / 2, Height - 10), LH / 2, LH / 2, FPaintFill);
  FPaintFill.Color := SkTMulColor($FFFFFFFF, LAlpha);
  ACanvas.DrawSimpleText(LText, (Width - TextWidth(LText)) / 2, Height - 10 - LH / 2 - FFontAscent, FFont, FPaintFill);
end;
{ -------------------------------------------------------------------------- }
{ Design-time placeholder                                                     }
{ -------------------------------------------------------------------------- }

procedure TSkiaVirtualTree.DrawDesignGhost(const ACanvas: ISkCanvas);
var
  I: Integer;
  LY: Single;
  LCaption: string;
begin
  if (not (csDesigning in ComponentState)) or (FVisibleNodes.Count > 0) then
    Exit;
  FPaintFill.Style := TSkPaintStyle.Fill;
  FPaintFill.Color := SkTMulColor(FColors.Text, 0.10);
  LY := ContentTop + 8;
  for I := 0 to 7 do
  begin
    if Odd(I) then
      FPaintFill.Color := SkTMulColor(FColors.Text, 0.10)
    else
      FPaintFill.Color := SkTMulColor(FColors.Text, 0.16);
    ACanvas.DrawRoundRect(RectF(10 + (I mod 3) * 14, LY, Width - 10, LY + FDefaultNodeHeight - SKTREE_ROW_VGAP), FSelectionBorderRadius, FSelectionBorderRadius, FPaintFill);
    LY := LY + FDefaultNodeHeight;
    if LY > Height - 40 then
      Break;
  end;
  FPaintFill.Color := SkTMulColor(FColors.Text, 0.55);
  LCaption := ClassName + ' - ready: call AddChild(nil, "Text")';
  ACanvas.DrawSimpleText(LCaption, (Width - TextWidth(LCaption)) / 2, Max(ContentTop + 14, (Height - FFontLineHeight) / 2 - FFontAscent), FFont, FPaintFill);
end;

end.

