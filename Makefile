PROJECT      := ClearBar.xcodeproj
SCHEME       := ClearBar
CONFIG       := Debug
BUILD_DIR    := build
DERIVED_DATA := $(BUILD_DIR)/DerivedData
APP_NAME     := $(if $(filter Release,$(CONFIG)),ClearBar,ClearBarDev)
BUILT_APP    := $(DERIVED_DATA)/Build/Products/$(CONFIG)/$(APP_NAME).app
APP_PATH     := $(BUILD_DIR)/$(APP_NAME).app

# 如果 xcode-select 指向 CommandLineTools，则自动回退到 /Applications 下的 Xcode
XCODE_APP    := $(shell ls -d /Applications/Xcode*.app 2>/dev/null | head -n 1)
DEV_DIR      := $(shell xcode-select -p 2>/dev/null)
ifeq ($(findstring CommandLineTools,$(DEV_DIR)),CommandLineTools)
ifneq ($(XCODE_APP),)
export DEVELOPER_DIR := $(XCODE_APP)/Contents/Developer
endif
endif

# 可选的本地签名覆盖（已加入 .gitignore，不会提交到 Git）
-include Makefile.local

.PHONY: build release notarize open run quit clean

build:
	@xcodebuild \
		-quiet \
		-project "$(PROJECT)" \
		-scheme "$(SCHEME)" \
		-configuration "$(CONFIG)" \
		-destination 'platform=macOS' \
		-derivedDataPath "$(DERIVED_DATA)" \
		$(SIGN_FLAGS) \
		$(EXTRA_BUILD_FLAGS) \
		build
	@rm -rf "$(APP_PATH)"
	@ditto "$(BUILT_APP)" "$(APP_PATH)"
	@echo "Built: $(APP_PATH)"

release:
	@rm -rf "$(DERIVED_DATA)/Build/Products/Release/ClearBar.app" "$(BUILD_DIR)/ClearBar.app" "$(BUILD_DIR)/ClearBar.zip"
	@$(MAKE) build CONFIG=Release EXTRA_BUILD_FLAGS="ENABLE_PREVIEWS=NO DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES SWIFT_OPTIMIZATION_LEVEL=-Osize"
	@codesign --verify --deep --strict "$(BUILD_DIR)/ClearBar.app"
	@ditto -c -k --sequesterRsrc --keepParent "$(BUILD_DIR)/ClearBar.app" "$(BUILD_DIR)/ClearBar.zip"
	@echo "Release bundle: $(BUILD_DIR)/ClearBar.app ($$(du -sh "$(BUILD_DIR)/ClearBar.app" | awk '{print $$1}'))"
	@echo "Release zip:    $(BUILD_DIR)/ClearBar.zip ($$(du -sh "$(BUILD_DIR)/ClearBar.zip" | awk '{print $$1}'))"

notarize: release
	@if [ -z "$(NOTARY_PROFILE)" ]; then \
		echo "Error: set NOTARY_PROFILE in Makefile.local first."; \
		exit 1; \
	fi
	@xcrun notarytool submit "$(BUILD_DIR)/ClearBar.zip" --keychain-profile "$(NOTARY_PROFILE)" --wait
	@xcrun stapler staple "$(BUILD_DIR)/ClearBar.app"
	@codesign --verify --deep --strict "$(BUILD_DIR)/ClearBar.app"
	@spctl -a -vv "$(BUILD_DIR)/ClearBar.app"
	@xcrun stapler validate "$(BUILD_DIR)/ClearBar.app"
	@rm -f "$(BUILD_DIR)/ClearBar.zip"
	@ditto -c -k --sequesterRsrc --keepParent "$(BUILD_DIR)/ClearBar.app" "$(BUILD_DIR)/ClearBar.zip"
	@echo "Notarized & stapled: $(BUILD_DIR)/ClearBar.zip"

open: quit
	@if [ ! -d "$(APP_PATH)" ]; then \
		$(MAKE) build; \
	fi
	@open "$(APP_PATH)"

run: build quit
	@open "$(APP_PATH)"

quit:
	@if pgrep -x "$(APP_NAME)" >/dev/null 2>&1; then \
		pkill -x "$(APP_NAME)" 2>/dev/null || true; \
		for i in 1 2 3 4 5 6 7 8 9 10; do \
			pgrep -x "$(APP_NAME)" >/dev/null 2>&1 || break; \
			sleep 0.2; \
		done; \
		if pgrep -x "$(APP_NAME)" >/dev/null 2>&1; then \
			pkill -9 -x "$(APP_NAME)" 2>/dev/null || true; \
			sleep 0.2; \
		fi; \
	fi

clean:
	@rm -rf "$(BUILD_DIR)" .build
