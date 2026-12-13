/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import <Foundation/Foundation.h>
#import "PENode.h"

/* A problem or a note about one row, shown in the inspector. */
@interface PEIssue : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *fix;     /* "bool", "dedupe" or nil */
@property (nonatomic, copy) NSString *label;   /* the fix button's title */
@property (nonatomic) BOOL info;               /* a note, not a warning */
@end

@interface PEKeyInfo : NSObject
/* The short description of a known key, or nil. */
+ (NSString *) descriptionForNode: (PENode *)n;
+ (NSArray *) issuesForNode: (PENode *)n;
+ (BOOL) nodeHasWarning: (PENode *)n;
/* Applies a fix; returns the status message. */
+ (NSString *) applyFix: (NSString *)fix toNode: (PENode *)n;
@end
