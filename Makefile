TARGET = iphone:clang:16.5:16.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard Preferences Spotify Music

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SpringArtworkReborn
$(TWEAK_NAME)_FILES = $(wildcard Source/*.xm) $(wildcard Source/*.m)
$(TWEAK_NAME)_FRAMEWORKS = AVFoundation
$(TWEAK_NAME)_PRIVATE_FRAMEWORKS = MediaRemote MobileCoreServices
$(TWEAK_NAME)_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += preferences

include $(THEOS_MAKE_PATH)/aggregate.mk
