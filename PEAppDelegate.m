/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import "PEAppDelegate.h"
#import "PEDocument.h"

@implementation PEAppDelegate
{
  NSPanel *domainPanel;
  NSTableView *domainTable;
  NSMutableArray *domains;   /* dictionaries: name, path, where */
}

static NSMenuItem *addItem(NSMenu *m, NSString *title, SEL a, NSString *key)
{
  return (NSMenuItem *)[m addItemWithTitle: title action: a keyEquivalent: key ? key : @""];
}

static NSMenu *submenu(NSMenu *main, NSString *title)
{
  NSMenuItem *it = (NSMenuItem *)[main addItemWithTitle: title action: NULL keyEquivalent: @""];
  NSMenu *m = [[NSMenu alloc] initWithTitle: title];
  [main setSubmenu: m forItem: it];
  return m;
}

- (void) buildMenus
{
  NSMenu *main = [[NSMenu alloc] initWithTitle: @"Plist Editor"];
  NSMenu *m;

  m = submenu(main, @"Info");
  addItem(m, @"About Plist Editor", @selector(orderFrontStandardInfoPanel:), nil);

  m = submenu(main, @"File");
  addItem(m, @"New", @selector(newDocument:), @"n");
  addItem(m, @"Open…", @selector(openDocument:), @"o");
  NSMenuItem *dd = addItem(m, @"Open Defaults Domain…", @selector(openDefaultsDomain:), @"O");
  [dd setTarget: self];
  [m addItem: [NSMenuItem separatorItem]];
  addItem(m, @"Close", @selector(performClose:), @"w");
  addItem(m, @"Save", @selector(saveDocument:), @"s");
  addItem(m, @"Save As…", @selector(saveDocumentAs:), @"S");
  addItem(m, @"Revert to Saved", @selector(revertDocumentToSaved:), nil);

  m = submenu(main, @"Edit");
  addItem(m, @"Undo", @selector(undo:), @"z");
  addItem(m, @"Redo", @selector(redo:), @"Z");
  [m addItem: [NSMenuItem separatorItem]];
  addItem(m, @"Cut", @selector(cut:), @"x");
  addItem(m, @"Copy", @selector(copy:), @"c");
  addItem(m, @"Paste", @selector(paste:), @"v");
  addItem(m, @"Select All", @selector(selectAll:), @"a");
  [m addItem: [NSMenuItem separatorItem]];
  addItem(m, @"Add Item", @selector(addItem:), @"+");
  addItem(m, @"Add Child", @selector(addChild:), nil);
  addItem(m, @"Delete Item", @selector(deleteItem:), @"-");
  addItem(m, @"Duplicate", @selector(duplicateItem:), @"d");
  addItem(m, @"Sort Keys", @selector(sortKeys:), nil);
  [m addItem: [NSMenuItem separatorItem]];
  addItem(m, @"Filter", @selector(focusFilter:), @"f");

  m = submenu(main, @"View");
  addItem(m, @"Outline", @selector(showOutline:), @"1");
  addItem(m, @"Source", @selector(showSource:), @"2");

  m = submenu(main, @"Windows");
  addItem(m, @"Arrange in Front", @selector(arrangeInFront:), nil);
  addItem(m, @"Miniaturize Window", @selector(performMiniaturize:), @"m");
  addItem(m, @"Close Window", @selector(performClose:), nil);
  [NSApp setWindowsMenu: m];

  m = submenu(main, @"Services");
  [NSApp setServicesMenu: m];

  addItem(main, @"Hide", @selector(hide:), @"h");
  addItem(main, @"Quit", @selector(terminate:), @"q");

  [NSApp setMainMenu: main];
}

- (void) applicationWillFinishLaunching: (NSNotification *)n
{
  [self buildMenus];
  [[NSDistributedNotificationCenter defaultCenter]
    addObserver: self selector: @selector(desktopSettingsChanged:)
           name: @"org.nextbsd.DesktopSettingsChanged" object: nil];
  [[NSNotificationCenter defaultCenter]
    addObserver: self selector: @selector(desktopSettingsChanged:)
           name: NSSystemColorsDidChangeNotification object: nil];
}

- (NSArray *) fileArguments
{
  NSMutableArray *files = [NSMutableArray array];
  NSArray *args = [[NSProcessInfo processInfo] arguments];
  BOOL skipNext = NO;
  for (NSUInteger i = 1; i < [args count]; i++)
    {
      NSString *a = args[i];
      if (skipNext) { skipNext = NO; continue; }
      if ([a hasPrefix: @"-"]) { skipNext = YES; continue; }
      BOOL dir = NO;
      if ([[NSFileManager defaultManager] fileExistsAtPath: a isDirectory: &dir] && !dir)
        [files addObject: a];
    }
  return files;
}

- (void) openPath: (NSString *)path
{
  NSError *e = nil;
  NSURL *url = [NSURL fileURLWithPath: [path stringByStandardizingPath]];
  id doc = [[NSDocumentController sharedDocumentController]
             openDocumentWithContentsOfURL: url display: YES error: &e];
  if (doc == nil && e)
    NSRunAlertPanel(@"Can't open the file", @"%@", @"OK", nil, nil, [e localizedDescription]);
}

- (void) applicationDidFinishLaunching: (NSNotification *)n
{
  for (NSString *f in [self fileArguments])
    [self openPath: f];
}

- (BOOL) applicationShouldOpenUntitledFile: (NSApplication *)app
{
  return [[self fileArguments] count] == 0;
}

- (BOOL) application: (NSApplication *)app openFile: (NSString *)path
{
  [self openPath: path];
  return YES;
}

- (void) desktopSettingsChanged: (NSNotification *)n
{
  for (id doc in [[NSDocumentController sharedDocumentController] documents])
    if ([doc respondsToSelector: @selector(appearanceChanged)])
      [doc appearanceChanged];
  [domainTable setNeedsDisplay: YES];
}

/* ---------- File > Open Defaults Domain ---------- */

- (void) collectDomains
{
  domains = [NSMutableArray array];
  NSFileManager *fm = [NSFileManager defaultManager];
  NSArray *places = [NSArray arrayWithObjects:
    [NSArray arrayWithObjects: [NSHomeDirectory() stringByAppendingPathComponent: @"Library/Preferences"], @"This user", nil],
    [NSArray arrayWithObjects: @"/Library/Preferences", @"/Library/Preferences", nil],
    [NSArray arrayWithObjects: @"/System/Library/Preferences", @"/System/Library/Preferences", nil],
    nil];
  for (NSArray *place in places)
    {
      NSString *dir = place[0];
      NSArray *files = [[fm directoryContentsAtPath: dir] sortedArrayUsingSelector: @selector(caseInsensitiveCompare:)];
      NSMutableArray *found = [NSMutableArray array];
      for (NSString *f in files)
        if ([[f pathExtension] isEqual: @"plist"] && ![f hasPrefix: @"."])
          [found addObject: f];
      /* NSGlobalDomain first, as `defaults domains` lists it */
      if ([found containsObject: @"NSGlobalDomain.plist"])
        {
          [found removeObject: @"NSGlobalDomain.plist"];
          [found insertObject: @"NSGlobalDomain.plist" atIndex: 0];
        }
      for (NSString *f in found)
        [domains addObject: [NSDictionary dictionaryWithObjectsAndKeys:
          [f stringByDeletingPathExtension], @"name",
          [dir stringByAppendingPathComponent: f], @"path",
          place[1], @"where", nil]];
    }
}

- (NSInteger) numberOfRowsInTableView: (NSTableView *)t
{
  return [domains count];
}

- (id) tableView: (NSTableView *)t objectValueForTableColumn: (NSTableColumn *)c row: (NSInteger)r
{
  return [domains[r] objectForKey: [c identifier]];
}

- (void) openDefaultsDomain: (id)sender
{
  [self collectDomains];
  if (domainPanel == nil)
    {
      domainPanel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, 520, 380)
                                               styleMask: NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask
                                                 backing: NSBackingStoreBuffered defer: NO];
      [domainPanel setTitle: @"Defaults Domains"];
      [domainPanel setReleasedWhenClosed: NO];
      NSView *cv = [domainPanel contentView];
      NSScrollView *sv = [[NSScrollView alloc] initWithFrame: NSMakeRect(12, 52, 496, 316)];
      [sv setHasVerticalScroller: YES];
      [sv setBorderType: NSBezelBorder];
      [sv setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
      domainTable = [[NSTableView alloc] initWithFrame: NSMakeRect(0, 0, 480, 316)];
      NSTableColumn *nc = [[NSTableColumn alloc] initWithIdentifier: @"name"];
      [[nc headerCell] setStringValue: @"Domain"];
      [nc setWidth: 300];
      [[nc dataCell] setFont: [NSFont userFixedPitchFontOfSize: 12]];
      [nc setEditable: NO];
      NSTableColumn *wc = [[NSTableColumn alloc] initWithIdentifier: @"where"];
      [[wc headerCell] setStringValue: @"Where"];
      [wc setWidth: 170];
      [wc setEditable: NO];
      [domainTable addTableColumn: nc];
      [domainTable addTableColumn: wc];
      [domainTable setDataSource: (id)self];
      [domainTable setTarget: self];
      [domainTable setDoubleAction: @selector(openChosenDomain:)];
      [domainTable setAllowsEmptySelection: NO];
      [sv setDocumentView: domainTable];
      [cv addSubview: sv];
      NSButton *open = [[NSButton alloc] initWithFrame: NSMakeRect(420, 12, 88, 26)];
      [open setTitle: @"Open"];
      [open setBezelStyle: NSRoundedBezelStyle];
      [open setKeyEquivalent: @"\r"];
      [open setTarget: self];
      [open setAction: @selector(openChosenDomain:)];
      [open setAutoresizingMask: NSViewMinXMargin | NSViewMaxYMargin];
      [cv addSubview: open];
      NSButton *cancel = [[NSButton alloc] initWithFrame: NSMakeRect(324, 12, 88, 26)];
      [cancel setTitle: @"Cancel"];
      [cancel setBezelStyle: NSRoundedBezelStyle];
      [cancel setKeyEquivalent: @"\e"];
      [cancel setTarget: domainPanel];
      [cancel setAction: @selector(orderOut:)];
      [cancel setAutoresizingMask: NSViewMinXMargin | NSViewMaxYMargin];
      [cv addSubview: cancel];
      [domainPanel center];
    }
  [domainTable reloadData];
  if ([domains count]) [domainTable selectRow: 0 byExtendingSelection: NO];
  [domainPanel makeKeyAndOrderFront: self];
}

/* Names of running processes, from ps(1). */
- (NSSet *) runningProcessNames
{
  NSTask *t = [[NSTask alloc] init];
  NSPipe *p = [NSPipe pipe];
  [t setLaunchPath: @"/bin/ps"];
  [t setArguments: [NSArray arrayWithObjects: @"-axo", @"comm=", nil]];
  [t setStandardOutput: p];
  [t setStandardError: [NSFileHandle fileHandleWithNullDevice]];
  NSMutableSet *names = [NSMutableSet set];
  NS_DURING
    {
      [t launch];
      NSData *d = [[p fileHandleForReading] readDataToEndOfFile];
      [t waitUntilExit];
      NSString *s = [[NSString alloc] initWithData: d encoding: NSUTF8StringEncoding];
      for (NSString *line in [s componentsSeparatedByString: @"\n"])
        {
          NSString *x = [line stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
          if ([x length]) [names addObject: [[x lastPathComponent] lowercaseString]];
        }
    }
  NS_HANDLER
  NS_ENDHANDLER
  return names;
}

- (void) openChosenDomain: (id)sender
{
  NSInteger r = [domainTable selectedRow];
  if (r < 0 || r >= (NSInteger)[domains count]) return;
  NSDictionary *d = domains[r];
  NSString *name = d[@"name"];
  NSString *app = [[name componentsSeparatedByString: @"."] lastObject];
  if (![name isEqual: @"NSGlobalDomain"] && [app length]
      && [[self runningProcessNames] containsObject: [app lowercaseString]])
    {
      NSInteger choice = NSRunAlertPanel(
        [NSString stringWithFormat: @"%@ is running", app],
        @"It may write over your changes to %@ when it quits.",
        @"Edit Anyway", @"Cancel", nil, name);
      if (choice != NSAlertDefaultReturn) return;
    }
  [domainPanel orderOut: self];
  [self openPath: d[@"path"]];
}

@end
