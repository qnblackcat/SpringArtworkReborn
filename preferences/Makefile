TARGET = iphone:clang:latest:16.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SpringArtworkRebornPrefs
$(BUNDLE_NAME)_FILES = $(wildcard *.xm) $(wildcard *.m) ../Source/SettingsKeys.m ../Source/Common.m ../Source/SALog.m
$(BUNDLE_NAME)_FRAMEWORKS = SafariServices Alderis
$(BUNDLE_NAME)_PRIVATE_FRAMEWORKS = Preferences MobileCoreServices
$(BUNDLE_NAME)_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
$(BUNDLE_NAME)_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/SpringArtworkReborn.plist$(ECHO_END)
