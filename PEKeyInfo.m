/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import "PEKeyInfo.h"

@implementation PEIssue
@end

static NSDictionary *keyDescriptions(void)
{
  static NSDictionary *d = nil;
  if (d == nil)
    d = [NSDictionary dictionaryWithObjectsAndKeys:
      @"The GNUstep theme every app loads at start, a bundle in Library/Themes. Eau is Gershwin's theme; NextBSD's is NextBSD.", @"GSTheme",
      @"YES: the window manager draws title bars and borders. NO: GNUstep draws them itself.", @"GSBackHandlesWindowDecorations",
      @"1 hides the app icon window GNUstep shows for each running app, for desktops where a Dock shows the apps.", @"GSSuppressAppIcon",
      @"Whether an app draws its own miniwindow when a window is minimized. 0 leaves that to the desktop.", @"GSAppOwnsMiniwindow",
      @"1: opening an app that is already running brings that copy forward instead of starting another.", @"NSUseRunningCopy",
      @"The system font for controls and text, by PostScript name.", @"NSFont",
      @"The system font's size in points.", @"NSFontSize",
      @"YES hides files whose names start with a dot in Open and Save panels.", @"GSFileBrowserHideDotFiles",
      @"When Open and Save panels show file name extensions.", @"GSFilenameExtensionDisplayMode",
      @"File system types left out when GNUstep lists mounted volumes.", @"GSReservedMountNames",
      @"Folders GNUstep watches for removable disks such as CDs and USB drives.", @"GSRemovableMediaPaths",
      @"Folders at the top of the disk that the file viewer doesn't show.", @"hiddendirs",
      @"Open apps and documents with one click instead of two.", @"singleclicklaunch",
      @"Which edge of the screen the Dock is on.", @"dockposition",
      @"The font for new Terminal windows, by PostScript name.", @"TerminalFont",
      @"The font size for new Terminal windows, in points.", @"TerminalFontSize",
      @"Columns in a new Terminal window.", @"WindowWidth",
      @"Rows in a new Terminal window.", @"WindowHeight",
      @"Commands Terminal lets a window close on without asking first.", @"CleanCommands",
      @"YES keeps every line in the scrollback instead of a fixed number.", @"ScrollBackUnlimited",
      nil];
  return d;
}

static BOOL isLeaf(PENode *n) { return ![n isContainer]; }

@implementation PEKeyInfo

+ (NSString *) descriptionForNode: (PENode *)n
{
  NSDictionary *d = keyDescriptions();
  NSString *s = n.key ? [d objectForKey: n.key] : nil;
  if (s) return s;
  PENode *p = n.parent;
  if (p && p.type == PETypeArray && p.key && [d objectForKey: p.key])
    return [NSString stringWithFormat: @"An entry in %@. %@", p.key, [d objectForKey: p.key]];
  return nil;
}

/* The first repeated leaf in an array: indexes of both, or NO. */
static BOOL findDuplicate(PENode *n, NSUInteger *first, NSUInteger *second, NSString **val)
{
  NSMutableDictionary *seen = [NSMutableDictionary dictionary];
  NSUInteger i = 0;
  for (PENode *c in n.children)
    {
      if (isLeaf(c))
        {
          NSString *k = [NSString stringWithFormat: @"%d:%@", (int)c.type, [c displayValue]];
          NSNumber *at = [seen objectForKey: k];
          if (at)
            {
              *first = [at unsignedIntegerValue];
              *second = i;
              *val = [c displayValue];
              return YES;
            }
          [seen setObject: [NSNumber numberWithUnsignedInteger: i] forKey: k];
        }
      i++;
    }
  return NO;
}

+ (NSArray *) issuesForNode: (PENode *)n
{
  NSMutableArray *out = [NSMutableArray array];
  if (n.type == PETypeString && ([n.value isEqual: @"YES"] || [n.value isEqual: @"NO"]))
    {
      PEIssue *x = [[PEIssue alloc] init];
      x.text = [NSString stringWithFormat:
        @"Stored as the text “%@”. Apps read it as %@, but a Boolean makes the type clear.",
        n.value, [n.value isEqual: @"YES"] ? @"true" : @"false"];
      x.fix = @"bool";
      x.label = @"Make Boolean";
      [out addObject: x];
    }
  if (n.type == PETypeArray)
    {
      NSUInteger a, b;
      NSString *v;
      if (findDuplicate(n, &a, &b, &v))
        {
          PEIssue *x = [[PEIssue alloc] init];
          x.text = [NSString stringWithFormat: @"“%@” is listed twice (items %lu and %lu).",
                             v, (unsigned long)a, (unsigned long)b];
          x.fix = @"dedupe";
          x.label = @"Remove Duplicate";
          [out addObject: x];
        }
    }
  if (n.type == PETypeString && n.parent && n.parent.type == PETypeDict
      && [n.key hasPrefix: @"NSWindow Frame "])
    {
      NSArray *parts = [[n.value stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]]
                         componentsSeparatedByCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
      NSMutableArray *p = [NSMutableArray array];
      for (NSString *s in parts) if ([s length]) [p addObject: s];
      if ([p count] >= 4)
        {
          PEIssue *x = [[PEIssue alloc] init];
          x.info = YES;
          x.text = [NSString stringWithFormat: @"Window frame: %@ × %@ at %@, %@%@.",
                             p[2], p[3], p[0], p[1],
                             [p count] >= 8 ? [NSString stringWithFormat: @", saved on a %@ × %@ screen", p[6], p[7]] : @""];
          [out addObject: x];
        }
    }
  return out;
}

+ (BOOL) nodeHasWarning: (PENode *)n
{
  for (PEIssue *x in [self issuesForNode: n])
    if (!x.info) return YES;
  return NO;
}

+ (NSString *) applyFix: (NSString *)fix toNode: (PENode *)n
{
  if ([fix isEqual: @"bool"])
    {
      [n convertToType: PETypeBool];
      return @"Changed to Boolean · ⌘Z to undo";
    }
  if ([fix isEqual: @"dedupe"])
    {
      NSUInteger a, b;
      NSString *v;
      if (findDuplicate(n, &a, &b, &v))
        {
          [n removeChildAtIndex: b];
          return [NSString stringWithFormat: @"Removed the second “%@” · ⌘Z to undo", v];
        }
    }
  return @"";
}

@end
