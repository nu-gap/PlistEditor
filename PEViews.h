/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import <AppKit/AppKit.h>
#import "PENode.h"

NSColor *PEColorForType(PEType t);

/* A strip such as the toolbar, inspector or status bar: flipped, filled
 * with the window colour, with a hairline along one edge. */
@interface PEBarView : NSView
@property (nonatomic, strong) NSColor *fillColor;
@property (nonatomic) BOOL lineAtTop;
@property (nonatomic) BOOL lineAtBottom;
@end

/* The Type column: a colour swatch, the type's name and a pop-up mark. */
@interface PETypeCell : NSTextFieldCell
@property (nonatomic) PEType peType;
@property (nonatomic) BOOL showsArrow;
@end

/* The Key column: draws a small warning mark after keys with a hint. */
@interface PEKeyCell : NSTextFieldCell
@property (nonatomic) BOOL warning;
@end

@protocol PEOutlineKeys
- (void) outlineEditValue: (id)sender;
- (void) outlineEditKey: (id)sender;
- (void) deleteItem: (id)sender;
- (void) addItem: (id)sender;
- (void) outlineToggleBool: (id)sender;
@end

/* Return edits, Delete deletes, arrows open and close containers. */
@interface PEOutlineView : NSOutlineView
@property (nonatomic, weak) id<PEOutlineKeys> keyTarget;
@end
