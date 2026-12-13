/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 Joseph Maloney
 */

#import <AppKit/AppKit.h>
#import "PEAppDelegate.h"

int main(int argc, const char *argv[])
{
  @autoreleasepool
    {
      static PEAppDelegate *delegate;
      [NSApplication sharedApplication];
      delegate = [[PEAppDelegate alloc] init];
      [NSApp setDelegate: (id)delegate];
      [NSApp run];
    }
  return 0;
}
