/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import "PEDocument.h"
#import "PEKeyInfo.h"

#define PE_UNDO_HINT @" · ⌘Z to undo"

static const CGFloat kToolbarH = 38, kInspectorH = 124, kStatusH = 22, kSourceBarH = 24;

/* ---------- undo snapshots ---------- */

@interface PESnapshot : NSObject
@property (nonatomic, strong) PENode *root;
@property (nonatomic) PEFormat format;
@property (nonatomic, strong) NSArray *selection;
@property (nonatomic, copy) NSString *name;
@end

@implementation PESnapshot
@end

/* ---------- window controller: the title names the folder ---------- */

@interface PEWindowController : NSWindowController <NSWindowDelegate>
@end

@implementation PEWindowController
{
  NSUndoManager *fieldEditorUndo;
}

- (NSString *) windowTitleForDocumentDisplayName: (NSString *)name
{
  NSString *path = [[self document] fileName];
  if (path == nil) return name;
  NSString *dir = [[path stringByDeletingLastPathComponent] stringByAbbreviatingWithTildeInPath];
  return [NSString stringWithFormat: @"%@ — %@", name, dir];
}

/* GNUstep's field editor calls -removeAllActions on its undo manager
 * when editing ends (in the outline or the filter field).  While a field
 * editor is first responder, hand out a scratch manager so that doesn't
 * wipe the document's history. */
- (NSUndoManager *) windowWillReturnUndoManager: (NSWindow *)w
{
  id fr = [w firstResponder];
  if ([fr isKindOfClass: [NSTextView class]] && [fr isFieldEditor])
    {
      if (fieldEditorUndo == nil) fieldEditorUndo = [[NSUndoManager alloc] init];
      return fieldEditorUndo;
    }
  return [[self document] undoManager];
}

@end

/* ---------- the document ---------- */

@implementation PEDocument
{
  NSWindow *window;
  PEOutlineView *outline;
  NSScrollView *outlineScroll;
  NSTableColumn *keyCol, *typeCol, *valueCol;
  NSView *sourceBox;
  NSTextView *textView;
  PEBarView *sourceBar;
  NSTextField *sourceBarLabel;
  PEBarView *toolbar, *inspector, *statusBar;
  NSButton *bAdd, *bChild, *bDel, *bDup, *bUndo, *bRedo, *bSort, *bSave;
  NSSegmentedControl *viewSeg, *formatSeg;
  NSSearchField *search;
  NSTextField *pathLabel, *descLabel, *issueLabel, *cmdPrefix, *cmdField, *statusLeft, *statusRight;
  NSButton *fixButton, *copyButton;
  NSFont *mono, *ui, *small;

  PENode *selected;
  PENode *menuNode;
  NSMenu *contextMenu;
  NSString *fixKind;
  NSString *filterText;
  NSString *message;
  NSString *srcError;
  NSInteger srcErrorLine;
  BOOL sourceMode, srcBurst, reloading, loadingText;
  NSTimer *srcTimer;
}

- (id) init
{
  if ((self = [super init]))
    {
      _root = [PENode nodeWithType: PETypeDict value: nil key: nil];
      _root.expanded = YES;
      _format = PEFormatXML;
      filterText = @"";
      message = @"";
    }
  return self;
}

- (void) dealloc
{
  [srcTimer invalidate];
  [[NSNotificationCenter defaultCenter] removeObserver: self];
}

/* ---------- reading and writing ---------- */

- (BOOL) readFromData: (NSData *)data ofType: (NSString *)type error: (NSError **)outError
{
  PEFormat f = PEFormatXML;
  NSString *msg = nil;
  PENode *n = [PEPlistText nodeFromData: data format: &f error: &msg];
  if (n == nil)
    {
      if (outError)
        *outError = [NSError errorWithDomain: @"PlistEditor" code: 1
          userInfo: [NSDictionary dictionaryWithObjectsAndKeys:
            @"This file isn't a property list Plist Editor can read.", NSLocalizedDescriptionKey,
            msg ? msg : @"", NSLocalizedFailureReasonErrorKey,
            msg ? msg : @"", NSLocalizedRecoverySuggestionErrorKey, nil]];
      return NO;
    }
  n.expanded = YES;
  _root = n;
  _format = f;
  selected = nil;
  srcError = nil;
  if (window)
    {
      if (sourceMode) [self loadSourceText];
      [self reloadOutline];
    }
  return YES;
}

- (NSData *) dataOfType: (NSString *)type error: (NSError **)outError
{
  NSString *msg = nil;
  NSData *d = nil;
  if (srcError)
    msg = [NSString stringWithFormat: @"Fix the source text before saving. %@%@",
                    srcErrorLine ? [NSString stringWithFormat: @"Line %ld: ", (long)srcErrorLine] : @"", srcError];
  else
    d = [PEPlistText dataForNode: _root format: _format error: &msg];
  if (d == nil)
    {
      if (outError)
        *outError = [NSError errorWithDomain: @"PlistEditor" code: 2
          userInfo: [NSDictionary dictionaryWithObjectsAndKeys:
            @"The document wasn't saved.", NSLocalizedDescriptionKey,
            msg, NSLocalizedFailureReasonErrorKey,
            msg, NSLocalizedRecoverySuggestionErrorKey, nil]];
      message = msg;
      [self refreshStatus];
      return nil;
    }
  message = [NSString stringWithFormat: @"Saved as %@", [PEPlistText nameForFormat: _format]];
  [self performSelector: @selector(refreshStatus) withObject: nil afterDelay: 0];
  return d;
}

/* GNUstep moves the original file aside before it asks for the data, and
 * doesn't move it back if that fails; check the data can be made first. */
- (BOOL) writeSafelyToURL: (NSURL *)url ofType: (NSString *)type
         forSaveOperation: (NSSaveOperationType)op error: (NSError **)outError
{
  NSError *e = nil;
  if ([self dataOfType: type error: &e] == nil)
    {
      if (outError) *outError = e;
      return NO;
    }
  return [super writeSafelyToURL: url ofType: type forSaveOperation: op error: outError];
}

/* ---------- building the window ---------- */

- (NSString *) windowNibName
{
  return nil;
}

- (NSTextField *) label: (NSRect)r font: (NSFont *)f in: (NSView *)v
{
  NSTextField *t = [[NSTextField alloc] initWithFrame: r];
  [t setEditable: NO];
  [t setSelectable: NO];
  [t setBezeled: NO];
  [t setBordered: NO];
  [t setDrawsBackground: NO];
  [t setFont: f];
  [t setTextColor: [NSColor controlTextColor]];
  [t setStringValue: @""];
  [v addSubview: t];
  return t;
}

- (NSButton *) button: (NSString *)title action: (SEL)a x: (CGFloat *)x y: (CGFloat)y in: (NSView *)v
{
  NSButton *b = [[NSButton alloc] initWithFrame: NSMakeRect(*x, y, 40, 24)];
  [b setTitle: title];
  [b setButtonType: NSMomentaryPushInButton];
  [b setBezelStyle: NSRoundedBezelStyle];
  [b setFont: ui];
  [b setTarget: self];
  [b setAction: a];
  NSRect f = [b frame];
  f.size.height = 24;
  f.size.width = MAX(ceil([ui widthOfString: title]) + 24, 32);
  f.origin.y = y;
  [b setFrame: f];
  [v addSubview: b];
  *x += f.size.width + 5;
  return b;
}

- (void) makeWindowControllers
{
  mono = [NSFont userFixedPitchFontOfSize: 12];
  ui = [NSFont systemFontOfSize: 12];
  small = [NSFont systemFontOfSize: 11];

  window = [[NSWindow alloc] initWithContentRect: NSMakeRect(110, 110, 1140, 660)
                                       styleMask: NSTitledWindowMask | NSClosableWindowMask
                                                  | NSMiniaturizableWindowMask | NSResizableWindowMask
                                         backing: NSBackingStoreBuffered
                                           defer: NO];
  [window setMinSize: NSMakeSize(1100, 420)];
  PEWindowController *wc = [[PEWindowController alloc] initWithWindow: window];
  [window setDelegate: wc];
  [self addWindowController: wc];
  [self buildUI];
  [wc setShouldCascadeWindows: YES];

  NSUndoManager *um = [self undoManager];
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  [nc addObserver: self selector: @selector(undoStateChanged:) name: NSUndoManagerWillCloseUndoGroupNotification object: um];
  [nc addObserver: self selector: @selector(undoStateChanged:) name: NSUndoManagerDidUndoChangeNotification object: um];
  [nc addObserver: self selector: @selector(undoStateChanged:) name: NSUndoManagerDidRedoChangeNotification object: um];
  [nc addObserver: self selector: @selector(undoStateChanged:) name: NSUndoManagerCheckpointNotification object: um];

  if (selected == nil)
    selected = [_root.children count] ? _root.children[0] : _root;
  [self reloadOutline];
  [window makeFirstResponder: outline];
}

- (void) buildUI
{
  NSView *content = [window contentView];
  NSRect b = [content bounds];
  CGFloat W = b.size.width, H = b.size.height;

  /* toolbar */
  toolbar = [[PEBarView alloc] initWithFrame: NSMakeRect(0, H - kToolbarH, W, kToolbarH)];
  toolbar.lineAtBottom = YES;
  [toolbar setAutoresizingMask: NSViewWidthSizable | NSViewMinYMargin];
  [content addSubview: toolbar];
  CGFloat x = 10, y = 7;
  bAdd = [self button: @"+ Item" action: @selector(addItem:) x: &x y: y in: toolbar];
  bChild = [self button: @"+ Child" action: @selector(addChild:) x: &x y: y in: toolbar];
  bDel = [self button: @"−" action: @selector(deleteItem:) x: &x y: y in: toolbar];
  bDup = [self button: @"Duplicate" action: @selector(duplicateItem:) x: &x y: y in: toolbar];
  x += 8;
  bUndo = [self button: @"Undo" action: @selector(undo:) x: &x y: y in: toolbar];
  bRedo = [self button: @"Redo" action: @selector(redo:) x: &x y: y in: toolbar];
  bSort = [self button: @"Sort Keys" action: @selector(sortKeys:) x: &x y: y in: toolbar];
  x += 8;
  viewSeg = [[NSSegmentedControl alloc] initWithFrame: NSMakeRect(x, y, 132, 24)];
  [viewSeg setSegmentCount: 2];
  [viewSeg setLabel: @"Outline" forSegment: 0];
  [viewSeg setLabel: @"Source" forSegment: 1];
  [viewSeg setWidth: 64 forSegment: 0];
  [viewSeg setWidth: 64 forSegment: 1];
  [[viewSeg cell] setTrackingMode: NSSegmentSwitchTrackingSelectOne];
  [viewSeg setFont: ui];
  [viewSeg setSelectedSegment: 0];
  [viewSeg setTarget: self];
  [viewSeg setAction: @selector(viewChanged:)];
  [toolbar addSubview: viewSeg];

  CGFloat rx = W - 10;
  CGFloat saveW = 62;
  bSave = [[NSButton alloc] initWithFrame: NSMakeRect(rx - saveW, y, saveW, 24)];
  [bSave setTitle: @"Save"];
  [bSave setBezelStyle: NSRoundedBezelStyle];
  [bSave setFont: ui];
  [bSave setTarget: self];
  [bSave setAction: @selector(saveDocument:)];
  [bSave setAutoresizingMask: NSViewMinXMargin];
  [toolbar addSubview: bSave];
  rx -= saveW + 8;
  search = [[NSSearchField alloc] initWithFrame: NSMakeRect(rx - 184, y, 184, 24)];
  [[search cell] setPlaceholderString: @"Filter keys and values"];
  [search setFont: ui];
  [search setDelegate: (id)self];
  [search setTarget: self];
  [search setAction: @selector(filterChanged:)];
  [search setAutoresizingMask: NSViewMinXMargin];
  [toolbar addSubview: search];
  rx -= 184 + 10;
  formatSeg = [[NSSegmentedControl alloc] initWithFrame: NSMakeRect(rx - 186, y, 186, 24)];
  [formatSeg setSegmentCount: 3];
  [formatSeg setLabel: @"XML" forSegment: 0];
  [formatSeg setLabel: @"Binary" forSegment: 1];
  [formatSeg setLabel: @"OpenStep" forSegment: 2];
  [formatSeg setWidth: 50 forSegment: 0];
  [formatSeg setWidth: 60 forSegment: 1];
  [formatSeg setWidth: 74 forSegment: 2];
  [[formatSeg cell] setTrackingMode: NSSegmentSwitchTrackingSelectOne];
  [formatSeg setFont: ui];
  [formatSeg setTarget: self];
  [formatSeg setAction: @selector(formatChanged:)];
  [formatSeg setAutoresizingMask: NSViewMinXMargin];
  [toolbar addSubview: formatSeg];

  /* main area */
  NSRect main = NSMakeRect(0, kStatusH + kInspectorH, W, H - kStatusH - kInspectorH - kToolbarH);
  outlineScroll = [[NSScrollView alloc] initWithFrame: main];
  [outlineScroll setHasVerticalScroller: YES];
  [outlineScroll setHasHorizontalScroller: NO];
  [outlineScroll setBorderType: NSNoBorder];
  [outlineScroll setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  NSSize cs = [outlineScroll contentSize];
  outline = [[PEOutlineView alloc] initWithFrame: NSMakeRect(0, 0, cs.width, cs.height)];

  keyCol = [[NSTableColumn alloc] initWithIdentifier: @"key"];
  [[keyCol headerCell] setStringValue: @"Key"];
  [keyCol setWidth: 320];
  [keyCol setMinWidth: 120];
  PEKeyCell *kc = [[PEKeyCell alloc] initTextCell: @""];
  [kc setFont: mono];
  [kc setEditable: YES];
  [kc setLineBreakMode: NSLineBreakByTruncatingTail];
  [keyCol setDataCell: kc];
  [keyCol setEditable: YES];

  typeCol = [[NSTableColumn alloc] initWithIdentifier: @"type"];
  [[typeCol headerCell] setStringValue: @"Type"];
  [typeCol setWidth: 130];
  [typeCol setMinWidth: 100];
  PETypeCell *tc = [[PETypeCell alloc] initTextCell: @""];
  [tc setFont: ui];
  [tc setEditable: NO];
  [typeCol setDataCell: tc];
  [typeCol setEditable: NO];

  valueCol = [[NSTableColumn alloc] initWithIdentifier: @"value"];
  [[valueCol headerCell] setStringValue: @"Value"];
  [valueCol setWidth: MAX(200, cs.width - 320 - 130 - 10)];
  [valueCol setMinWidth: 120];
  NSTextFieldCell *vc = [[NSTextFieldCell alloc] initTextCell: @""];
  [vc setFont: mono];
  [vc setEditable: YES];
  [vc setLineBreakMode: NSLineBreakByTruncatingTail];
  [valueCol setDataCell: vc];
  [valueCol setEditable: YES];

  [outline addTableColumn: keyCol];
  [outline addTableColumn: typeCol];
  [outline addTableColumn: valueCol];
  [outline setOutlineTableColumn: keyCol];
  [outline setAutoresizesOutlineColumn: NO];
  [outline setIndentationPerLevel: 16];
  [outline setRowHeight: ceil([mono boundingRectForFont].size.height) + 6];
  [outline setAllowsMultipleSelection: NO];
  [outline setAllowsEmptySelection: YES];
  [outline setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [outline setDataSource: (id)self];
  [outline setDelegate: (id)self];
  [outline setTarget: self];
  [outline setAction: @selector(outlineClicked:)];
  [outline setDoubleAction: @selector(outlineDoubleClicked:)];
  outline.keyTarget = self;
  [outlineScroll setDocumentView: outline];
  [outline sizeLastColumnToFit];
  [content addSubview: outlineScroll];

  /* source view */
  sourceBox = [[NSView alloc] initWithFrame: main];
  [sourceBox setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  NSScrollView *ts = [[NSScrollView alloc] initWithFrame: NSMakeRect(0, kSourceBarH, W, main.size.height - kSourceBarH)];
  [ts setHasVerticalScroller: YES];
  [ts setBorderType: NSNoBorder];
  [ts setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  NSSize tcs = [ts contentSize];
  textView = [[NSTextView alloc] initWithFrame: NSMakeRect(0, 0, tcs.width, tcs.height)];
  [textView setMinSize: NSMakeSize(0, tcs.height)];
  [textView setMaxSize: NSMakeSize(1e7, 1e7)];
  [textView setVerticallyResizable: YES];
  [textView setHorizontallyResizable: NO];
  [textView setAutoresizingMask: NSViewWidthSizable];
  [[textView textContainer] setWidthTracksTextView: YES];
  [textView setRichText: NO];
  [textView setImportsGraphics: NO];
  [textView setAllowsUndo: NO];
  [textView setFont: mono];
  [textView setTextContainerInset: NSMakeSize(8, 8)];
  [textView setDelegate: (id)self];
  [ts setDocumentView: textView];
  [sourceBox addSubview: ts];
  sourceBar = [[PEBarView alloc] initWithFrame: NSMakeRect(0, 0, W, kSourceBarH)];
  sourceBar.lineAtTop = YES;
  [sourceBar setAutoresizingMask: NSViewWidthSizable | NSViewMaxYMargin];
  sourceBarLabel = [self label: NSMakeRect(10, 4, W - 20, 16) font: small in: sourceBar];
  [sourceBarLabel setAutoresizingMask: NSViewWidthSizable];
  [sourceBox addSubview: sourceBar];
  [sourceBox setHidden: YES];
  [content addSubview: sourceBox];

  /* inspector */
  inspector = [[PEBarView alloc] initWithFrame: NSMakeRect(0, kStatusH, W, kInspectorH)];
  inspector.lineAtTop = YES;
  [inspector setAutoresizingMask: NSViewWidthSizable | NSViewMaxYMargin];
  [content addSubview: inspector];
  pathLabel = [self label: NSMakeRect(12, 8, W - 24, 16) font: [NSFont userFixedPitchFontOfSize: 11] in: inspector];
  [pathLabel setAutoresizingMask: NSViewWidthSizable];
  descLabel = [self label: NSMakeRect(12, 27, W - 24, 34) font: ui in: inspector];
  [[descLabel cell] setWraps: YES];
  [descLabel setAutoresizingMask: NSViewWidthSizable];
  issueLabel = [self label: NSMakeRect(12, 66, W - 24 - 160, 18) font: ui in: inspector];
  [issueLabel setAutoresizingMask: NSViewWidthSizable];
  fixButton = [[NSButton alloc] initWithFrame: NSMakeRect(W - 12 - 150, 63, 150, 24)];
  [fixButton setBezelStyle: NSRoundedBezelStyle];
  [fixButton setFont: ui];
  [fixButton setTarget: self];
  [fixButton setAction: @selector(fixIssue:)];
  [fixButton setAutoresizingMask: NSViewMinXMargin];
  [inspector addSubview: fixButton];
  cmdPrefix = [self label: NSMakeRect(12, 96, 84, 18) font: ui in: inspector];
  [cmdPrefix setStringValue: @"In Terminal:"];
  cmdField = [[NSTextField alloc] initWithFrame: NSMakeRect(98, 93, W - 98 - 12 - 76, 22)];
  [cmdField setEditable: NO];
  [cmdField setSelectable: YES];
  [cmdField setBezeled: YES];
  [cmdField setDrawsBackground: YES];
  [cmdField setFont: [NSFont userFixedPitchFontOfSize: 11]];
  [cmdField setAutoresizingMask: NSViewWidthSizable];
  [inspector addSubview: cmdField];
  copyButton = [[NSButton alloc] initWithFrame: NSMakeRect(W - 12 - 70, 92, 70, 24)];
  [copyButton setTitle: @"Copy"];
  [copyButton setBezelStyle: NSRoundedBezelStyle];
  [copyButton setFont: ui];
  [copyButton setTarget: self];
  [copyButton setAction: @selector(copyCommand:)];
  [copyButton setAutoresizingMask: NSViewMinXMargin];
  [inspector addSubview: copyButton];

  /* status bar */
  statusBar = [[PEBarView alloc] initWithFrame: NSMakeRect(0, 0, W, kStatusH)];
  statusBar.lineAtTop = YES;
  [statusBar setAutoresizingMask: NSViewWidthSizable | NSViewMaxYMargin];
  [content addSubview: statusBar];
  statusLeft = [self label: NSMakeRect(10, 3, W - 400, 16) font: small in: statusBar];
  [statusLeft setAutoresizingMask: NSViewWidthSizable];
  statusRight = [self label: NSMakeRect(W - 380, 3, 370, 16) font: small in: statusBar];
  [statusRight setAlignment: NSRightTextAlignment];
  [statusRight setAutoresizingMask: NSViewMinXMargin];

  [self applyColors];
}

- (void) applyColors
{
  NSColor *text = [NSColor controlTextColor];
  NSColor *dim = [NSColor disabledControlTextColor];
  for (NSTextField *t in [NSArray arrayWithObjects: descLabel, issueLabel, cmdPrefix, statusLeft, nil])
    [t setTextColor: text];
  [pathLabel setTextColor: dim];
  [cmdField setTextColor: [NSColor textColor]];
  [cmdField setBackgroundColor: [NSColor textBackgroundColor]];
  [textView setBackgroundColor: [NSColor textBackgroundColor]];
  [textView setTextColor: [NSColor textColor]];
  [textView setInsertionPointColor: [NSColor textColor]];
  toolbar.fillColor = nil;
  inspector.fillColor = nil;
  statusBar.fillColor = nil;
  [self refreshSourceBar];
  [self refreshStatus];
  [self refreshInspector];
  [[window contentView] setNeedsDisplay: YES];
  [outline setNeedsDisplay: YES];
}

- (void) appearanceChanged
{
  [self applyColors];
}

/* ---------- the outline's data ---------- */

- (BOOL) node: (PENode *)n matches: (NSString *)q
{
  if (n.key && [n.key rangeOfString: q options: NSCaseInsensitiveSearch].location != NSNotFound) return YES;
  if (![n isContainer] && [[n displayValue] rangeOfString: q options: NSCaseInsensitiveSearch].location != NSNotFound) return YES;
  return NO;
}

- (BOOL) anyMatch: (PENode *)n
{
  if ([self node: n matches: filterText]) return YES;
  for (PENode *c in n.children)
    if ([self anyMatch: c]) return YES;
  return NO;
}

- (NSArray *) visibleChildren: (PENode *)n
{
  /* a dictionary or array whose own key matches shows everything in it */
  if ([filterText length] == 0) return n.children;
  for (PENode *a = n; a.parent != nil; a = a.parent)
    if ([self node: a matches: filterText]) return n.children;
  NSMutableArray *a = [NSMutableArray array];
  for (PENode *c in n.children)
    if ([self anyMatch: c]) [a addObject: c];
  return a;
}

- (NSInteger) outlineView: (NSOutlineView *)ov numberOfChildrenOfItem: (id)item
{
  if (item == nil) return 1;
  return [[self visibleChildren: item] count];
}

- (id) outlineView: (NSOutlineView *)ov child: (NSInteger)i ofItem: (id)item
{
  if (item == nil) return _root;
  return [[self visibleChildren: item] objectAtIndex: i];
}

- (BOOL) outlineView: (NSOutlineView *)ov isItemExpandable: (id)item
{
  return [(PENode *)item isContainer];
}

- (id) outlineView: (NSOutlineView *)ov objectValueForTableColumn: (NSTableColumn *)col byItem: (id)item
{
  PENode *n = item;
  NSString *ident = [col identifier];
  if ([ident isEqual: @"key"])
    {
      if (n.parent == nil) return @"Root";
      if (n.parent.type == PETypeArray)
        return [NSString stringWithFormat: @"Item %lu", (unsigned long)[n indexInParent]];
      return n.key;
    }
  if ([ident isEqual: @"type"])
    return [PENode nameForType: n.type];
  if (n.type == PETypeData && [ov editedRow] >= 0 && [ov itemAtRow: [ov editedRow]] == n)
    return [PENode hexStringForData: n.value grouped: YES];
  return [n displayValue];
}

- (void) outlineView: (NSOutlineView *)ov willDisplayCell: (id)cell
      forTableColumn: (NSTableColumn *)col item: (id)item
{
  PENode *n = item;
  NSString *ident = [col identifier];
  NSInteger row = [ov rowForItem: item];
  BOOL sel = row >= 0 && [ov isRowSelected: row];
  NSColor *text = sel ? [NSColor selectedControlTextColor] : [NSColor controlTextColor];
  NSColor *dim = [NSColor disabledControlTextColor];
  if ([ident isEqual: @"key"])
    {
      BOOL plain = n.parent == nil || n.parent.type == PETypeArray;
      [cell setFont: plain ? ui : mono];
      [cell setTextColor: plain && !sel ? dim : text];
      [(PEKeyCell *)cell setWarning: [PEKeyInfo nodeHasWarning: n]];
    }
  else if ([ident isEqual: @"type"])
    {
      [(PETypeCell *)cell setPeType: n.type];
      [(PETypeCell *)cell setShowsArrow: n.parent != nil];
      [cell setTextColor: text];
    }
  else
    {
      BOOL box = [n isContainer];
      [cell setFont: box ? ui : mono];
      [cell setTextColor: box && !sel ? dim : text];
    }
}

- (BOOL) outlineView: (NSOutlineView *)ov shouldEditTableColumn: (NSTableColumn *)col item: (id)item
{
  PENode *n = item;
  if (sourceMode) return NO;
  if (col == keyCol)
    return n.parent != nil && n.parent.type == PETypeDict;
  if (col == valueCol)
    return ![n isContainer] && n.type != PETypeBool;
  return NO;
}

- (void) outlineView: (NSOutlineView *)ov setObjectValue: (id)obj
      forTableColumn: (NSTableColumn *)col byItem: (id)item
{
  PENode *n = item;
  NSString *text = [obj description];
  if (col == keyCol)
    {
      if (n.parent == nil || n.parent.type != PETypeDict || [text isEqual: n.key]) return;
      if ([text length] == 0)
        {
          [self say: @"A key can't be empty."];
          NSBeep();
          return;
        }
      for (PENode *c in n.parent.children)
        if (c != n && [c.key isEqual: text])
          {
            [self say: [NSString stringWithFormat: @"“%@” is already a key in this dictionary.", text]];
            NSBeep();
            return;
          }
      [self pushUndo: @"Edit Key"];
      n.key = text;
      message = @"";
    }
  else if (col == valueCol)
    {
      if ([n isContainer] || n.type == PETypeBool) return;
      NSString *err = nil;
      id v = [PENode valueFromText: text type: n.type error: &err];
      if (v == nil)
        {
          [self say: err];
          NSBeep();
          return;
        }
      if ([v isEqual: n.value]) return;
      [self pushUndo: @"Edit Value"];
      n.value = v;
      message = @"";
    }
  [outline setNeedsDisplay: YES];
  [self refreshInspector];
  [self refreshStatus];
  [self refreshControls];
}

- (void) outlineViewSelectionDidChange: (NSNotification *)note
{
  if (reloading) return;
  NSInteger r = [outline selectedRow];
  selected = r >= 0 ? [outline itemAtRow: r] : nil;
  [self refreshInspector];
  [self refreshControls];
}

- (void) outlineViewItemDidExpand: (NSNotification *)note
{
  if (reloading || [filterText length]) return;
  PENode *n = [[note userInfo] objectForKey: @"NSObject"];
  n.expanded = YES;
}

- (void) outlineViewItemDidCollapse: (NSNotification *)note
{
  if (reloading || [filterText length]) return;
  PENode *n = [[note userInfo] objectForKey: @"NSObject"];
  n.expanded = NO;
}

- (void) syncExpansion: (PENode *)n
{
  if (![n isContainer]) return;
  BOOL want = [filterText length] ? YES : n.expanded;
  if (want)
    {
      if (![outline isItemExpanded: n]) [outline expandItem: n];
      for (PENode *c in [self visibleChildren: n])
        [self syncExpansion: c];
    }
  else if ([outline isItemExpanded: n])
    [outline collapseItem: n];
}

- (void) reloadOutline
{
  reloading = YES;
  [outline reloadData];
  [self syncExpansion: _root];
  NSInteger r = selected ? [outline rowForItem: selected] : -1;
  if (r < 0 && selected)
    {
      /* select the nearest visible ancestor */
      PENode *p = selected.parent;
      while (p && [outline rowForItem: p] < 0) p = p.parent;
      if (p) r = [outline rowForItem: p];
    }
  if (r >= 0)
    {
      [outline selectRow: r byExtendingSelection: NO];
      [outline scrollRowToVisible: r];
      selected = [outline itemAtRow: r];
    }
  else
    {
      [outline deselectAll: nil];
      selected = nil;
    }
  reloading = NO;
  [outline setNeedsDisplay: YES];
  [self refreshInspector];
  [self refreshStatus];
  [self refreshControls];
}

/* ---------- undo ---------- */

- (PESnapshot *) snapshotNamed: (NSString *)name
{
  PESnapshot *s = [[PESnapshot alloc] init];
  s.root = [_root deepCopy];
  s.format = _format;
  s.selection = selected ? [selected indexPath] : nil;
  s.name = name;
  return s;
}

- (void) pushUndo: (NSString *)name
{
  NSUndoManager *um = [self undoManager];
  [um registerUndoWithTarget: self selector: @selector(restoreSnapshot:) object: [self snapshotNamed: name]];
  [um setActionName: name];
}

- (void) restoreSnapshot: (PESnapshot *)s
{
  NSUndoManager *um = [self undoManager];
  BOOL undoing = [um isUndoing];
  [um registerUndoWithTarget: self selector: @selector(restoreSnapshot:) object: [self snapshotNamed: s.name]];
  [um setActionName: s.name ? s.name : @""];
  _root = s.root;
  _format = s.format;
  selected = s.selection ? [_root nodeAtIndexPath: s.selection] : nil;
  srcError = nil;
  srcBurst = NO;
  message = undoing ? [NSString stringWithFormat: @"Undid %@", s.name] : [NSString stringWithFormat: @"Redid %@", s.name];
  if (sourceMode) [self loadSourceText];
  [self reloadOutline];
}

- (void) undo: (id)sender
{
  [self endEditing];
  if ([[self undoManager] canUndo]) [[self undoManager] undo];
}

- (void) redo: (id)sender
{
  [self endEditing];
  if ([[self undoManager] canRedo]) [[self undoManager] redo];
}

- (void) undoStateChanged: (NSNotification *)n
{
  [self performSelector: @selector(refreshAfterUndoChange) withObject: nil afterDelay: 0];
}

- (void) refreshAfterUndoChange
{
  [self refreshControls];
  [self refreshStatus];
}

- (void) endEditing
{
  if ([outline editedRow] >= 0)
    [window makeFirstResponder: outline];
}

/* ---------- actions ---------- */

- (void) say: (NSString *)m
{
  message = m ? m : @"";
  [self refreshStatus];
}

- (void) selectNode: (PENode *)n
{
  selected = n;
  [self reloadOutline];
}

- (void) editNode: (PENode *)n column: (NSTableColumn *)col
{
  NSInteger r = [outline rowForItem: n];
  if (r < 0) return;
  NSInteger c = [[outline tableColumns] indexOfObject: col];
  [outline selectRow: r byExtendingSelection: NO];
  [outline scrollRowToVisible: r];
  [outline editColumn: c row: r withEvent: nil select: YES];
}

- (void) insertNewItemAsChild: (BOOL)asChild
{
  if (sourceMode) return;
  [self endEditing];
  PENode *sel = selected ? selected : _root;
  PENode *target;
  NSUInteger at;
  if (asChild || sel.parent == nil)
    {
      target = sel;
      at = [sel.children count];
    }
  else
    {
      target = sel.parent;
      at = [sel indexInParent] + 1;
    }
  if (![target isContainer]) { NSBeep(); return; }
  [self pushUndo: asChild ? @"Add Child" : @"Add Item"];
  PENode *n = [PENode nodeWithType: PETypeString value: @""
                               key: target.type == PETypeDict ? [target uniqueKeyFrom: @"New item"] : nil];
  [target insertChild: n atIndex: at];
  target.expanded = YES;
  if ([filterText length]) { filterText = @""; [search setStringValue: @""]; }
  message = @"";
  [self selectNode: n];
  [self editNode: n column: target.type == PETypeDict ? keyCol : valueCol];
}

- (void) addItem: (id)sender { [self insertNewItemAsChild: NO]; }
- (void) addChild: (id)sender { [self insertNewItemAsChild: YES]; }

- (void) deleteItem: (id)sender
{
  if (sourceMode) return;
  [self endEditing];
  PENode *n = selected;
  if (n == nil || n.parent == nil) { NSBeep(); return; }
  PENode *p = n.parent;
  NSUInteger i = [n indexInParent];
  NSString *what = p.type == PETypeDict
    ? [NSString stringWithFormat: @"“%@”", n.key]
    : [NSString stringWithFormat: @"item %lu", (unsigned long)i];
  [self pushUndo: @"Delete"];
  [p removeChildAtIndex: i];
  PENode *next = i < [p.children count] ? p.children[i] : (i > 0 ? p.children[i - 1] : p);
  message = [NSString stringWithFormat: @"Deleted %@%@", what, PE_UNDO_HINT];
  [self selectNode: next];
}

- (void) duplicateItem: (id)sender
{
  if (sourceMode) return;
  [self endEditing];
  PENode *n = selected;
  if (n == nil || n.parent == nil) { NSBeep(); return; }
  PENode *p = n.parent;
  [self pushUndo: @"Duplicate"];
  PENode *c = [n deepCopy];
  if (p.type == PETypeDict)
    c.key = [p uniqueKeyFrom: [NSString stringWithFormat: @"%@ copy", n.key]];
  [p insertChild: c atIndex: [n indexInParent] + 1];
  message = @"Duplicated";
  [self selectNode: c];
}

- (PENode *) sortTarget
{
  PENode *n = selected ? selected : _root;
  if (n.type != PETypeDict && n.parent && n.parent.type == PETypeDict) n = n.parent;
  return (n.type == PETypeDict && [n.children count] >= 2) ? n : nil;
}

- (void) sortKeys: (id)sender
{
  if (sourceMode) return;
  [self endEditing];
  PENode *n = [self sortTarget];
  if (n == nil) { NSBeep(); return; }
  [self pushUndo: @"Sort Keys"];
  [n sortKeys];
  message = [NSString stringWithFormat: @"Sorted %lu keys", (unsigned long)[n.children count]];
  [self reloadOutline];
}

- (void) outlineEditValue: (id)sender
{
  PENode *n = selected;
  if (n == nil) return;
  if (n.type == PETypeBool) { [self outlineToggleBool: sender]; return; }
  if ([n isContainer])
    {
      if (n.parent && n.parent.type == PETypeDict) [self editNode: n column: keyCol];
      return;
    }
  [self editNode: n column: valueCol];
}

- (void) outlineEditKey: (id)sender
{
  PENode *n = selected;
  if (n == nil || n.parent == nil) return;
  if (n.parent.type == PETypeDict) [self editNode: n column: keyCol];
  else [self outlineEditValue: sender];
}

- (void) outlineToggleBool: (id)sender
{
  PENode *n = selected;
  if (n == nil || n.type != PETypeBool) return;
  [self pushUndo: @"Edit Value"];
  n.value = [NSNumber numberWithBool: ![n.value boolValue]];
  message = @"";
  [self reloadOutline];
}

- (void) outlineClicked: (id)sender
{
  NSInteger row = [outline clickedRow], col = [outline clickedColumn];
  if (row < 0 || col < 0) return;
  PENode *n = [outline itemAtRow: row];
  NSTableColumn *tc = [[outline tableColumns] objectAtIndex: col];
  if (tc == typeCol && n.parent != nil)
    [self popUpTypeMenuFor: n];
  else if (tc == valueCol && n.type == PETypeBool)
    [self popUpBoolMenuFor: n];
}

- (void) outlineDoubleClicked: (id)sender
{
  NSInteger row = [outline clickedRow], col = [outline clickedColumn];
  if (row < 0) return;
  PENode *n = [outline itemAtRow: row];
  NSTableColumn *tc = col >= 0 ? [[outline tableColumns] objectAtIndex: col] : nil;
  if (tc == typeCol) return;
  if ([n isContainer])
    {
      if ([outline isItemExpanded: n]) [outline collapseItem: n];
      else [outline expandItem: n];
      return;
    }
  if (tc == keyCol && (n.parent == nil || n.parent.type == PETypeArray) && n.type != PETypeBool)
    [self editNode: n column: valueCol];
}

- (void) popUpMenu: (NSMenu *)menu
{
  NSEvent *e = [NSApp currentEvent];
  contextMenu = menu;   /* GNUstep keeps the menu up after this returns */
  [NSMenu popUpContextMenu: menu withEvent: e forView: outline];
}

- (void) popUpTypeMenuFor: (PENode *)n
{
  menuNode = n;
  NSMenu *m = [[NSMenu alloc] initWithTitle: @"Type"];
  PEType order[] = { PETypeString, PETypeNumber, PETypeBool, PETypeDate, PETypeData, PETypeArray, PETypeDict };
  for (int i = 0; i < PETypeCount; i++)
    {
      NSMenuItem *it = (NSMenuItem *)[m addItemWithTitle: [PENode nameForType: order[i]]
                                    action: @selector(typeChosen:) keyEquivalent: @""];
      [it setTarget: self];
      [it setTag: order[i]];
      if (order[i] == n.type) [it setState: NSOnState];
    }
  [self popUpMenu: m];
}

- (void) popUpBoolMenuFor: (PENode *)n
{
  menuNode = n;
  NSMenu *m = [[NSMenu alloc] initWithTitle: @"Value"];
  NSMenuItem *y = (NSMenuItem *)[m addItemWithTitle: @"YES" action: @selector(boolChosen:) keyEquivalent: @""];
  [y setTarget: self];
  [y setTag: 1];
  if ([n.value boolValue]) [y setState: NSOnState];
  NSMenuItem *no = (NSMenuItem *)[m addItemWithTitle: @"NO" action: @selector(boolChosen:) keyEquivalent: @""];
  [no setTarget: self];
  [no setTag: 0];
  if (![n.value boolValue]) [no setState: NSOnState];
  [self popUpMenu: m];
}

- (void) typeChosen: (NSMenuItem *)item
{
  PENode *n = menuNode;
  PEType t = (PEType)[item tag];
  if (n == nil || n.type == t) return;
  NSString *from = [PENode nameForType: n.type];
  [self pushUndo: @"Change Type"];
  [n convertToType: t];
  message = [NSString stringWithFormat: @"Changed %@ to %@%@", from, [PENode nameForType: t], PE_UNDO_HINT];
  [self selectNode: n];
}

- (void) boolChosen: (NSMenuItem *)item
{
  PENode *n = menuNode;
  BOOL v = [item tag] != 0;
  if (n == nil || [n.value boolValue] == v) return;
  [self pushUndo: @"Edit Value"];
  n.value = [NSNumber numberWithBool: v];
  message = @"";
  [self selectNode: n];
}

- (void) fixIssue: (id)sender
{
  if (selected == nil || fixKind == nil) return;
  [self pushUndo: [fixButton title]];
  message = [PEKeyInfo applyFix: fixKind toNode: selected];
  if (sourceMode) [self loadSourceText];
  [self reloadOutline];
}

- (void) copyCommand: (id)sender
{
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes: [NSArray arrayWithObject: NSStringPboardType] owner: nil];
  [pb setString: [cmdField stringValue] forType: NSStringPboardType];
  [self say: @"Copied the defaults command"];
}

- (void) formatChanged: (id)sender
{
  PEFormat f = (PEFormat)[formatSeg selectedSegment];
  if (f == _format) return;
  [self endEditing];
  [self pushUndo: @"Change Format"];
  _format = f;
  srcError = nil;
  message = [NSString stringWithFormat: @"Will save as %@%@", [PEPlistText nameForFormat: f], PE_UNDO_HINT];
  if (sourceMode) [self loadSourceText];
  [self refreshStatus];
  [self refreshControls];
}

- (void) viewChanged: (id)sender
{
  [self setSourceMode: [viewSeg selectedSegment] == 1];
}

- (void) showOutline: (id)sender { [self setSourceMode: NO]; }
- (void) showSource: (id)sender { [self setSourceMode: YES]; }

- (void) setSourceMode: (BOOL)on
{
  [self endEditing];
  if (on == sourceMode) { [self refreshControls]; return; }
  sourceMode = on;
  srcError = nil;
  srcBurst = NO;
  message = @"";
  [outlineScroll setHidden: on];
  [sourceBox setHidden: !on];
  if (on)
    {
      [self loadSourceText];
      [window makeFirstResponder: textView];
    }
  else
    {
      [self reloadOutline];
      [window makeFirstResponder: outline];
    }
  [self refreshStatus];
  [self refreshControls];
}

- (void) focusFilter: (id)sender
{
  if (sourceMode) [self setSourceMode: NO];
  [window makeFirstResponder: search];
}

- (void) controlTextDidChange: (NSNotification *)n
{
  if ([n object] == search) [self filterChanged: search];
}

- (void) filterChanged: (id)sender
{
  NSString *q = [[search stringValue] stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
  if ([q isEqual: filterText]) return;
  filterText = q;
  if (sourceMode && [q length]) [self setSourceMode: NO];
  [self reloadOutline];
}

/* ---------- source view ---------- */

- (void) loadSourceText
{
  loadingText = YES;
  [srcTimer invalidate];
  srcTimer = nil;
  srcError = nil;
  if (_format == PEFormatBinary)
    {
      [textView setEditable: NO];
      [textView setString: [NSString stringWithFormat:
        @"A binary property list isn't text.\n\n"
        @"Plist Editor saves this document as bytes (bplist00). Edit it in the Outline, "
        @"or choose XML or OpenStep to edit it as text; the format is only applied when you save.\n"]];
    }
  else
    {
      [textView setEditable: YES];
      [textView setString: [PEPlistText textForNode: _root format: _format]];
    }
  [self clearSourceHighlight];
  loadingText = NO;
  [self refreshSourceBar];
}

- (void) clearSourceHighlight
{
  NSTextStorage *ts = [textView textStorage];
  NSRange all = NSMakeRange(0, [ts length]);
  [ts beginEditing];
  [ts removeAttribute: NSBackgroundColorAttributeName range: all];
  [ts addAttribute: NSForegroundColorAttributeName value: [NSColor textColor] range: all];
  [ts addAttribute: NSFontAttributeName value: mono range: all];
  [ts endEditing];
}

- (void) highlightLine: (NSInteger)line
{
  if (line <= 0) return;
  NSString *s = [textView string];
  NSUInteger start = 0, n = 1, len = [s length];
  while (n < (NSUInteger)line && start < len)
    {
      NSRange r = [s rangeOfString: @"\n" options: 0 range: NSMakeRange(start, len - start)];
      if (r.location == NSNotFound) { start = len; break; }
      start = NSMaxRange(r);
      n++;
    }
  if (start >= len) return;
  NSRange lr = [s lineRangeForRange: NSMakeRange(start, 0)];
  NSTextStorage *ts = [textView textStorage];
  [ts addAttribute: NSBackgroundColorAttributeName
             value: [NSColor colorWithCalibratedRed: 0.94 green: 0.28 blue: 0.34 alpha: 0.30]
             range: lr];
}

- (void) refreshSourceBar
{
  if (sourceBar == nil) return;
  if (srcError)
    {
      sourceBar.fillColor = [NSColor colorWithCalibratedRed: 0.70 green: 0.16 blue: 0.22 alpha: 1];
      [sourceBarLabel setTextColor: [NSColor whiteColor]];
      [sourceBarLabel setStringValue: [NSString stringWithFormat: @"%@%@ The outline keeps the last valid version.",
        srcErrorLine ? [NSString stringWithFormat: @"Line %ld: ", (long)srcErrorLine] : @"", srcError]];
    }
  else
    {
      sourceBar.fillColor = nil;
      [sourceBarLabel setTextColor: [NSColor controlTextColor]];
      if (_format == PEFormatBinary)
        [sourceBarLabel setStringValue: @"Binary · read-only here"];
      else
        [sourceBarLabel setStringValue: [NSString stringWithFormat: @"%@ · valid · edits here update the outline",
          _format == PEFormatOpenStep ? @"OpenStep text, GNUstep's format" : @"XML"]];
    }
  [sourceBar setNeedsDisplay: YES];
}

- (void) textDidChange: (NSNotification *)n
{
  if (loadingText || [n object] != textView) return;
  [srcTimer invalidate];
  srcTimer = [NSTimer scheduledTimerWithTimeInterval: 0.35 target: self
                                            selector: @selector(checkSource:) userInfo: nil repeats: NO];
}

- (void) textDidEndEditing: (NSNotification *)n
{
  if ([n object] == textView) srcBurst = NO;
}

- (void) checkSource: (NSTimer *)t
{
  srcTimer = nil;
  if (!sourceMode || _format == PEFormatBinary) return;
  NSString *msg = nil;
  NSInteger line = 0;
  PENode *n = [PEPlistText nodeFromText: [textView string] format: _format error: &msg line: &line];
  [self clearSourceHighlight];
  if (n == nil)
    {
      srcError = msg ? msg : @"The text can't be read.";
      srcErrorLine = line;
      [self highlightLine: line];
    }
  else
    {
      srcError = nil;
      srcErrorLine = 0;
      NSString *now = [PEPlistText textForNode: _root format: _format];
      NSString *then = [PEPlistText textForNode: n format: _format];
      if (![now isEqual: then])
        {
          if (!srcBurst)
            {
              [self pushUndo: @"Edit Source"];
              srcBurst = YES;
            }
          n.expanded = YES;
          _root = n;
          selected = [n.children count] ? n.children[0] : n;
          [self reloadOutline];
        }
    }
  message = @"";
  [self refreshSourceBar];
  [self refreshStatus];
  [self refreshControls];
}

/* ---------- inspector, status and controls ---------- */

static NSString *shQuote(NSString *s)
{
  static NSCharacterSet *bad = nil;
  if (bad == nil)
    bad = [[NSCharacterSet characterSetWithCharactersInString:
      @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./:-"] invertedSet];
  if ([s length] && [s rangeOfCharacterFromSet: bad].location == NSNotFound) return s;
  return [NSString stringWithFormat: @"'%@'", [s stringByReplacingOccurrencesOfString: @"'" withString: @"'\\''"]];
}

- (NSString *) domainName
{
  NSString *path = [self fileName];
  if (path == nil) return @"Untitled";
  NSString *name = [path lastPathComponent];
  if ([[name pathExtension] isEqual: @"plist"]) name = [name stringByDeletingPathExtension];
  return name;
}

/* Amber that reads on both the light and the dark window colour. */
static NSColor *warningTextColor(void)
{
  NSColor *bg = [[NSColor windowBackgroundColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  CGFloat lum = bg ? 0.3 * [bg redComponent] + 0.59 * [bg greenComponent] + 0.11 * [bg blueComponent] : 0;
  if (lum > 0.5)
    return [NSColor colorWithCalibratedRed: 0.62 green: 0.36 blue: 0.0 alpha: 1];
  return [NSColor colorWithCalibratedRed: 0.95 green: 0.66 blue: 0.22 alpha: 1];
}

- (void) refreshInspector
{
  if (inspector == nil) return;
  PENode *n = selected;
  [fixButton setHidden: YES];
  [issueLabel setStringValue: @""];
  [cmdPrefix setHidden: YES];
  [cmdField setHidden: YES];
  [copyButton setHidden: YES];
  fixKind = nil;
  if (n == nil)
    {
      [pathLabel setStringValue: @""];
      [descLabel setTextColor: [NSColor disabledControlTextColor]];
      [descLabel setStringValue: @"Nothing selected."];
      [inspector setNeedsDisplay: YES];
      return;
    }
  NSMutableArray *parts = [NSMutableArray array];
  for (PENode *p = n; p != nil; p = p.parent)
    {
      NSString *name;
      if (p.parent == nil) name = [self domainName];
      else if (p.parent.type == PETypeArray) name = [NSString stringWithFormat: @"Item %lu", (unsigned long)[p indexInParent]];
      else name = p.key;
      [parts insertObject: name atIndex: 0];
    }
  [pathLabel setStringValue: [NSString stringWithFormat: @"%@ · %@",
    [parts componentsJoinedByString: @" › "], [PENode nameForType: n.type]]];

  NSString *desc = [PEKeyInfo descriptionForNode: n];
  if (desc)
    {
      [descLabel setTextColor: [NSColor controlTextColor]];
      [descLabel setStringValue: desc];
    }
  else
    {
      [descLabel setTextColor: [NSColor disabledControlTextColor]];
      [descLabel setStringValue: n.parent == nil ? @"The top of the property list." : @"No description for this key."];
    }

  NSArray *issues = [PEKeyInfo issuesForNode: n];
  PEIssue *shown = nil;
  for (PEIssue *x in issues) if (!x.info) { shown = x; break; }
  if (shown == nil && [issues count]) shown = issues[0];
  if (shown)
    {
      if (shown.info)
        {
          [issueLabel setTextColor: [NSColor controlTextColor]];
          [issueLabel setStringValue: shown.text];
        }
      else
        {
          [issueLabel setTextColor: warningTextColor()];
          [issueLabel setStringValue: [NSString stringWithFormat: @"⚠ %@", shown.text]];
        }
      if (shown.fix)
        {
          fixKind = shown.fix;
          [fixButton setTitle: shown.label];
          [fixButton setHidden: NO];
        }
    }

  if (n.parent && n.parent == _root && _root.type == PETypeDict && ![n isContainer])
    {
      NSString *flag = @"-string", *val = [n displayValue];
      switch (n.type)
        {
          case PETypeNumber: flag = [PENode isIntegralNumber: n.value] ? @"-int" : @"-float"; break;
          case PETypeBool: flag = @"-bool"; break;
          case PETypeDate: flag = @"-date"; break;
          case PETypeData: flag = @"-data"; val = [PENode hexStringForData: n.value grouped: NO]; break;
          default: break;
        }
      [cmdField setStringValue: [NSString stringWithFormat: @"defaults write %@ %@ %@ %@",
        shQuote([self domainName]), shQuote(n.key), flag, shQuote(val)]];
      [cmdPrefix setHidden: NO];
      [cmdField setHidden: NO];
      [copyButton setHidden: NO];
    }
  [inspector setNeedsDisplay: YES];
}

- (void) refreshStatus
{
  if (statusBar == nil) return;
  NSString *left = message;
  if ([left length] == 0)
    {
      if ([self isDocumentEdited]) left = [@"Edited" stringByAppendingString: PE_UNDO_HINT];
      else if ([self fileName]) left = @"Saved";
      else left = @"New document";
    }
  [statusLeft setStringValue: left];
  NSString *state;
  if (srcError)
    {
      state = @"✕ Source has an error";
      [statusRight setTextColor: [NSColor colorWithCalibratedRed: 0.93 green: 0.33 blue: 0.38 alpha: 1]];
    }
  else
    {
      state = @"✓ Valid";
      [statusRight setTextColor: [NSColor controlTextColor]];
    }
  [statusRight setStringValue: [NSString stringWithFormat: @"%@ · %lu items · %@",
    state, (unsigned long)[_root countDescendants], [PEPlistText nameForFormat: _format]]];
  [statusBar setNeedsDisplay: YES];
}

- (void) refreshControls
{
  if (toolbar == nil) return;
  PENode *n = selected;
  BOOL outlineMode = !sourceMode;
  [bAdd setEnabled: outlineMode];
  [bChild setEnabled: outlineMode && (n == nil || [n isContainer])];
  [bDel setEnabled: outlineMode && n && n.parent];
  [bDup setEnabled: outlineMode && n && n.parent];
  [bSort setEnabled: outlineMode && [self sortTarget] != nil];
  [bUndo setEnabled: [[self undoManager] canUndo]];
  [bRedo setEnabled: [[self undoManager] canRedo]];
  [viewSeg setSelectedSegment: sourceMode ? 1 : 0];
  [formatSeg setSelectedSegment: _format];
  [viewSeg setNeedsDisplay: YES];
  [formatSeg setNeedsDisplay: YES];
}

- (BOOL) validateMenuItem: (NSMenuItem *)item
{
  SEL a = [item action];
  PENode *n = selected;
  if (a == @selector(undo:))
    {
      [item setTitle: [[self undoManager] undoMenuItemTitle]];
      return [[self undoManager] canUndo];
    }
  if (a == @selector(redo:))
    {
      [item setTitle: [[self undoManager] redoMenuItemTitle]];
      return [[self undoManager] canRedo];
    }
  if (a == @selector(typeChosen:) || a == @selector(boolChosen:)) return YES;
  if (a == @selector(addItem:)) return !sourceMode;
  if (a == @selector(addChild:)) return !sourceMode && (n == nil || [n isContainer]);
  if (a == @selector(deleteItem:) || a == @selector(duplicateItem:)) return !sourceMode && n && n.parent;
  if (a == @selector(sortKeys:)) return !sourceMode && [self sortTarget] != nil;
  if (a == @selector(showOutline:)) { [item setState: sourceMode ? NSOffState : NSOnState]; return YES; }
  if (a == @selector(showSource:)) { [item setState: sourceMode ? NSOnState : NSOffState]; return YES; }
  return [super validateMenuItem: item];
}

@end
