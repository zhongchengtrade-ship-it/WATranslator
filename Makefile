ARCHS = arm64e arm64
TARGET = iphone:clang:16.5:15.0
export THEOS ?= $(HOME)/theos
export THEOS_PACKAGE_SCHEME = rootless
export FINALPACKAGE = 1
export DEBUG = 0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WATranslator
WATranslator_FILES = Tweak.xm
WATranslator_CFLAGS = -fobjc-arc -Wno-everything
WATranslator_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk
