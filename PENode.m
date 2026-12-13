/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import "PENode.h"
#include <math.h>
#include <stdlib.h>
#include <ctype.h>

static Class boolClass = Nil;

@implementation PENode

+ (void) initialize
{
  if (boolClass == Nil)
    boolClass = [[NSNumber numberWithBool: YES] class];
}

+ (instancetype) nodeWithType: (PEType)t value: (id)v key: (NSString *)k
{
  PENode *n = [[self alloc] init];
  n.type = t;
  n.value = v;
  n.key = k;
  if (t == PETypeDict || t == PETypeArray)
    n.children = [NSMutableArray array];
  return n;
}

+ (instancetype) nodeWithPropertyList: (id)pl key: (NSString *)k
{
  PENode *n;
  if ([pl isKindOfClass: [NSDictionary class]])
    {
      n = [self nodeWithType: PETypeDict value: nil key: k];
      NSArray *keys = [[pl allKeys] sortedArrayUsingSelector: @selector(caseInsensitiveCompare:)];
      for (id key in keys)
        [n addChild: [self nodeWithPropertyList: [pl objectForKey: key]
                                            key: [key description]]];
    }
  else if ([pl isKindOfClass: [NSArray class]])
    {
      n = [self nodeWithType: PETypeArray value: nil key: k];
      for (id item in pl)
        [n addChild: [self nodeWithPropertyList: item key: nil]];
    }
  else if ([pl isKindOfClass: [NSNumber class]])
    n = [self nodeWithType: ([self isBoolNumber: pl] ? PETypeBool : PETypeNumber)
                     value: pl key: k];
  else if ([pl isKindOfClass: [NSDate class]])
    n = [self nodeWithType: PETypeDate value: pl key: k];
  else if ([pl isKindOfClass: [NSData class]])
    n = [self nodeWithType: PETypeData value: pl key: k];
  else
    n = [self nodeWithType: PETypeString value: [pl description] key: k];
  return n;
}

+ (NSString *) nameForType: (PEType)t
{
  switch (t)
    {
      case PETypeDict: return @"Dictionary";
      case PETypeArray: return @"Array";
      case PETypeString: return @"String";
      case PETypeNumber: return @"Number";
      case PETypeBool: return @"Boolean";
      case PETypeDate: return @"Date";
      case PETypeData: return @"Data";
    }
  return @"?";
}

+ (BOOL) isBoolNumber: (id)n
{
  if (![n isKindOfClass: [NSNumber class]]) return NO;
  if ([n isKindOfClass: boolClass]) return YES;
  const char *t = [n objCType];
  return t && (t[0] == 'B');
}

+ (BOOL) isIntegralNumber: (NSNumber *)n
{
  const char *t = [n objCType];
  return !(t && (t[0] == 'f' || t[0] == 'd'));
}

+ (NSString *) stringForNumber: (NSNumber *)n exact: (BOOL)exact
{
  if ([self isIntegralNumber: n])
    return [NSString stringWithFormat: @"%lld", [n longLongValue]];
  double d = [n doubleValue];
  if (isnan(d)) return @"nan";
  if (isinf(d)) return d > 0 ? @"+infinity" : @"-infinity";
  NSString *s = [NSString stringWithFormat: @"%.15g", d];
  if (exact && strtod([s UTF8String], NULL) != d)
    s = [NSString stringWithFormat: @"%.17g", d];
  if ([s rangeOfCharacterFromSet: [NSCharacterSet characterSetWithCharactersInString: @".eEn"]].location == NSNotFound)
    s = [s stringByAppendingString: @".0"];
  return s;
}

+ (NSString *) isoStringForDate: (NSDate *)d
{
  return [d descriptionWithCalendarFormat: @"%Y-%m-%dT%H:%M:%SZ"
                                 timeZone: [NSTimeZone timeZoneForSecondsFromGMT: 0]
                                   locale: nil];
}

+ (NSDate *) dateFromString: (NSString *)s
{
  s = [s stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([s length] == 0) return nil;
  NSCalendarDate *d = nil;
  if ([s hasSuffix: @"Z"])
    {
      NSString *t = [[s substringToIndex: [s length] - 1] stringByAppendingString: @" +0000"];
      d = [NSCalendarDate dateWithString: t calendarFormat: @"%Y-%m-%dT%H:%M:%S %z"];
      if (d == nil)
        d = [NSCalendarDate dateWithString: t calendarFormat: @"%Y-%m-%d %H:%M:%S %z"];
    }
  if (d == nil)
    d = [NSCalendarDate dateWithString: s calendarFormat: @"%Y-%m-%d %H:%M:%S %z"];
  if (d == nil)
    d = [NSCalendarDate dateWithString: s calendarFormat: @"%Y-%m-%dT%H:%M:%S%z"];
  if (d == nil)
    d = [NSCalendarDate dateWithString: [s stringByAppendingString: @" 00:00:00 +0000"]
                        calendarFormat: @"%Y-%m-%d %H:%M:%S %z"];
  if (d == nil) return nil;
  return [NSDate dateWithTimeIntervalSinceReferenceDate: [d timeIntervalSinceReferenceDate]];
}

+ (NSString *) hexStringForData: (NSData *)d grouped: (BOOL)grouped
{
  const unsigned char *b = [d bytes];
  NSUInteger len = [d length];
  NSMutableString *s = [NSMutableString stringWithCapacity: len * 2 + len / 4];
  for (NSUInteger i = 0; i < len; i++)
    {
      if (grouped && i > 0 && i % 4 == 0) [s appendString: @" "];
      [s appendFormat: @"%02x", b[i]];
    }
  return s;
}

+ (NSData *) dataFromHexString: (NSString *)s
{
  NSMutableString *h = [NSMutableString string];
  NSUInteger len = [s length];
  for (NSUInteger i = 0; i < len; i++)
    {
      unichar c = [s characterAtIndex: i];
      if (c == '<' || c == '>' || c == ' ' || c == '\t' || c == '\n' || c == '\r')
        continue;
      if (!isxdigit(c > 127 ? 0 : (int)c)) return nil;
      [h appendFormat: @"%C", c];
    }
  if ([h length] % 2) return nil;
  NSMutableData *d = [NSMutableData dataWithCapacity: [h length] / 2];
  const char *p = [h UTF8String];
  for (NSUInteger i = 0; i + 1 < [h length]; i += 2)
    {
      char buf[3] = { p[i], p[i + 1], 0 };
      unsigned char byte = (unsigned char)strtol(buf, NULL, 16);
      [d appendBytes: &byte length: 1];
    }
  return d;
}

static NSNumber *numberFromText(NSString *text, BOOL lenient)
{
  NSString *t = [text stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([t length] == 0) return nil;
  NSScanner *sc = [NSScanner scannerWithString: t];
  long long ll;
  BOOL looksReal = [t rangeOfCharacterFromSet: [NSCharacterSet characterSetWithCharactersInString: @".eE"]].location != NSNotFound;
  if (!looksReal && [sc scanLongLong: &ll] && [sc isAtEnd])
    return [NSNumber numberWithLongLong: ll];
  sc = [NSScanner scannerWithString: t];
  double d;
  if ([sc scanDouble: &d] && ([sc isAtEnd] || lenient))
    {
      if (lenient && d == floor(d) && fabs(d) < 9e15)
        return [NSNumber numberWithLongLong: (long long)d];
      return [NSNumber numberWithDouble: d];
    }
  return nil;
}

static BOOL truthy(NSString *text)
{
  NSString *t = [[text stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
  return [t isEqual: @"yes"] || [t isEqual: @"true"] || [t isEqual: @"1"] || [t isEqual: @"y"];
}

+ (id) valueFromText: (NSString *)text type: (PEType)t error: (NSString **)err
{
  id v = nil;
  switch (t)
    {
      case PETypeString:
        return [text copy];
      case PETypeNumber:
        v = numberFromText(text, NO);
        if (v == nil && err) *err = @"A Number must be digits, like 13 or 13.5.";
        return v;
      case PETypeBool:
        return [NSNumber numberWithBool: truthy(text)];
      case PETypeDate:
        v = [self dateFromString: text];
        if (v == nil && err) *err = @"Write the date as 2026-12-12T21:30:00Z.";
        return v;
      case PETypeData:
        v = [self dataFromHexString: text];
        if (v == nil && err) *err = @"Data is pairs of hex digits, like <4e 65 78 74>.";
        return v;
      default:
        return nil;
    }
}

- (BOOL) isContainer
{
  return _type == PETypeDict || _type == PETypeArray;
}

- (id) propertyList
{
  switch (_type)
    {
      case PETypeDict:
        {
          NSMutableDictionary *d = [NSMutableDictionary dictionary];
          for (PENode *c in _children)
            [d setObject: [c propertyList] forKey: c.key ? c.key : @""];
          return d;
        }
      case PETypeArray:
        {
          NSMutableArray *a = [NSMutableArray array];
          for (PENode *c in _children)
            [a addObject: [c propertyList]];
          return a;
        }
      case PETypeString: return _value ? _value : @"";
      case PETypeNumber: return _value ? _value : [NSNumber numberWithInt: 0];
      case PETypeBool: return [NSNumber numberWithBool: [_value boolValue]];
      case PETypeDate: return _value ? _value : [NSDate date];
      case PETypeData: return _value ? _value : [NSData data];
    }
  return @"";
}

- (PENode *) deepCopy
{
  PENode *n = [PENode nodeWithType: _type value: _value key: _key];
  n.expanded = _expanded;
  for (PENode *c in _children)
    [n addChild: [c deepCopy]];
  return n;
}

- (NSString *) displayValue
{
  switch (_type)
    {
      case PETypeDict:
      case PETypeArray:
        {
          NSUInteger c = [_children count];
          return [NSString stringWithFormat: @"%lu %@", (unsigned long)c, c == 1 ? @"item" : @"items"];
        }
      case PETypeBool: return [_value boolValue] ? @"YES" : @"NO";
      case PETypeNumber: return [PENode stringForNumber: _value exact: NO];
      case PETypeDate: return [PENode isoStringForDate: _value];
      case PETypeData: return [NSString stringWithFormat: @"<%@>", [PENode hexStringForData: _value grouped: YES]];
      case PETypeString: return _value ? _value : @"";
    }
  return @"";
}

- (NSUInteger) countDescendants
{
  NSUInteger n = 0;
  for (PENode *c in _children)
    n += 1 + [c countDescendants];
  return n;
}

- (NSUInteger) indexInParent
{
  PENode *p = self.parent;
  if (p == nil) return NSNotFound;
  NSUInteger i = 0;
  for (PENode *c in p.children)
    {
      if (c == self) return i;
      i++;
    }
  return NSNotFound;
}

- (NSArray *) indexPath
{
  NSMutableArray *path = [NSMutableArray array];
  PENode *n = self;
  while (n.parent != nil)
    {
      [path insertObject: [NSNumber numberWithUnsignedInteger: [n indexInParent]] atIndex: 0];
      n = n.parent;
    }
  return path;
}

- (PENode *) nodeAtIndexPath: (NSArray *)path
{
  PENode *n = self;
  for (NSNumber *i in path)
    {
      if ([i unsignedIntegerValue] >= [n.children count]) return n;
      n = [n.children objectAtIndex: [i unsignedIntegerValue]];
    }
  return n;
}

- (void) insertChild: (PENode *)c atIndex: (NSUInteger)i
{
  c.parent = self;
  if (_type == PETypeArray) c.key = nil;
  [_children insertObject: c atIndex: MIN(i, [_children count])];
}

- (void) addChild: (PENode *)c
{
  [self insertChild: c atIndex: [_children count]];
}

- (void) removeChildAtIndex: (NSUInteger)i
{
  PENode *c = [_children objectAtIndex: i];
  c.parent = nil;
  [_children removeObjectAtIndex: i];
}

- (NSString *) uniqueKeyFrom: (NSString *)base
{
  NSString *k = base;
  int i = 2;
  for (;;)
    {
      BOOL taken = NO;
      for (PENode *c in _children)
        if ([c.key isEqual: k]) { taken = YES; break; }
      if (!taken) return k;
      k = [NSString stringWithFormat: @"%@ %d", base, i++];
    }
}

- (void) dedupeKeys
{
  NSMutableSet *seen = [NSMutableSet set];
  for (PENode *c in _children)
    {
      NSString *base = [c.key length] ? c.key : @"New item";
      NSString *k = base;
      int i = 2;
      while ([seen containsObject: k])
        k = [NSString stringWithFormat: @"%@ %d", base, i++];
      [seen addObject: k];
      c.key = k;
    }
}

- (void) convertToType: (PEType)t
{
  PEType old = _type;
  if (old == t) return;
  NSString *text = [self isContainer] ? @"" : [self displayValue];
  if (t == PETypeDict || t == PETypeArray)
    {
      NSMutableArray *kids = [self isContainer] ? _children : [NSMutableArray array];
      NSUInteger i = 0;
      for (PENode *c in kids)
        {
          if (t == PETypeDict)
            c.key = (old == PETypeArray) ? [NSString stringWithFormat: @"Item %lu", (unsigned long)i] : c.key;
          else
            c.key = nil;
          i++;
        }
      _children = kids;
      _type = t;
      if (t == PETypeDict) [self dedupeKeys];
      _value = nil;
      _expanded = YES;
      return;
    }
  _children = nil;
  switch (t)
    {
      case PETypeString:
        _value = (old == PETypeBool) ? ([_value boolValue] ? @"YES" : @"NO") : text;
        break;
      case PETypeNumber:
        {
          NSNumber *n = numberFromText(text, YES);
          if (n == nil)
            n = [NSNumber numberWithInt: (old == PETypeBool && [_value boolValue]) ? 1 : 0];
          _value = n;
        }
        break;
      case PETypeBool:
        _value = [NSNumber numberWithBool: truthy(text)];
        break;
      case PETypeDate:
        {
          NSDate *d = [PENode dateFromString: text];
          if (d == nil)
            d = [NSDate dateWithTimeIntervalSinceReferenceDate: floor([NSDate timeIntervalSinceReferenceDate])];
          _value = d;
        }
        break;
      case PETypeData:
        _value = [text dataUsingEncoding: NSUTF8StringEncoding];
        break;
      default:
        break;
    }
  _type = t;
}

static NSInteger compareKeys(id a, id b, void *ctx)
{
  NSString *ka = [(PENode *)a key], *kb = [(PENode *)b key];
  return [ka ? ka : @"" caseInsensitiveCompare: kb ? kb : @""];
}

- (void) sortKeys
{
  [_children sortUsingFunction: compareKeys context: NULL];
}

@end

BOOL PEPropertyListsEqual(id a, id b)
{
  if ([a isKindOfClass: [NSDictionary class]])
    {
      if (![b isKindOfClass: [NSDictionary class]] || [a count] != [b count]) return NO;
      for (id k in a)
        {
          id bv = [b objectForKey: k];
          if (bv == nil || !PEPropertyListsEqual([a objectForKey: k], bv)) return NO;
        }
      return YES;
    }
  if ([a isKindOfClass: [NSArray class]])
    {
      if (![b isKindOfClass: [NSArray class]] || [a count] != [b count]) return NO;
      for (NSUInteger i = 0; i < [a count]; i++)
        if (!PEPropertyListsEqual([a objectAtIndex: i], [b objectAtIndex: i])) return NO;
      return YES;
    }
  if ([a isKindOfClass: [NSDate class]])
    return [b isKindOfClass: [NSDate class]]
      && fabs([a timeIntervalSinceDate: b]) < 1.0;
  if ([a isKindOfClass: [NSNumber class]])
    {
      if (![b isKindOfClass: [NSNumber class]]) return NO;
      if ([PENode isBoolNumber: a] || [PENode isBoolNumber: b])
        return [a boolValue] == [b boolValue];
      double x = [a doubleValue], y = [b doubleValue];
      if (x == y) return YES;
      return fabs(x - y) <= 1e-12 * MAX(fabs(x), fabs(y));
    }
  return [a isEqual: b];
}
