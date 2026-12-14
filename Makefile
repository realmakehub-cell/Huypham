# Build dylib THUẦN (không link CydiaSubstrate) -> chạy được khi ký bằng ksign/esign/gbox/feather
TARGET := iphone:clang:latest:13.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES =

# Theos mặc định chép thư viện vào /opt/theos/lib (ổ chỉ-đọc trên máy build) -> lỗi "Read-only file system".
# Chuyển nơi chép sang thư mục trong dự án.
override THEOS_LIBRARY_PATH := $(CURDIR)/.theos/libout
$(shell mkdir -p $(CURDIR)/.theos/libout)

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = huypham
huypham_FILES = Tweak.m
huypham_CFLAGS = -fobjc-arc -Wno-unguarded-availability-new -Wno-error=unguarded-availability-new -ferror-limit=0 -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable -Wno-unused-but-set-variable
huypham_FRAMEWORKS = CoreMotion AudioToolbox UIKit Foundation PhotosUI AVFoundation CoreImage QuartzCore CoreGraphics Security CoreText ImageIO CoreMedia
# @rpath: các trình ký inject dylib rồi tự sửa đường dẫn; KHÔNG dùng /usr/lib hay /Library/MobileSubstrate
huypham_INSTALL_PATH = @rpath
huypham_LDFLAGS = -Wl,-install_name,@rpath/huypham.dylib

include $(THEOS_MAKE_PATH)/library.mk

after-stage::
	@echo "== kiểm tra phụ thuộc (không được có CydiaSubstrate/Substrate/libhooker) =="
	@otool -L $(THEOS_STAGING_DIR)$(huypham_INSTALL_PATH)/huypham.dylib 2>/dev/null || true
