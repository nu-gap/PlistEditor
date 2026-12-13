/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import "PEViews.h"

static NSColor *rgb(int hex)
{
  return [NSColor colorWithCalibratedRed: ((hex >> 16) & 0xff) / 255.0
                                   green: ((hex >> 8) & 0xff) / 255.0
                                    blue: (hex & 0xff) / 255.0
                                   alpha: 1.0];
}

NSColor *PEColorForType(PEType t)
{
  switch (t)
    {
      case PETypeDict: return rgb(0xc792ea);
      case PETypeArray: return rgb(0x82aaff);
      case PETypeString: return rgb(0xc3e88d);
      case PETypeNumber: return rgb(0xf78c6c);
      case PETypeBool: return rgb(0xffcb6b);
      case PETypeDate: return rgb(0x89ddff);
      case PETypeData: return rgb(0xf07178);
    }
  return [NSColor grayColor];
}

@implementation PEBarView

- (BOOL) isFlipped
{
  return YES;
}

- (void) drawRect: (NSRect)r
{
  NSRect b = [self bounds];
  [(_fillColor ? _fillColor : [NSColor windowBackgroundColor]) set];
  NSRectFill(r);
  [[NSColor gridColor] set];
  if (_lineAtTop)
    NSRectFill(NSMakeRect(0, 0, b.size.width, 1));
  if (_lineAtBottom)
    NSRectFill(NSMakeRect(0, b.size.height - 1, b.size.width, 1));
}

@end

@implementation PETypeCell

- (void) drawInteriorWithFrame: (NSRect)frame inView: (NSView *)view
{
  CGFloat h = 9;
  NSRect sw = NSMakeRect(NSMinX(frame) + 4, NSMidY(frame) - h / 2, h, h);
  if (![view isFlipped]) sw.origin.y = NSMidY(frame) - h / 2;
  [PEColorForType(_peType) set];
  [[NSBezierPath bezierPathWithRect: sw] fill];
  [[NSColor colorWithCalibratedWhite: 0 alpha: 0.35] set];
  [NSBezierPath strokeRect: NSInsetRect(sw, 0.5, 0.5)];

  NSRect text = frame;
  text.origin.x += h + 8;
  text.size.width -= h + 8 + (_showsArrow ? 14 : 0);
  [super drawInteriorWithFrame: text inView: view];

  if (_showsArrow)
    {
      CGFloat x = NSMaxX(frame) - 12, y = NSMidY(frame);
      CGFloat d = [view isFlipped] ? 1 : -1;
      NSBezierPath *p = [NSBezierPath bezierPath];
      [p moveToPoint: NSMakePoint(x, y - 1.5 * d)];
      [p lineToPoint: NSMakePoint(x + 7, y - 1.5 * d)];
      [p lineToPoint: NSMakePoint(x + 3.5, y + 2.5 * d)];
      [p closePath];
      [[self textColor] ? [[self textColor] colorWithAlphaComponent: 0.6] : [NSColor disabledControlTextColor] set];
      [p fill];
    }
}

@end

@implementation PEKeyCell

- (void) drawInteriorWithFrame: (NSRect)frame inView: (NSView *)view
{
  [super drawInteriorWithFrame: frame inView: view];
  if (!_warning) return;
  NSSize s = [[self attributedStringValue] size];
  CGFloat x = NSMinX(frame) + s.width + 10, y = NSMidY(frame);
  if (x + 12 > NSMaxX(frame)) x = NSMaxX(frame) - 12;
  CGFloat d = [view isFlipped] ? 1 : -1;
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint: NSMakePoint(x, y + 5 * d)];
  [p lineToPoint: NSMakePoint(x + 11, y + 5 * d)];
  [p lineToPoint: NSMakePoint(x + 5.5, y - 5 * d)];
  [p closePath];
  [[NSColor colorWithCalibratedRed: 0.96 green: 0.70 blue: 0.27 alpha: 1] set];
  [p fill];
  NSRect bar = NSMakeRect(x + 5, y - 2 * d - (d < 0 ? 4 : 0), 1, 4);
  NSRect dot = NSMakeRect(x + 5, y + 3 * d - (d < 0 ? 1 : 0), 1, 1);
  [[NSColor blackColor] set];
  NSRectFill(bar);
  NSRectFill(dot);
}

@end

@implementation PEOutlineView
{
  NSUndoManager *editorUndo;
}

/* The field editor clears its undo manager whenever editing ends; give it
 * its own so the document's history survives. */
- (NSUndoManager *) undoManagerForTextView: (NSTextView *)tv
{
  if (editorUndo == nil) editorUndo = [[NSUndoManager alloc] init];
  return editorUndo;
}

- (void) editColumn: (NSInteger)column row: (NSInteger)row withEvent: (NSEvent *)e select: (BOOL)sel
{
  [super editColumn: column row: row withEvent: e select: sel];
  NSText *ed = [self currentEditor];
  if (ed)
    {
      [ed setDrawsBackground: YES];
      [ed setBackgroundColor: [NSColor textBackgroundColor]];
      [ed setTextColor: [NSColor textColor]];
      if ([ed respondsToSelector: @selector(setInsertionPointColor:)])
        [(NSTextView *)ed setInsertionPointColor: [NSColor textColor]];
      [self setNeedsDisplay: YES];
    }
}

/* Return ends editing instead of moving on to the next row. */
- (void) textDidEndEditing: (NSNotification *)n
{
  NSInteger move = [[[n userInfo] objectForKey: @"NSTextMovement"] integerValue];
  if (move == NSReturnTextMovement)
    {
      NSDictionary *info = [NSDictionary dictionaryWithObject: [NSNumber numberWithInteger: NSIllegalTextMovement]
                                                       forKey: @"NSTextMovement"];
      n = [NSNotification notificationWithName: [n name] object: [n object] userInfo: info];
      [super textDidEndEditing: n];
      [[self window] makeFirstResponder: self];
      return;
    }
  [super textDidEndEditing: n];
}

- (void) keyDown: (NSEvent *)e
{
  NSString *chars = [e charactersIgnoringModifiers];
  unichar c = [chars length] ? [chars characterAtIndex: 0] : 0;
  NSUInteger mods = [e modifierFlags];
  NSInteger row = [self selectedRow];
  id item = row >= 0 ? [self itemAtRow: row] : nil;

  if (c == '\r' || c == 3 || c == '\n')
    {
      if (mods & NSAlternateKeyMask) [_keyTarget outlineEditKey: self];
      else [_keyTarget outlineEditValue: self];
      return;
    }
  if (c == 0x7f || c == 8 || c == NSDeleteFunctionKey)
    {
      [_keyTarget deleteItem: self];
      return;
    }
  if (c == ' ')
    {
      [_keyTarget outlineToggleBool: self];
      return;
    }
  if (item && c == NSRightArrowFunctionKey)
    {
      if ([self isExpandable: item])
        {
          if (![self isItemExpanded: item]) [self expandItem: item];
          else if ([self numberOfChildrenOfItemForKeys: item] > 0)
            {
              [self selectRow: row + 1 byExtendingSelection: NO];
              [self scrollRowToVisible: row + 1];
            }
        }
      return;
    }
  if (item && c == NSLeftArrowFunctionKey)
    {
      if ([self isExpandable: item] && [self isItemExpanded: item])
        [self collapseItem: item];
      else
        {
          id parent = [self parentForItem: item];
          NSInteger pr = parent ? [self rowForItem: parent] : -1;
          if (pr >= 0)
            {
              [self selectRow: pr byExtendingSelection: NO];
              [self scrollRowToVisible: pr];
            }
        }
      return;
    }
  [super keyDown: e];
}

- (NSInteger) numberOfChildrenOfItemForKeys: (id)item
{
  return [[self dataSource] outlineView: self numberOfChildrenOfItem: item];
}

- (BOOL) performKeyEquivalent: (NSEvent *)e
{
  if (([e modifierFlags] & NSCommandKeyMask)
      && [[e charactersIgnoringModifiers] isEqual: @"="]
      && [[self window] firstResponder] == self)
    {
      [_keyTarget addItem: self];
      return YES;
    }
  return [super performKeyEquivalent: e];
}

@end
