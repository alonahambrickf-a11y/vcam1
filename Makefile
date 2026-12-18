
ARCHS = arm64
TARGET := iphone:clang:16.5:14.0
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = VCam

VCam_FILES = Tweak.xm MediaManager.m MediaPicker.m CameraHook.xm AudioHook.xm

VCam_CFLAGS = -fobjc-arc
VCam_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

VCam_CXXFLAGS = -fobjc-arc -std=c++17
VCam_LDFLAGS = -std=c++17

VCam_FRAMEWORKS = UIKit AVFoundation CoreMedia CoreVideo CoreImage MobileCoreServices PhotosUI UniformTypeIdentifiers AudioToolbox

include $(THEOS_MAKE_PATH)/tweak.mk
