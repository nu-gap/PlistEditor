/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import <Foundation/Foundation.h>
#import "PENode.h"

typedef enum {
  PEFormatXML = 0,
  PEFormatBinary = 1,
  PEFormatOpenStep = 2
} PEFormat;

/* Reading and writing the three formats.  Files are read with
 * NSPropertyListSerialization; XML and OpenStep text is also read by
 * order-keeping parsers so dictionaries stay in the file's order.
 * Everything written is read back by NSPropertyListSerialization and
 * compared before it is accepted. */
@interface PEPlistText : NSObject

+ (NSString *) nameForFormat: (PEFormat)f;
+ (NSString *) xmlStringForNode: (PENode *)root;
+ (NSString *) openStepStringForNode: (PENode *)root;
+ (NSString *) textForNode: (PENode *)root format: (PEFormat)f;

/* Text typed in the Source view.  On failure returns nil, sets *msg and,
 * when known, *line (1-based, 0 when unknown). */
+ (PENode *) nodeFromText: (NSString *)text format: (PEFormat)f
                    error: (NSString **)msg line: (NSInteger *)line;

/* A file's bytes; *f gets the format it was in. */
+ (PENode *) nodeFromData: (NSData *)data format: (PEFormat *)f error: (NSString **)msg;

/* The bytes to save, or nil and *msg if it can't be read back. */
+ (NSData *) dataForNode: (PENode *)root format: (PEFormat)f error: (NSString **)msg;

@end
