SDK := $(shell xcrun --show-sdk-path)
BUILD_DIR := .build/local
VFS_OVERLAY := $(BUILD_DIR)/clt_vfs_overlay.yaml
EMPTY_MAP := $(BUILD_DIR)/empty.modulemap

# Auto-detect the macOS CommandLineTools duplicate SwiftBridging modulemap bug
CLT_DUP_MAP := $(shell test -f /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap && test -f /Library/Developer/CommandLineTools/usr/include/swift/bridging.modulemap && echo 1 || echo 0)
ifeq ($(CLT_DUP_MAP),1)
VFS_FLAGS := -vfsoverlay $(VFS_OVERLAY)
else
VFS_FLAGS :=
endif

SWIFT_FLAGS := -sdk $(SDK) -target arm64-apple-macosx14.0 -O $(VFS_FLAGS)
FRAMEWORKS := -framework AppKit -framework ApplicationServices -framework AudioToolbox -framework AVFoundation -framework CoreAudio -framework CoreGraphics -framework CoreMedia -framework CoreVideo -framework Foundation -framework Network -framework ScreenCaptureKit -framework VideoToolbox

CORE_SOURCES := $(shell find Sources/PicoConnectCore -name '*.swift' | sort)
CLI_SOURCES := $(shell find Sources/PicoConnectCLI -name '*.swift' | sort)
MENUBAR_SOURCES := $(shell find Sources/PicoConnectMenuBar -name '*.swift' | sort)
TEST_SOURCES := $(shell find Tests/PicoConnectTests -name '*.swift' | sort)

.PHONY: all build cli menubar app dmg test clean

all: build

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

$(VFS_OVERLAY): | $(BUILD_DIR)
	@touch $(EMPTY_MAP)
	@printf '{\n  "version": 0,\n  "roots": [\n    {\n      "type": "directory",\n      "name": "/Library/Developer/CommandLineTools/usr/include/swift",\n      "contents": [\n        {\n          "type": "file",\n          "name": "bridging.modulemap",\n          "external-contents": "%s/%s"\n        }\n      ]\n    }\n  ]\n}\n' "$(CURDIR)" "$(EMPTY_MAP)" > $(VFS_OVERLAY)

$(BUILD_DIR)/CGVirtualDisplayBridge.o: Sources/CGVirtualDisplayBridge/CGVirtualDisplayBridge.m Sources/CGVirtualDisplayBridge/include/CGVirtualDisplayBridge.h | $(BUILD_DIR)
	clang -fobjc-arc -fmodules -isysroot $(SDK) -target arm64-apple-macosx14.0 -O2 \
		-ISources/CGVirtualDisplayBridge/include \
		-c Sources/CGVirtualDisplayBridge/CGVirtualDisplayBridge.m \
		-o $@

$(BUILD_DIR)/libPicoConnectCore.a: $(VFS_OVERLAY) $(BUILD_DIR)/CGVirtualDisplayBridge.o $(CORE_SOURCES)
	swiftc $(SWIFT_FLAGS) -emit-module -emit-library -static \
		-module-name PicoConnectCore \
		-I Sources/CGVirtualDisplayBridge/include \
		-emit-module-path $(BUILD_DIR)/PicoConnectCore.swiftmodule \
		$(CORE_SOURCES) \
		-o $(BUILD_DIR)/libPicoConnectCore_swift.a
	libtool -static -o $@ $(BUILD_DIR)/libPicoConnectCore_swift.a $(BUILD_DIR)/CGVirtualDisplayBridge.o

cli: $(BUILD_DIR)/pico-connect-macos

$(BUILD_DIR)/pico-connect-macos: $(BUILD_DIR)/libPicoConnectCore.a $(CLI_SOURCES)
	swiftc $(SWIFT_FLAGS) -I $(BUILD_DIR) -I Sources/CGVirtualDisplayBridge/include \
		$(CLI_SOURCES) $(BUILD_DIR)/libPicoConnectCore.a \
		$(FRAMEWORKS) -o $@

menubar: $(BUILD_DIR)/PicoConnectMenuBar

$(BUILD_DIR)/PicoConnectMenuBar: $(BUILD_DIR)/libPicoConnectCore.a $(MENUBAR_SOURCES)
	swiftc $(SWIFT_FLAGS) -I $(BUILD_DIR) -I Sources/CGVirtualDisplayBridge/include -parse-as-library \
		$(MENUBAR_SOURCES) $(BUILD_DIR)/libPicoConnectCore.a \
		$(FRAMEWORKS) -framework SwiftUI -o $@

build: cli menubar

app: build
	@chmod +x Packaging/package_app.sh
	./Packaging/package_app.sh --bin-dir $(BUILD_DIR) --no-dmg --out-dir dist

dmg: build
	@chmod +x Packaging/package_app.sh
	./Packaging/package_app.sh --bin-dir $(BUILD_DIR) --out-dir dist

test: $(BUILD_DIR)/libPicoConnectCore.a
	swiftc -sdk $(SDK) -target arm64-apple-macosx14.0 $(VFS_FLAGS) -I $(BUILD_DIR) -I Sources/CGVirtualDisplayBridge/include \
		Tests/PicoConnectTestRunner/main.swift $(BUILD_DIR)/libPicoConnectCore.a \
		$(FRAMEWORKS) \
		-o $(BUILD_DIR)/PicoConnectTestRunner
	$(BUILD_DIR)/PicoConnectTestRunner

clean:
	rm -rf .build dist
