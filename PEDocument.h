/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import <AppKit/AppKit.h>
#import "PENode.h"
#import "PEPlistText.h"
#import "PEViews.h"

@interface PEDocument : NSDocument <PEOutlineKeys>

@property (nonatomic, strong) PENode *root;
@property (nonatomic) PEFormat format;

- (void) addItem: (id)sender;
- (void) addChild: (id)sender;
- (void) deleteItem: (id)sender;
- (void) duplicateItem: (id)sender;
- (void) sortKeys: (id)sender;
- (void) showOutline: (id)sender;
- (void) showSource: (id)sender;
- (void) focusFilter: (id)sender;
- (void) undo: (id)sender;
- (void) redo: (id)sender;
- (void) appearanceChanged;

@end
