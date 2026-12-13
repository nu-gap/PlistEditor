# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Joseph Maloney

include $(GNUSTEP_MAKEFILES)/common.make

APP_NAME = PlistEditor
PlistEditor_APPLICATION_ICON = PlistEditor.png

PlistEditor_OBJC_FILES = \
	main.m \
	PEAppDelegate.m \
	PEDocument.m \
	PEKeyInfo.m \
	PENode.m \
	PEPlistText.m \
	PEViews.m

PlistEditor_RESOURCE_FILES = \
	Resources/PlistEditor.png

ADDITIONAL_OBJCFLAGS += -fobjc-arc -Wall -Wno-unused-variable

include $(GNUSTEP_MAKEFILES)/application.make
