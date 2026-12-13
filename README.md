# Plist Editor

A property list editor for NextBSD and other GNUstep desktops. It opens,
checks and edits the three plist formats (XML, binary and GNUstep's OpenStep
text) and browses the defaults domains apps keep their settings in.

## What it does

- Opens `.plist` and `.strings` files, reading them with
  `NSPropertyListSerialization`. Dictionaries keep the order of the file.
- Shows the property list as an outline of key, type and value. Values and
  keys are edited in place; the type pop-up converts a value where it can
  (the text `YES` becomes Boolean YES, `13.5` becomes a Number).
- **+ Item**, **+ Child**, **−**, **Duplicate** and **Sort Keys**, with
  unlimited undo and redo.
- **Outline / Source**: the same document as text in the format it will be
  saved in, checked as you type. A mistake is named in the bar below with
  its line, and the outline keeps the last valid version.
- **XML / Binary / OpenStep** picks the format the file is saved in.
  Everything written is read back by `NSPropertyListSerialization` first,
  so Plist Editor won't save a file it can't read.
- A filter for keys and values.
- An inspector with the selected item's path, a description of known keys,
  hints such as a `YES` stored as text or a value listed twice in an array
  (each with a one-click fix), and the `defaults write` command for a
  top-level value.
- **File › Open Defaults Domain…** (Shift-Command-O) lists this user's
  domains in `~/Library/Preferences` and the system's, and warns before
  editing the settings of an app that is running.

### Keyboard

| Keys | Does |
| --- | --- |
| Return | Edit the value (Option-Return: the key) |
| Tab | From the key to the value |
| Space | Flip a Boolean |
| Delete | Delete the selection |
| Command-+ / Command-− | Add an item / delete the selection |
| Command-D | Duplicate |
| Right / Left | Open / close a dictionary or array |
| Command-1 / Command-2 | Outline / Source |
| Command-F | Filter keys and values |
| Command-Z / Shift-Command-Z | Undo / Redo |

## Building

Plist Editor needs gnustep-make, gnustep-base and gnustep-gui, and a
compiler with Objective-C ARC (clang with the GNUstep v2 runtime).

    . /System/Library/Makefiles/GNUstep.sh
    gmake

Run it with `openapp ./PlistEditor.app`, or install it with
`gmake install`.

## Licence

BSD-2-Clause. Copyright (c) 2026 Joseph Maloney. See [LICENSE](LICENSE).
