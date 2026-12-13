
ARCHS = arm64
TARGET := iphone:clang:latest:14.0
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = VCam

VCam_FILES = Tweak.xm MediaManager.m
VCam_CFLAGS = -fobjc-arc
VCam_FRAMEWORKS = Foundation AVFoundation CoreMedia CoreVideo

include $(THEOS_MAKE_PATH)/tweak.mk
