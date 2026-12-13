/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import "PEPlistText.h"
#include <ctype.h>

/* ---------- writers ---------- */

static NSString *xmlEscape(NSString *s)
{
  NSMutableString *m = [NSMutableString stringWithString: s ? s : @""];
  [m replaceOccurrencesOfString: @"&" withString: @"&amp;" options: 0 range: NSMakeRange(0, [m length])];
  [m replaceOccurrencesOfString: @"<" withString: @"&lt;" options: 0 range: NSMakeRange(0, [m length])];
  [m replaceOccurrencesOfString: @">" withString: @"&gt;" options: 0 range: NSMakeRange(0, [m length])];
  return m;
}

static NSString *indentString(NSUInteger n, NSUInteger width)
{
  return [@"" stringByPaddingToLength: n * width withString: @" " startingAtIndex: 0];
}

static void writeXML(PENode *n, NSUInteger ind, BOOL inDict, NSMutableString *out)
{
  NSString *p = indentString(ind, 4);
  if (inDict)
    [out appendFormat: @"%@<key>%@</key>\n", p, xmlEscape(n.key)];
  switch (n.type)
    {
      case PETypeDict:
        if ([n.children count] == 0) { [out appendFormat: @"%@<dict/>\n", p]; break; }
        [out appendFormat: @"%@<dict>\n", p];
        for (PENode *c in n.children) writeXML(c, ind + 1, YES, out);
        [out appendFormat: @"%@</dict>\n", p];
        break;
      case PETypeArray:
        if ([n.children count] == 0) { [out appendFormat: @"%@<array/>\n", p]; break; }
        [out appendFormat: @"%@<array>\n", p];
        for (PENode *c in n.children) writeXML(c, ind + 1, NO, out);
        [out appendFormat: @"%@</array>\n", p];
        break;
      case PETypeString:
        [out appendFormat: @"%@<string>%@</string>\n", p, xmlEscape(n.value)];
        break;
      case PETypeNumber:
        if ([PENode isIntegralNumber: n.value])
          [out appendFormat: @"%@<integer>%@</integer>\n", p, [PENode stringForNumber: n.value exact: YES]];
        else
          [out appendFormat: @"%@<real>%@</real>\n", p, [PENode stringForNumber: n.value exact: YES]];
        break;
      case PETypeBool:
        [out appendFormat: @"%@%@\n", p, [n.value boolValue] ? @"<true/>" : @"<false/>"];
        break;
      case PETypeDate:
        [out appendFormat: @"%@<date>%@</date>\n", p, [PENode isoStringForDate: n.value]];
        break;
      case PETypeData:
        [out appendFormat: @"%@<data>%@</data>\n", p, [(NSData *)n.value base64EncodedStringWithOptions: 0]];
        break;
    }
}

static NSString *osString(NSString *s)
{
  static NSCharacterSet *bare = nil;
  if (bare == nil)
    bare = [[NSCharacterSet characterSetWithCharactersInString:
      @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./-"] invertedSet];
  if ([s length] > 0 && [s rangeOfCharacterFromSet: bare].location == NSNotFound)
    return s;
  NSMutableString *m = [NSMutableString stringWithString: @"\""];
  NSUInteger len = [s length];
  for (NSUInteger i = 0; i < len; i++)
    {
      unichar c = [s characterAtIndex: i];
      switch (c)
        {
          case '\\': [m appendString: @"\\\\"]; break;
          case '"': [m appendString: @"\\\""]; break;
          case '\n': [m appendString: @"\\n"]; break;
          case '\t': [m appendString: @"\\t"]; break;
          case '\r': [m appendString: @"\\r"]; break;
          default:
            if (c < 0x20) [m appendFormat: @"\\%03o", c];
            else [m appendFormat: @"%C", c];
        }
    }
  [m appendString: @"\""];
  return m;
}

static NSString *osValue(PENode *n, NSUInteger ind)
{
  NSString *p = indentString(ind, 2);
  switch (n.type)
    {
      case PETypeDict:
        {
          if ([n.children count] == 0) return @"{}";
          NSMutableString *s = [NSMutableString stringWithString: @"{\n"];
          for (PENode *c in n.children)
            [s appendFormat: @"%@  %@ = %@;\n", p, osString(c.key), osValue(c, ind + 1)];
          [s appendFormat: @"%@}", p];
          return s;
        }
      case PETypeArray:
        {
          if ([n.children count] == 0) return @"()";
          NSMutableString *s = [NSMutableString stringWithString: @"(\n"];
          NSUInteger i = 0, count = [n.children count];
          for (PENode *c in n.children)
            [s appendFormat: @"%@  %@%@\n", p, osValue(c, ind + 1), ++i < count ? @"," : @""];
          [s appendFormat: @"%@)", p];
          return s;
        }
      case PETypeString: return osString(n.value);
      case PETypeNumber:
        return [NSString stringWithFormat: @"<*%@%@>",
                         [PENode isIntegralNumber: n.value] ? @"I" : @"R",
                         [PENode stringForNumber: n.value exact: YES]];
      case PETypeBool: return [n.value boolValue] ? @"<*BY>" : @"<*BN>";
      case PETypeDate:
        return [NSString stringWithFormat: @"<*D%@>",
                         [n.value descriptionWithCalendarFormat: @"%Y-%m-%d %H:%M:%S %z"
                                                       timeZone: [NSTimeZone timeZoneForSecondsFromGMT: 0]
                                                         locale: nil]];
      case PETypeData:
        return [NSString stringWithFormat: @"<%@>", [PENode hexStringForData: n.value grouped: YES]];
    }
  return @"\"\"";
}

/* ---------- XML reader, keeps key order ---------- */

@interface PEXMLBuilder : NSObject
{
@public
  NSMutableArray *stack;
  NSMutableArray *pendingKeys;
  NSMutableString *text;
  BOOL collecting;
  BOOL sawPlist;
  PENode *root;
  NSString *error;
  NSInteger errorLine;
}
@end

@implementation PEXMLBuilder

- (id) init
{
  if ((self = [super init]))
    {
      stack = [NSMutableArray array];
      pendingKeys = [NSMutableArray array];
      text = [NSMutableString string];
    }
  return self;
}

- (void) fail: (NSString *)msg parser: (NSXMLParser *)p
{
  if (error) return;
  error = msg;
  errorLine = [p lineNumber];
  [p abortParsing];
}

- (BOOL) attach: (PENode *)n parser: (NSXMLParser *)p
{
  if ([stack count] == 0)
    {
      if (root) { [self fail: @"There is more than one value at the top of the <plist>." parser: p]; return NO; }
      root = n;
      return YES;
    }
  PENode *top = [stack lastObject];
  if (top.type == PETypeDict)
    {
      id k = [pendingKeys lastObject];
      if (k == [NSNull null])
        {
          [self fail: [NSString stringWithFormat: @"A <%@> in a dictionary has no <key> before it.",
                                [n isContainer] ? (n.type == PETypeDict ? @"dict" : @"array") : @"value"]
              parser: p];
          return NO;
        }
      n.key = k;
      [pendingKeys replaceObjectAtIndex: [pendingKeys count] - 1 withObject: [NSNull null]];
    }
  [top addChild: n];
  return YES;
}

- (void) parser: (NSXMLParser *)p didStartElement: (NSString *)name
   namespaceURI: (NSString *)ns qualifiedName: (NSString *)q attributes: (NSDictionary *)a
{
  if (error) return;
  if ([name isEqual: @"plist"])
    {
      if (sawPlist || [stack count]) [self fail: @"A <plist> inside a <plist>." parser: p];
      sawPlist = YES;
      return;
    }
  if (!sawPlist)
    {
      [self fail: @"The document doesn't start with <plist>." parser: p];
      return;
    }
  if ([name isEqual: @"dict"] || [name isEqual: @"array"])
    {
      PENode *n = [PENode nodeWithType: [name isEqual: @"dict"] ? PETypeDict : PETypeArray value: nil key: nil];
      if (![self attach: n parser: p]) return;
      [stack addObject: n];
      [pendingKeys addObject: [NSNull null]];
      return;
    }
  if ([name isEqual: @"key"])
    {
      PENode *top = [stack lastObject];
      if (top == nil || top.type != PETypeDict)
        { [self fail: @"A <key> outside a dictionary." parser: p]; return; }
      if ([pendingKeys lastObject] != [NSNull null])
        {
          [self fail: [NSString stringWithFormat: @"Key “%@” has no value.", [pendingKeys lastObject]] parser: p];
          return;
        }
    }
  else if (!([name isEqual: @"string"] || [name isEqual: @"integer"] || [name isEqual: @"real"]
             || [name isEqual: @"true"] || [name isEqual: @"false"] || [name isEqual: @"date"]
             || [name isEqual: @"data"]))
    {
      [self fail: [NSString stringWithFormat: @"<%@> isn't a property list type.", name] parser: p];
      return;
    }
  [text setString: @""];
  collecting = YES;
}

- (void) parser: (NSXMLParser *)p foundCharacters: (NSString *)s
{
  if (collecting) [text appendString: s];
}

- (void) parser: (NSXMLParser *)p didEndElement: (NSString *)name
   namespaceURI: (NSString *)ns qualifiedName: (NSString *)q
{
  if (error) return;
  if ([name isEqual: @"plist"]) return;
  if ([name isEqual: @"dict"] || [name isEqual: @"array"])
    {
      if ([name isEqual: @"dict"] && [pendingKeys lastObject] != [NSNull null])
        {
          [self fail: [NSString stringWithFormat: @"Key “%@” has no value.", [pendingKeys lastObject]] parser: p];
          return;
        }
      [stack removeLastObject];
      [pendingKeys removeLastObject];
      return;
    }
  collecting = NO;
  NSString *t = [text copy];
  if ([name isEqual: @"key"])
    {
      [pendingKeys replaceObjectAtIndex: [pendingKeys count] - 1 withObject: t];
      return;
    }
  PENode *n = nil;
  NSString *trimmed = [t stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([name isEqual: @"string"])
    n = [PENode nodeWithType: PETypeString value: t key: nil];
  else if ([name isEqual: @"integer"] || [name isEqual: @"real"])
    {
      NSString *err = nil;
      NSNumber *v = [PENode valueFromText: trimmed type: PETypeNumber error: &err];
      if (v == nil)
        { [self fail: [NSString stringWithFormat: @"“%@” isn't a number.", trimmed] parser: p]; return; }
      if ([name isEqual: @"real"] && [PENode isIntegralNumber: v])
        v = [NSNumber numberWithDouble: [v doubleValue]];
      n = [PENode nodeWithType: PETypeNumber value: v key: nil];
    }
  else if ([name isEqual: @"true"] || [name isEqual: @"false"])
    n = [PENode nodeWithType: PETypeBool value: [NSNumber numberWithBool: [name isEqual: @"true"]] key: nil];
  else if ([name isEqual: @"date"])
    {
      NSDate *d = [PENode dateFromString: trimmed];
      if (d == nil)
        { [self fail: [NSString stringWithFormat: @"“%@” isn't a date like 2026-12-12T21:30:00Z.", trimmed] parser: p]; return; }
      n = [PENode nodeWithType: PETypeDate value: d key: nil];
    }
  else if ([name isEqual: @"data"])
    {
      NSString *b64 = [[trimmed componentsSeparatedByCharactersInSet:
                                  [NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString: @""];
      NSData *d = [[NSData alloc] initWithBase64EncodedString: b64 options: 0];
      if (d == nil)
        { [self fail: @"The <data> isn't valid base64." parser: p]; return; }
      n = [PENode nodeWithType: PETypeData value: d key: nil];
    }
  if (n) [self attach: n parser: p];
}

@end

/* ---------- OpenStep / GNUstep text reader, keeps key order ---------- */

@interface PEOpenStepParser : NSObject
{
@public
  NSString *s;
  NSUInteger i, len;
  NSInteger line;
  NSString *error;
}
@end

@implementation PEOpenStepParser

- (unichar) at: (NSUInteger)k
{
  return k < len ? [s characterAtIndex: k] : 0;
}

- (BOOL) fail: (NSString *)m
{
  if (!error) error = m;
  return NO;
}

- (BOOL) ws
{
  for (;;)
    {
      unichar c = [self at: i];
      if (c == '\n') { line++; i++; }
      else if (c == ' ' || c == '\t' || c == '\r' || c == 0xFEFF) i++;
      else if (c == '/' && [self at: i + 1] == '*')
        {
          NSRange r = [s rangeOfString: @"*/" options: 0 range: NSMakeRange(i + 2, len - i - 2)];
          if (r.location == NSNotFound) return [self fail: @"A comment isn't closed with */."];
          for (NSUInteger j = i; j < r.location; j++)
            if ([s characterAtIndex: j] == '\n') line++;
          i = NSMaxRange(r);
        }
      else if (c == '/' && [self at: i + 1] == '/')
        { while (i < len && [s characterAtIndex: i] != '\n') i++; }
      else return YES;
    }
}

static BOOL isBare(unichar c)
{
  return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
    || c == '_' || c == '.' || c == '$' || c == '/' || c == ':' || c == '-' || c == '+';
}

- (NSString *) string
{
  if ([self at: i] == '"')
    {
      i++;
      NSMutableString *m = [NSMutableString string];
      while (i < len && [s characterAtIndex: i] != '"')
        {
          unichar c = [s characterAtIndex: i];
          if (c == '\\')
            {
              i++;
              unichar e = [self at: i];
              if (e == 'n') [m appendString: @"\n"];
              else if (e == 't') [m appendString: @"\t"];
              else if (e == 'r') [m appendString: @"\r"];
              else if (e == 'a') [m appendString: @"\a"];
              else if (e == 'b') [m appendString: @"\b"];
              else if (e == 'f') [m appendString: @"\f"];
              else if (e == 'v') [m appendString: @"\v"];
              else if (e == 'U' || e == 'u')
                {
                  unsigned v = 0, k = 0;
                  while (k < 4 && isxdigit([self at: i + 1] < 128 ? [self at: i + 1] : 0))
                    {
                      unichar h = [self at: ++i];
                      v = v * 16 + (h <= '9' ? h - '0' : (h | 0x20) - 'a' + 10);
                      k++;
                    }
                  [m appendFormat: @"%C", (unichar)v];
                }
              else if (e >= '0' && e <= '7')
                {
                  unsigned v = e - '0', k = 1;
                  while (k < 3 && [self at: i + 1] >= '0' && [self at: i + 1] <= '7')
                    { v = v * 8 + ([self at: ++i] - '0'); k++; }
                  [m appendFormat: @"%C", (unichar)v];
                }
              else
                {
                  if (e == '\n') line++;
                  [m appendFormat: @"%C", e];
                }
            }
          else
            {
              if (c == '\n') line++;
              [m appendFormat: @"%C", c];
            }
          i++;
        }
      if ([self at: i] != '"') { [self fail: @"A quoted string isn't closed."]; return nil; }
      i++;
      return m;
    }
  NSUInteger start = i;
  while (i < len && isBare([s characterAtIndex: i])) i++;
  if (i == start)
    {
      if (i >= len) [self fail: @"The text ends before the value."];
      else [self fail: [NSString stringWithFormat: @"Unexpected “%C”.", [s characterAtIndex: i]]];
      return nil;
    }
  return [s substringWithRange: NSMakeRange(start, i - start)];
}

- (PENode *) value: (NSString *)key
{
  if (![self ws]) return nil;
  unichar c = [self at: i];
  if (c == '{')
    {
      i++;
      PENode *n = [PENode nodeWithType: PETypeDict value: nil key: key];
      NSMutableSet *seen = [NSMutableSet set];
      for (;;)
        {
          if (![self ws]) return nil;
          if ([self at: i] == '}') { i++; return n; }
          NSString *k = [self string];
          if (k == nil) return nil;
          if (![self ws]) return nil;
          if ([self at: i] != '=')
            { [self fail: [NSString stringWithFormat: @"Expected “=” after the key “%@”.", k]]; return nil; }
          i++;
          PENode *v = [self value: k];
          if (v == nil) return nil;
          NSInteger valueLine = line;
          if (![self ws]) return nil;
          if ([self at: i] != ';')
            {
              line = valueLine;   /* name the line the value ends on */
              [self fail: [NSString stringWithFormat: @"Expected “;” after the value of %@.", k]];
              return nil;
            }
          i++;
          if ([seen containsObject: k])
            { [self fail: [NSString stringWithFormat: @"The key “%@” is in this dictionary twice.", k]]; return nil; }
          [seen addObject: k];
          [n addChild: v];
        }
    }
  if (c == '(')
    {
      i++;
      PENode *a = [PENode nodeWithType: PETypeArray value: nil key: key];
      if (![self ws]) return nil;
      if ([self at: i] == ')') { i++; return a; }
      for (;;)
        {
          PENode *v = [self value: nil];
          if (v == nil) return nil;
          [a addChild: v];
          if (![self ws]) return nil;
          if ([self at: i] == ',')
            {
              i++;
              if (![self ws]) return nil;
              if ([self at: i] == ')') { i++; return a; }
              continue;
            }
          if ([self at: i] == ')') { i++; return a; }
          [self fail: @"Expected “,” or “)” in an array."];
          return nil;
        }
    }
  if (c == '<')
    {
      NSRange r = [s rangeOfString: @">" options: 0 range: NSMakeRange(i, len - i)];
      if ([self at: i + 1] == '*')
        {
          if (r.location == NSNotFound) { [self fail: @"A <* value isn't closed with >."]; return nil; }
          unichar kind = [self at: i + 2];
          NSString *body = [s substringWithRange: NSMakeRange(i + 3, r.location - i - 3)];
          if ([body hasPrefix: @"\""] && [body hasSuffix: @"\""] && [body length] >= 2)
            body = [body substringWithRange: NSMakeRange(1, [body length] - 2)];
          i = NSMaxRange(r);
          if (kind == 'I' || kind == 'R')
            {
              NSNumber *v = [PENode valueFromText: body type: PETypeNumber error: NULL];
              if (v == nil)
                { [self fail: [NSString stringWithFormat: @"“%@” isn't a number.", body]]; return nil; }
              if (kind == 'R' && [PENode isIntegralNumber: v]) v = [NSNumber numberWithDouble: [v doubleValue]];
              if (kind == 'I' && ![PENode isIntegralNumber: v]) v = [NSNumber numberWithLongLong: [v longLongValue]];
              return [PENode nodeWithType: PETypeNumber value: v key: key];
            }
          if (kind == 'B')
            return [PENode nodeWithType: PETypeBool
                                  value: [NSNumber numberWithBool: [body hasPrefix: @"Y"] || [body hasPrefix: @"y"]]
                                    key: key];
          if (kind == 'D')
            {
              NSDate *d = [PENode dateFromString: body];
              if (d == nil)
                { [self fail: [NSString stringWithFormat: @"“%@” isn't a date.", body]]; return nil; }
              return [PENode nodeWithType: PETypeDate value: d key: key];
            }
          [self fail: [NSString stringWithFormat: @"Unknown value type <*%C>.", kind]];
          return nil;
        }
      if (r.location == NSNotFound) { [self fail: @"Data isn't closed with >."]; return nil; }
      NSString *hex = [s substringWithRange: NSMakeRange(i + 1, r.location - i - 1)];
      for (NSUInteger j = 0; j < [hex length]; j++)
        if ([hex characterAtIndex: j] == '\n') line++;
      NSData *d = [PENode dataFromHexString: hex];
      if (d == nil) { [self fail: @"Data must be pairs of hex digits."]; return nil; }
      i = NSMaxRange(r);
      return [PENode nodeWithType: PETypeData value: d key: key];
    }
  NSString *str = [self string];
  if (str == nil) return nil;
  return [PENode nodeWithType: PETypeString value: str key: key];
}

@end

/* ---------- PEPlistText ---------- */

@implementation PEPlistText

+ (NSString *) nameForFormat: (PEFormat)f
{
  switch (f)
    {
      case PEFormatXML: return @"XML";
      case PEFormatBinary: return @"Binary";
      case PEFormatOpenStep: return @"OpenStep";
    }
  return @"";
}

+ (NSString *) xmlStringForNode: (PENode *)root
{
  NSMutableString *out = [NSMutableString stringWithString:
    @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
    @"<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
    @"<plist version=\"1.0\">\n"];
  writeXML(root, 0, NO, out);
  [out appendString: @"</plist>\n"];
  return out;
}

+ (NSString *) openStepStringForNode: (PENode *)root
{
  return [osValue(root, 0) stringByAppendingString: @"\n"];
}

+ (NSString *) textForNode: (PENode *)root format: (PEFormat)f
{
  return f == PEFormatOpenStep ? [self openStepStringForNode: root] : [self xmlStringForNode: root];
}

static NSInteger lineFromGNUstepError(NSString *m)
{
  NSRange r = [m rangeOfString: @"line"];
  if (r.location == NSNotFound) return 0;
  NSScanner *sc = [NSScanner scannerWithString: [m substringFromIndex: NSMaxRange(r)]];
  [sc scanString: @":" intoString: NULL];
  NSInteger n = 0;
  return [sc scanInteger: &n] ? n : 0;
}

static NSString *cleanXMLMessage(NSString *m)
{
  NSRange r = [m rangeOfString: @"... "];
  if (r.location != NSNotFound) m = [m substringFromIndex: NSMaxRange(r)];
  m = [m stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([m length] == 0) m = @"The XML isn't well formed.";
  if (![m hasSuffix: @"."]) m = [m stringByAppendingString: @"."];
  return m;
}

+ (PENode *) orderedNodeFromText: (NSString *)text format: (PEFormat)f
                           error: (NSString **)msg line: (NSInteger *)line
{
  if (f == PEFormatOpenStep)
    {
      PEOpenStepParser *p = [[PEOpenStepParser alloc] init];
      p->s = text; p->len = [text length]; p->line = 1;
      PENode *root = [p value: nil];
      if (root && [p ws] && p->i < p->len)
        { [p fail: @"There is more text after the end of the property list."]; root = nil; }
      if (root == nil)
        {
          if (msg) *msg = p->error ? p->error : @"The text can't be read.";
          if (line) *line = p->line;
        }
      return root;
    }
  NSData *d = [text dataUsingEncoding: NSUTF8StringEncoding];
  NSXMLParser *xp = [[NSXMLParser alloc] initWithData: d];
  PEXMLBuilder *b = [[PEXMLBuilder alloc] init];
  [xp setDelegate: (id)b];
  BOOL ok = [xp parse];
  if (b->error)
    {
      if (msg) *msg = b->error;
      if (line) *line = b->errorLine;
      return nil;
    }
  if (!ok)
    {
      NSString *m = [[xp parserError] localizedDescription];
      NSInteger l = lineFromGNUstepError(m ? m : @"");
      if (msg) *msg = cleanXMLMessage(m);
      if (line) *line = l ? l : [xp lineNumber];
      return nil;
    }
  if (!b->sawPlist)
    {
      if (msg) *msg = @"The document doesn't start with <plist>.";
      if (line) *line = 1;
      return nil;
    }
  if (b->root == nil)
    {
      if (msg) *msg = @"The <plist> is empty.";
      if (line) *line = 0;
      return nil;
    }
  return b->root;
}

+ (PENode *) nodeFromText: (NSString *)text format: (PEFormat)f
                    error: (NSString **)msg line: (NSInteger *)line
{
  NSString *myMsg = nil;
  NSInteger myLine = 0;
  PENode *mine = [self orderedNodeFromText: text format: f error: &myMsg line: &myLine];
  NSData *d = [text dataUsingEncoding: NSUTF8StringEncoding];
  NSPropertyListFormat pf;
  NSError *err = nil;
  id pl = [NSPropertyListSerialization propertyListWithData: d options: NSPropertyListImmutable
                                                     format: &pf error: &err];
  if (mine == nil && pl == nil)
    {
      if (msg) *msg = myMsg;
      if (line) *line = myLine;
      return nil;
    }
  if (mine == nil)
    return [PENode nodeWithPropertyList: pl key: nil];
  if (pl == nil)
    {
      NSString *m = [err localizedDescription];
      if ([m length] == 0) m = [[err userInfo] objectForKey: @"NSDebugDescription"];
      if (msg) *msg = m ? m : @"GNUstep can't read this property list.";
      if (line) *line = lineFromGNUstepError(m ? m : @"");
      return nil;
    }
  if (!PEPropertyListsEqual([mine propertyList], pl))
    return [PENode nodeWithPropertyList: pl key: nil];
  return mine;
}

+ (PENode *) nodeFromData: (NSData *)data format: (PEFormat *)f error: (NSString **)msg
{
  NSPropertyListFormat pf = NSPropertyListXMLFormat_v1_0;
  NSError *err = nil;
  id pl = [NSPropertyListSerialization propertyListWithData: data options: NSPropertyListImmutable
                                                     format: &pf error: &err];
  if (pl == nil)
    {
      if (msg) *msg = [err localizedDescription] ? [err localizedDescription] : @"This isn't a property list.";
      return nil;
    }
  PEFormat fmt = PEFormatXML;
  if (pf == NSPropertyListBinaryFormat_v1_0) fmt = PEFormatBinary;
  else if (pf != NSPropertyListXMLFormat_v1_0) fmt = PEFormatOpenStep;
  if (f) *f = fmt;
  if (fmt != PEFormatBinary)
    {
      NSString *text = [[NSString alloc] initWithData: data encoding: NSUTF8StringEncoding];
      if (text == nil) text = [[NSString alloc] initWithData: data encoding: NSUnicodeStringEncoding];
      if (text != nil)
        {
          PENode *mine = [self orderedNodeFromText: text format: fmt error: NULL line: NULL];
          if (mine && PEPropertyListsEqual([mine propertyList], pl))
            return mine;
        }
    }
  return [PENode nodeWithPropertyList: pl key: nil];
}

+ (NSData *) dataForNode: (PENode *)root format: (PEFormat)f error: (NSString **)msg
{
  NSData *data;
  id pl = [root propertyList];
  if (f == PEFormatBinary)
    {
      NSError *err = nil;
      data = [NSPropertyListSerialization dataWithPropertyList: pl format: NSPropertyListBinaryFormat_v1_0
                                                       options: 0 error: &err];
      if (data == nil)
        {
          if (msg) *msg = [err localizedDescription] ? [err localizedDescription] : @"It can't be written as binary.";
          return nil;
        }
    }
  else
    data = [[self textForNode: root format: f] dataUsingEncoding: NSUTF8StringEncoding];

  NSPropertyListFormat back;
  NSError *err = nil;
  id check = [NSPropertyListSerialization propertyListWithData: data options: NSPropertyListImmutable
                                                        format: &back error: &err];
  if (check == nil || !PEPropertyListsEqual(pl, check))
    {
      if (msg) *msg = [NSString stringWithFormat:
        @"The %@ text didn't read back the same, so it wasn't saved%@",
        [self nameForFormat: f],
        check == nil ? [NSString stringWithFormat: @": %@", [err localizedDescription]] : @"."];
      return nil;
    }
  return data;
}

@end
