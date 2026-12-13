/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import <Foundation/Foundation.h>

typedef enum {
  PETypeDict = 0,
  PETypeArray,
  PETypeString,
  PETypeNumber,
  PETypeBool,
  PETypeDate,
  PETypeData
} PEType;

#define PETypeCount 7

/* One value in a property list: a row of the outline.  Dictionaries keep
 * their keys in order (the order of the file), which NSDictionary can't. */
@interface PENode : NSObject

@property (nonatomic, copy) NSString *key;
@property (nonatomic) PEType type;
@property (nonatomic, strong) id value;
@property (nonatomic, strong) NSMutableArray *children;
@property (nonatomic, weak) PENode *parent;
@property (nonatomic) BOOL expanded;

+ (instancetype) nodeWithType: (PEType)t value: (id)v key: (NSString *)k;
/* From a Foundation property list; dictionary keys are sorted. */
+ (instancetype) nodeWithPropertyList: (id)pl key: (NSString *)k;

+ (NSString *) nameForType: (PEType)t;
+ (BOOL) isBoolNumber: (id)n;
+ (BOOL) isIntegralNumber: (NSNumber *)n;
+ (NSString *) stringForNumber: (NSNumber *)n exact: (BOOL)exact;
+ (NSString *) isoStringForDate: (NSDate *)d;
+ (NSDate *) dateFromString: (NSString *)s;
+ (NSString *) hexStringForData: (NSData *)d grouped: (BOOL)grouped;
+ (NSData *) dataFromHexString: (NSString *)s;
/* Parses the text typed for a value; nil and *err on failure. */
+ (id) valueFromText: (NSString *)text type: (PEType)t error: (NSString **)err;

- (BOOL) isContainer;
- (id) propertyList;
- (PENode *) deepCopy;
- (NSString *) displayValue;
- (NSUInteger) countDescendants;
- (NSUInteger) indexInParent;
- (NSArray *) indexPath;
- (PENode *) nodeAtIndexPath: (NSArray *)path;

- (void) insertChild: (PENode *)c atIndex: (NSUInteger)i;
- (void) addChild: (PENode *)c;
- (void) removeChildAtIndex: (NSUInteger)i;
- (NSString *) uniqueKeyFrom: (NSString *)base;
- (void) dedupeKeys;
- (void) convertToType: (PEType)t;
- (void) sortKeys;

@end

/* Deep comparison of two Foundation property lists, lenient about the
 * last digits of reals and fractions of a second in dates. */
BOOL PEPropertyListsEqual(id a, id b);
