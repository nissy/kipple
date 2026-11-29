# Kipple - macOS Clipboard Manager
# Makefile for building, testing, and distributing Kipple

#===============================================================================
# CONFIGURATION
#===============================================================================

# Project settings
PROJECT_NAME = Kipple
SCHEME = Kipple
XCODE_PROJECT = $(PROJECT_NAME).xcodeproj
DESTINATION = "platform=macOS"

# Build configurations
CONFIGURATION_DEBUG = Debug
CONFIGURATION_TEST = Test
CONFIGURATION_RELEASE = Release

# Build directories
BUILD_DIR = build
DEV_BUILD_DIR = $(BUILD_DIR)/dev
PROD_BUILD_DIR = $(BUILD_DIR)/release
RELEASE_APP ?= $(PROD_BUILD_DIR)/$(PROJECT_NAME).app
DERIVED_DATA_DIR = $(BUILD_DIR)/DerivedData
TEST_DERIVED_DATA_DIR = $(DERIVED_DATA_DIR)/Test
ARCHIVE_PATH = $(PROD_BUILD_DIR)/$(PROJECT_NAME).xcarchive
EXPORT_PATH = $(PROD_BUILD_DIR)/export
DMG_PATH = $(PROD_BUILD_DIR)/$(PROJECT_NAME).dmg
APPSTORE_ARCHIVE_PATH = $(PROD_BUILD_DIR)/$(PROJECT_NAME)-AppStore.xcarchive
APPSTORE_EXPORT_DIR = $(PROD_BUILD_DIR)/AppStoreExport
APPSTORE_PKG_PATH = $(APPSTORE_EXPORT_DIR)/$(PROJECT_NAME).pkg
APPSTORE_EXPORT_OPTIONS = $(PROD_BUILD_DIR)/AppStoreExportOptions.plist
APPSTORE_PROJECT_DIR = $(BUILD_DIR)/appstore
SPARKLE_BIN ?= $(PROD_BUILD_DIR)/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin

# Environment variables (from .envrc)
DEVELOPMENT_TEAM ?= R7LKF73J2W
PRODUCT_BUNDLE_IDENTIFIER ?= com.nissy.Kipple
TEST_BUNDLE_IDENTIFIER ?= com.nissy.KippleTests
DEV_CODE_SIGN_IDENTITY ?= Developer ID Application
APPLE_DISTRIBUTION_IDENTITY ?= Apple Distribution
APPLE_INSTALLER_IDENTITY ?= 3rd Party Mac Developer Installer
APP_STORE_CONNECT_APPLE_ID ?= $(APPLE_ID)
APP_STORE_CONNECT_PASSWORD ?= $(APPLE_PASSWORD)
APP_STORE_CONNECT_PROVIDER ?= $(DEVELOPMENT_TEAM)

# Version management
VERSION_FILE = VERSION
VERSION = $(shell cat $(VERSION_FILE) 2>/dev/null || echo "1.0.0")
BUILD_NUMBER = $(shell date +%Y%m%d%H%M%S)
BUILD_NUMBER ?= $(shell git rev-list --count HEAD 2>/dev/null || echo "1")
APPLE_ID ?= $(APPLE_ID)
APPLE_PASSWORD ?= $(APPLE_PASSWORD)

# Colors for output
RED = \033[0;31m
GREEN = \033[0;32m
YELLOW = \033[1;33m
BLUE = \033[0;34m
NC = \033[0m # No Color

#===============================================================================
# PHONY TARGETS
#===============================================================================

# Development targets
.PHONY: all help build-dev test test-coverage test-specific lint lint-fix clean-dev version status

# Production targets  
.PHONY: build archive package dmg notarize notarize-status notarize-staple release clean-release appstore appstore-archive appstore-export appstore-upload

# Utility targets
.PHONY: generate run stop clean clean-all

#===============================================================================
# DEFAULT & HELP
#===============================================================================

.DEFAULT_GOAL := help

help: ## Show this help message
	@echo "$(BLUE)Kipple Makefile$(NC)"
	@echo ""
	@echo "$(YELLOW)=== Development Commands ===$(NC)"
	@echo "  $(GREEN)make generate$(NC)      Generate Xcode project from project.yml"
	@echo "  $(GREEN)make build-dev$(NC)     Build and run development version"
	@echo "  $(GREEN)make run$(NC)           Build and run development version"
	@echo "  $(GREEN)make stop$(NC)          Stop running Kipple instances"
	@echo "  $(GREEN)make test$(NC)          Run all tests"
	@echo "  $(GREEN)make lint$(NC)          Run SwiftLint"
	@echo "  $(GREEN)make clean-dev$(NC)     Clean development build"
	@echo ""
	@echo "$(YELLOW)=== Production Commands ===$(NC)"
	@echo "  $(GREEN)make build$(NC)         Build production version"
	@echo "  $(GREEN)make release$(NC)       Full release build (clean, lint, test, archive, package, dmg)"
	@echo "  $(GREEN)make update-assets$(NC) Prepare the notarized DMG and signed appcast for GitHub Releases"
	@echo "  $(GREEN)make appstore$(NC)      Clean, lint, test, and export .pkg for Mac App Store"
	@echo "  $(GREEN)make appstore-upload$(NC) Upload exported pkg to App Store Connect"
	@echo "  $(GREEN)make notarize$(NC)      Notarize DMG for distribution"
	@echo "  $(GREEN)make clean-release$(NC) Clean release build"
	@echo ""
	@echo "$(YELLOW)All available targets:$(NC)"
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "  $(GREEN)%-20s$(NC) %s\n", $$1, $$2}' $(MAKEFILE_LIST)

all: clean generate test build-dev ## Default: clean, generate, test, and build development version

#===============================================================================
# PROJECT GENERATION
#===============================================================================

generate: ## Generate Xcode project from project.yml
	@echo "$(BLUE)Creating Xcode project using XcodeGen…$(NC)"
	@if command -v xcodegen >/dev/null 2>&1; then \
		KIPPLE_USE_SPARKLE=YES xcodegen generate && \
		echo "$(GREEN)Project created successfully!$(NC)" && \
		echo "$(GREEN)Use 'make build' or 'make run' to build the project$(NC)"; \
	else \
		echo "$(RED)Error: XcodeGen not found$(NC)"; \
		echo "$(YELLOW)Install with: brew install xcodegen$(NC)"; \
		exit 1; \
	fi

#===============================================================================
# DEVELOPMENT TARGETS
#===============================================================================

build-dev: generate ## Build and run development version (keeps permissions)
	@echo "$(BLUE)Building $(PROJECT_NAME) for development…$(NC)"
	@echo "$(YELLOW)Team ID: $(DEVELOPMENT_TEAM)$(NC)"
	@echo "$(YELLOW)Signing identity: $(DEV_CODE_SIGN_IDENTITY)$(NC)"
	@mkdir -p $(DEV_BUILD_DIR)
	xcodebuild -project $(XCODE_PROJECT) \
		-scheme $(SCHEME) \
		-configuration $(CONFIGURATION_DEBUG) \
		-destination $(DESTINATION) \
		-derivedDataPath $(DEV_BUILD_DIR)/DerivedData \
		-xcconfig Config/Version.xcconfig \
		DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) \
		APP_PRODUCT_BUNDLE_IDENTIFIER="$(PRODUCT_BUNDLE_IDENTIFIER)" \
		CODE_SIGN_STYLE=Manual \
		CODE_SIGN_IDENTITY="$(DEV_CODE_SIGN_IDENTITY)" \
		CODE_SIGNING_REQUIRED=YES \
		CODE_SIGNING_ALLOWED=YES \
		OTHER_SWIFT_FLAGS='$(inherited) $(SWIFT_PLUGIN_FLAGS)' \
		build
	@echo "$(GREEN)Copying to dev directory…$(NC)"
	@BUILD_PATH=$$(xcodebuild -project $(XCODE_PROJECT) -scheme $(SCHEME) -configuration $(CONFIGURATION_DEBUG) -derivedDataPath $(DEV_BUILD_DIR)/DerivedData -showBuildSettings DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) | grep -E '^\s*BUILT_PRODUCTS_DIR' | awk '{print $$3}'); \
	if [ -d "$$BUILD_PATH/$(PROJECT_NAME).app" ]; then \
		STAGING_DIR=$$(mktemp -d "$(DEV_BUILD_DIR)/.install-XXXXXX") || exit 1; \
		cp -R "$$BUILD_PATH/$(PROJECT_NAME).app" "$$STAGING_DIR/" || exit 1; \
		echo "$(YELLOW)Checking for existing $(PROJECT_NAME) processes…$(NC)"; \
		bash Scripts/stop_app.sh "$(PROJECT_NAME)" || exit 1; \
		if [ -d "$(DEV_BUILD_DIR)/$(PROJECT_NAME).app" ]; then \
			mv "$(DEV_BUILD_DIR)/$(PROJECT_NAME).app" "$$STAGING_DIR/previous.app" || exit 1; \
		fi; \
		if ! mv "$$STAGING_DIR/$(PROJECT_NAME).app" "$(DEV_BUILD_DIR)/$(PROJECT_NAME).app"; then \
			if [ -d "$$STAGING_DIR/previous.app" ]; then \
				mv "$$STAGING_DIR/previous.app" "$(DEV_BUILD_DIR)/$(PROJECT_NAME).app"; \
			fi; \
			exit 1; \
		fi; \
		rm -rf "$$STAGING_DIR"; \
		echo "$(GREEN)Development build available at: $(DEV_BUILD_DIR)/$(PROJECT_NAME).app$(NC)"; \
		echo "$(BLUE)Starting development version…$(NC)"; \
		open "$(DEV_BUILD_DIR)/$(PROJECT_NAME).app" || exit 1; \
	else \
		echo "$(RED)Error: Built application not found$(NC)"; \
		exit 1; \
	fi

run: build-dev ## Build and run development version

stop: ## Stop all running instances of Kipple for the current user
	@bash Scripts/stop_app.sh "$(PROJECT_NAME)"

#===============================================================================
# PRODUCTION BUILD TARGETS
#===============================================================================

build: generate ## Build production version
	@echo "$(BLUE)Building $(PROJECT_NAME) for production…$(NC)"
	@mkdir -p $(PROD_BUILD_DIR)
	xcodebuild -project $(XCODE_PROJECT) \
		-scheme $(SCHEME) \
		-configuration $(CONFIGURATION_RELEASE) \
		-destination $(DESTINATION) \
		-derivedDataPath $(PROD_BUILD_DIR)/DerivedData \
		-xcconfig Config/Version.xcconfig \
		DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) \
		APP_PRODUCT_BUNDLE_IDENTIFIER="$(PRODUCT_BUNDLE_IDENTIFIER)" \
		TEST_PRODUCT_BUNDLE_IDENTIFIER="$(TEST_BUNDLE_IDENTIFIER)" \
		CODE_SIGN_STYLE=Manual \
		CODE_SIGN_IDENTITY="Developer ID Application: Yoshihiko Nishida (R7LKF73J2W)" \
		OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime" \
		CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
		ONLY_ACTIVE_ARCH=NO \
		OTHER_SWIFT_FLAGS='$(inherited) $(SWIFT_PLUGIN_FLAGS)' \
		build
	@echo "$(GREEN)Copying to prod directory…$(NC)"
	@BUILD_PATH=$$(xcodebuild -project $(XCODE_PROJECT) -scheme $(SCHEME) -configuration $(CONFIGURATION_RELEASE) -derivedDataPath $(PROD_BUILD_DIR)/DerivedData -showBuildSettings DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) | grep -E '^\s*BUILT_PRODUCTS_DIR' | awk '{print $$3}'); \
	if [ -d "$$BUILD_PATH/$(PROJECT_NAME).app" ]; then \
		cp -R "$$BUILD_PATH/$(PROJECT_NAME).app" $(PROD_BUILD_DIR)/; \
		echo "$(GREEN)Production build available at: $(PROD_BUILD_DIR)/$(PROJECT_NAME).app$(NC)"; \
		codesign -dv --verbose=2 "$(PROD_BUILD_DIR)/$(PROJECT_NAME).app"; \
	fi
	$(MAKE) test-release RELEASE_APP="$(PROD_BUILD_DIR)/$(PROJECT_NAME).app"

#===============================================================================
# TEST TARGETS  
#===============================================================================

TEST_ADHOC_SIGNING ?= 0
TEST_TIMEOUT ?=
TEST_XCTEST_FLAGS ?= -only-testing:KippleTests
ifeq ($(TEST_ADHOC_SIGNING),1)
TEST_SIGNING_SETTINGS = CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
endif
ifneq ($(TEST_TIMEOUT),)
TEST_TIMEOUT_SETTINGS = -test-timeouts-enabled YES -default-test-execution-time-allowance $(TEST_TIMEOUT)
endif

test: generate ## Run all tests
	@echo "$(BLUE)Running tests…$(NC)"
	@rm -rf build/TestResults.xcresult build/TestResults
	@mkdir -p $(TEST_DERIVED_DATA_DIR)
	xcodebuild test \
		-project $(XCODE_PROJECT) \
		-scheme $(SCHEME) \
		-configuration $(CONFIGURATION_TEST) \
		-destination $(DESTINATION) \
		-resultBundlePath build/TestResults \
		-derivedDataPath $(TEST_DERIVED_DATA_DIR) \
		OTHER_SWIFT_FLAGS='$(inherited) $(SWIFT_PLUGIN_FLAGS)' \
		$(TEST_SIGNING_SETTINGS) \
		$(TEST_TIMEOUT_SETTINGS) \
		$(TEST_XCTEST_FLAGS)
	python3 Scripts/test_mcp_stdio.py "$(TEST_DERIVED_DATA_DIR)/Build/Products/$(CONFIGURATION_TEST)/KippleTestHost.app/Contents/Helpers/KippleMCP"

.PHONY: test-release check-release-updater check-release-macos-version test-mcp-release
test-release: check-release-macos-version check-release-updater ## Verify the release bundle and MCP helper
	$(MAKE) test-mcp-release MCP_HELPER="$(RELEASE_APP)/Contents/Helpers/KippleMCP"

check-release-updater: ## Verify the embedded Sparkle installer and release settings
	@set -eu; \
	contents="$(RELEASE_APP)/Contents"; \
	test -d "$$contents/Frameworks/Sparkle.framework/Versions/Current/XPCServices/Installer.xpc"; \
	test -f "$$contents/Resources/Sparkle-ThirdPartyNotices.txt"; \
	test "$$(plutil -extract SUEnableInstallerLauncherService raw -o - "$$contents/Info.plist")" = true; \
	test "$$(plutil -extract SURequireSignedFeed raw -o - "$$contents/Info.plist")" = true; \
	test "$$(plutil -extract SUVerifyUpdateBeforeExtraction raw -o - "$$contents/Info.plist")" = true; \
	codesign --verify --deep --strict "$(RELEASE_APP)"

check-release-macos-version: ## Verify the macOS 26.0 deployment target in the release bundle
	@set -eu; \
	contents="$(RELEASE_APP)/Contents"; \
	minimum=$$(plutil -extract LSMinimumSystemVersion raw "$$contents/Info.plist"); \
	if [ "$$minimum" != "26.0" ]; then \
		printf '%s\n' "$$contents/Info.plist: expected LSMinimumSystemVersion 26.0, got $$minimum" >&2; \
		exit 1; \
	fi; \
	for executable in "$$contents/MacOS/$(PROJECT_NAME)" "$$contents/Helpers/KippleMCP"; do \
		build_info=$$(xcrun vtool -arch arm64 -show-build "$$executable"); \
		minimum=$$(printf '%s\n' "$$build_info" | awk '$$1 == "minos" { print $$2 }'); \
		if [ "$$minimum" != "26.0" ]; then \
			printf '%s\n' "$$executable: expected arm64 minimum macOS 26.0, got $$minimum" >&2; \
			exit 1; \
		fi; \
	done; \
	printf '%s\n' 'Verified macOS 26.0 deployment target for Kipple and KippleMCP.'

test-mcp-release: ## Verify signed MCP helper startup without clipboard writes
	codesign --verify --strict "$(MCP_HELPER)"
	python3 Scripts/test_mcp_stdio.py "$(MCP_HELPER)"

test-coverage: generate ## Run tests with coverage report
	@echo "$(BLUE)Running tests with coverage…$(NC)"
	@rm -rf build/TestResults.xcresult build/TestResults
	@mkdir -p $(TEST_DERIVED_DATA_DIR)
	xcodebuild test \
		-project $(XCODE_PROJECT) \
		-scheme $(SCHEME) \
		-configuration $(CONFIGURATION_TEST) \
		-destination $(DESTINATION) \
		-resultBundlePath build/TestResults \
		-derivedDataPath $(TEST_DERIVED_DATA_DIR) \
		-enableCodeCoverage YES \
		OTHER_SWIFT_FLAGS='$(inherited) $(SWIFT_PLUGIN_FLAGS)' \
		$(TEST_SIGNING_SETTINGS) \
		-only-testing:KippleTests

test-specific: generate ## Run specific test (use TEST=ClassName)
	@if [ -z "$(TEST)" ]; then \
		echo "$(RED)Error: Please specify a test class with TEST=ClassName$(NC)"; \
		exit 1; \
	fi
	@echo "$(BLUE)Running test: $(TEST)…$(NC)"
	@mkdir -p $(TEST_DERIVED_DATA_DIR)
	xcodebuild test \
		-project $(XCODE_PROJECT) \
		-scheme $(SCHEME) \
		-configuration $(CONFIGURATION_TEST) \
		-destination $(DESTINATION) \
		-derivedDataPath $(TEST_DERIVED_DATA_DIR) \
		OTHER_SWIFT_FLAGS='$(inherited) $(SWIFT_PLUGIN_FLAGS)' \
		$(TEST_SIGNING_SETTINGS) \
		-only-testing:KippleTests/$(TEST)

#===============================================================================
# CODE QUALITY
#===============================================================================

SWIFTLINT_FLAGS ?=

lint: ## Run SwiftLint
	@if command -v swiftlint >/dev/null 2>&1; then \
		echo "$(BLUE)Running SwiftLint…$(NC)"; \
		swiftlint --no-cache $(SWIFTLINT_FLAGS); \
	else \
		echo "$(YELLOW)SwiftLint not found. Install with: brew install swiftlint$(NC)"; \
	fi

lint-fix: ## Auto-fix SwiftLint issues
	@if command -v swiftlint >/dev/null 2>&1; then \
		echo "$(BLUE)Auto-fixing SwiftLint issues…$(NC)"; \
		swiftlint --fix --no-cache; \
	else \
		echo "$(YELLOW)SwiftLint not found. Install with: brew install swiftlint$(NC)"; \
	fi

#===============================================================================
# PRODUCTION DISTRIBUTION TARGETS
#===============================================================================

archive: generate ## Create xcarchive with Developer ID signing
	@echo "$(BLUE)Creating xcarchive…$(NC)"
	@mkdir -p $(PROD_BUILD_DIR)
	xcodebuild -project $(XCODE_PROJECT) \
		-scheme $(SCHEME) \
		-configuration $(CONFIGURATION_RELEASE) \
		-archivePath $(ARCHIVE_PATH) \
		-destination $(DESTINATION) \
		-derivedDataPath $(PROD_BUILD_DIR)/DerivedData \
		-allowProvisioningUpdates \
		-xcconfig Config/Version.xcconfig \
		DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) \
		APP_PRODUCT_BUNDLE_IDENTIFIER="$(PRODUCT_BUNDLE_IDENTIFIER)" \
		TEST_PRODUCT_BUNDLE_IDENTIFIER="$(TEST_BUNDLE_IDENTIFIER)" \
		CODE_SIGN_STYLE=Manual \
		CODE_SIGN_IDENTITY="Developer ID Application: Yoshihiko Nishida (R7LKF73J2W)" \
		OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime" \
		CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
		OTHER_SWIFT_FLAGS='$(inherited) $(SWIFT_PLUGIN_FLAGS)' \
		archive
	@echo "$(GREEN)Archive created at: $(ARCHIVE_PATH)$(NC)"
	$(MAKE) test-release RELEASE_APP="$(ARCHIVE_PATH)/Products/Applications/$(PROJECT_NAME).app"

package: archive ## Export app from archive with Developer ID
	@echo "$(BLUE)Exporting app from archive…$(NC)"
	@mkdir -p $(EXPORT_PATH)
	@echo "$(BLUE)Creating exportOptions.plist…$(NC)"
	@echo '<?xml version="1.0" encoding="UTF-8"?>' > $(EXPORT_PATH)/exportOptions.plist
	@echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '<plist version="1.0">' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '<dict>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <key>method</key>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <string>developer-id</string>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <key>teamID</key>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <string>$(DEVELOPMENT_TEAM)</string>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <key>signingCertificate</key>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <string>Developer ID Application</string>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <key>signingStyle</key>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <string>manual</string>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <key>hardened-runtime</key>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '    <true/>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '</dict>' >> $(EXPORT_PATH)/exportOptions.plist
	@echo '</plist>' >> $(EXPORT_PATH)/exportOptions.plist
	xcodebuild -exportArchive \
		-archivePath $(ARCHIVE_PATH) \
		-exportPath $(EXPORT_PATH) \
		-exportOptionsPlist $(EXPORT_PATH)/exportOptions.plist \
		-allowProvisioningUpdates
	@echo "$(GREEN)App exported to: $(EXPORT_PATH)/$(PROJECT_NAME).app$(NC)"
	@echo "$(BLUE)Verifying signature…$(NC)"
	@codesign -dv --verbose=2 "$(EXPORT_PATH)/$(PROJECT_NAME).app"
	$(MAKE) test-release RELEASE_APP="$(EXPORT_PATH)/$(PROJECT_NAME).app"
	@echo "$(BLUE)Copying to release directory…$(NC)"
	@rm -rf "$(PROD_BUILD_DIR)/$(PROJECT_NAME).app"
	@cp -R "$(EXPORT_PATH)/$(PROJECT_NAME).app" "$(PROD_BUILD_DIR)/"
	$(MAKE) test-release RELEASE_APP="$(PROD_BUILD_DIR)/$(PROJECT_NAME).app"
	@echo "$(GREEN)Production app ready at: $(PROD_BUILD_DIR)/$(PROJECT_NAME).app$(NC)"

dmg: package ## Create DMG for distribution
	@echo "$(BLUE)Creating DMG…$(NC)"
	@echo "$(BLUE)Preparing DMG contents…$(NC)"
	@rm -rf "$(PROD_BUILD_DIR)/dmg_temp"
	@mkdir -p "$(PROD_BUILD_DIR)/dmg_temp"
	@cp -R "$(PROD_BUILD_DIR)/$(PROJECT_NAME).app" "$(PROD_BUILD_DIR)/dmg_temp/"
	@ln -s /Applications "$(PROD_BUILD_DIR)/dmg_temp/Applications"
	@if command -v create-dmg >/dev/null 2>&1; then \
		create-dmg \
			--volname "$(PROJECT_NAME)" \
			--window-pos 200 120 \
			--window-size 600 400 \
			--icon-size 100 \
			--icon "$(PROJECT_NAME).app" 150 200 \
			--hide-extension "$(PROJECT_NAME).app" \
			--app-drop-link 450 200 \
			--background-color "FFFFFF" \
			"$(DMG_PATH)" \
			"$(PROD_BUILD_DIR)/dmg_temp/"; \
	else \
		echo "$(YELLOW)create-dmg not found. Install with: brew install create-dmg$(NC)"; \
		echo "$(BLUE)Creating simple DMG…$(NC)"; \
		hdiutil create -volname "$(PROJECT_NAME)" -srcfolder "$(PROD_BUILD_DIR)/dmg_temp" -ov -format UDZO "$(DMG_PATH)"; \
	fi
	@rm -rf "$(PROD_BUILD_DIR)/dmg_temp"
	@echo "$(BLUE)Signing DMG…$(NC)"
	codesign --force --sign "Developer ID Application" "$(DMG_PATH)" -v

notarize: ## Submit DMG for notarization (async - returns submission ID)
	@echo "$(BLUE)Submitting DMG for notarization…$(NC)"
	@if [ -z "$(APPLE_ID)" ] || [ -z "$(APPLE_PASSWORD)" ]; then \
		echo "$(RED)Error: APPLE_ID and APPLE_PASSWORD environment variables must be set$(NC)"; \
		exit 1; \
	fi
	@if [ ! -f "$(DMG_PATH)" ]; then \
		echo "$(RED)Error: DMG file not found at $(DMG_PATH)$(NC)"; \
		echo "$(YELLOW)Run 'make dmg' first to create the DMG$(NC)"; \
		exit 1; \
	fi
	@SUBMISSION_ID=$$(xcrun notarytool submit "$(DMG_PATH)" \
		--apple-id "$(APPLE_ID)" \
		--password "$(APPLE_PASSWORD)" \
		--team-id "$(DEVELOPMENT_TEAM)" \
		--output-format json | grep -o '"id":"[^"]*"' | cut -d'"' -f4); \
	if [ -n "$$SUBMISSION_ID" ]; then \
		echo "$(GREEN)Submission ID: $$SUBMISSION_ID$(NC)"; \
		echo "$$SUBMISSION_ID" > $(PROD_BUILD_DIR)/notarization-id.txt; \
		echo ""; \
		echo "$(YELLOW)Next steps:$(NC)"; \
		echo "  1. Check status: make notarize-status"; \
		echo "  2. Once approved, staple: make notarize-staple"; \
		echo ""; \
		echo "$(BLUE)Or check status directly:$(NC)"; \
		echo "  xcrun notarytool info $$SUBMISSION_ID --apple-id \"$(APPLE_ID)\" --password \"$(APPLE_PASSWORD)\" --team-id \"$(DEVELOPMENT_TEAM)\""; \
	else \
		echo "$(RED)Failed to submit for notarization$(NC)"; \
		exit 1; \
	fi

notarize-status: ## Check notarization status (use SUBMISSION_ID=xxx or reads from file)
	@echo "$(BLUE)Checking notarization status…$(NC)"
	@if [ -z "$(APPLE_ID)" ] || [ -z "$(APPLE_PASSWORD)" ]; then \
		echo "$(RED)Error: APPLE_ID and APPLE_PASSWORD environment variables must be set$(NC)"; \
		exit 1; \
	fi
	@if [ -z "$(SUBMISSION_ID)" ] && [ -f "$(PROD_BUILD_DIR)/notarization-id.txt" ]; then \
		SUBMISSION_ID=$$(cat $(PROD_BUILD_DIR)/notarization-id.txt); \
	fi; \
	if [ -z "$$SUBMISSION_ID" ]; then \
		echo "$(RED)Error: No SUBMISSION_ID provided and no saved ID found$(NC)"; \
		echo "$(YELLOW)Usage: make notarize-status SUBMISSION_ID=xxx$(NC)"; \
		exit 1; \
	fi; \
	echo "$(BLUE)Submission ID: $$SUBMISSION_ID$(NC)"; \
	xcrun notarytool info "$$SUBMISSION_ID" \
		--apple-id "$(APPLE_ID)" \
		--password "$(APPLE_PASSWORD)" \
		--team-id "$(DEVELOPMENT_TEAM)"

notarize-staple: ## Staple notarization ticket to DMG after approval
	@echo "$(BLUE)Stapling notarization ticket to DMG…$(NC)"
	@if [ ! -f "$(DMG_PATH)" ]; then \
		echo "$(RED)Error: DMG file not found at $(DMG_PATH)$(NC)"; \
		exit 1; \
	fi
	@echo "$(BLUE)Checking if DMG is notarized…$(NC)"
	@if xcrun stapler staple "$(DMG_PATH)"; then \
		echo "$(GREEN)Successfully stapled notarization ticket!$(NC)"; \
		echo "$(GREEN)DMG is ready for distribution: $(DMG_PATH)$(NC)"; \
		echo ""; \
		echo "$(BLUE)Verifying stapled DMG…$(NC)"; \
		spctl -a -t open --context context:primary-signature -v "$(DMG_PATH)" || true; \
	else \
		echo "$(RED)Failed to staple notarization ticket$(NC)"; \
		echo "$(YELLOW)Make sure notarization is complete with: make notarize-status$(NC)"; \
		exit 1; \
	fi

release: clean lint test dmg ## Full release build (clean, lint, test, archive, package, dmg)
	@echo "$(GREEN)Release build complete!$(NC)"
	@echo "$(GREEN)DMG ready at: $(DMG_PATH)$(NC)"
	@echo ""
	@echo "$(YELLOW)Next steps:$(NC)"
	@echo "  1. Set APPLE_ID and APPLE_PASSWORD environment variables"
	@echo "  2. Run 'make notarize' to submit DMG for notarization"
	@echo "  3. Run 'make notarize-status' to check notarization progress"
	@echo "  4. Run 'make notarize-staple' once notarization is approved"
	@echo "  5. Run 'make update-assets' to prepare the signed update feed"

.PHONY: update-assets
update-assets: ## Prepare the notarized DMG and signed appcast for GitHub Releases
	@bash Scripts/prepare_update_assets.sh "$(DMG_PATH)" "$(SPARKLE_BIN)" "$(PROD_BUILD_DIR)/github"

#===============================================================================
# MAC APP STORE TARGETS
#===============================================================================

appstore-archive: ## Create xcarchive for Mac App Store submission
	@echo "$(BLUE)Creating Mac App Store archive…$(NC)"
	@mkdir -p "$(PROD_BUILD_DIR)" "$(APPSTORE_PROJECT_DIR)"
	KIPPLE_USE_SPARKLE=NO xcodegen generate --project "$(APPSTORE_PROJECT_DIR)"
	xcodebuild -project "$(APPSTORE_PROJECT_DIR)/$(XCODE_PROJECT)" \
		-scheme $(SCHEME) \
		-configuration $(CONFIGURATION_RELEASE) \
		-archivePath $(APPSTORE_ARCHIVE_PATH) \
		-destination $(DESTINATION) \
		-allowProvisioningUpdates \
		-xcconfig Config/Version.xcconfig \
		KIPPLE_SOURCE_ROOT="$(CURDIR)" \
		DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) \
		APP_PRODUCT_BUNDLE_IDENTIFIER="$(PRODUCT_BUNDLE_IDENTIFIER)" \
		TEST_PRODUCT_BUNDLE_IDENTIFIER="$(TEST_BUNDLE_IDENTIFIER)" \
		CODE_SIGN_STYLE=Manual \
		CODE_SIGN_IDENTITY="$(APPLE_DISTRIBUTION_IDENTITY)" \
		OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime" \
		CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
		OTHER_SWIFT_FLAGS='$(inherited) $(SWIFT_PLUGIN_FLAGS) -D KIPPLE_APP_STORE' \
		archive
	@echo "$(GREEN)Archive created at: $(APPSTORE_ARCHIVE_PATH)$(NC)"
	$(MAKE) check-release-macos-version RELEASE_APP="$(APPSTORE_ARCHIVE_PATH)/Products/Applications/$(PROJECT_NAME).app"

appstore-export: appstore-archive ## Export signed .pkg for Mac App Store
	@echo "$(BLUE)Exporting .pkg for Mac App Store…$(NC)"
	@mkdir -p $(APPSTORE_EXPORT_DIR)
	@printf '%s\n' \
'<?xml version="1.0" encoding="UTF-8"?>' \
'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
'<plist version="1.0">' \
'<dict>' \
'	<key>method</key>' \
'	<string>app-store</string>' \
'	<key>teamID</key>' \
'	<string>$(DEVELOPMENT_TEAM)</string>' \
'	<key>signingStyle</key>' \
'	<string>manual</string>' \
'	<key>signingCertificate</key>' \
'	<string>$(APPLE_DISTRIBUTION_IDENTITY)</string>' \
'	<key>installerSigningCertificate</key>' \
'	<string>$(APPLE_INSTALLER_IDENTITY)</string>' \
'	<key>uploadBitcode</key>' \
'	<false/>' \
'	<key>uploadSymbols</key>' \
'	<true/>' \
'</dict>' \
'</plist>' \
	> $(APPSTORE_EXPORT_OPTIONS)
	xcodebuild -exportArchive \
		-archivePath $(APPSTORE_ARCHIVE_PATH) \
		-exportPath $(APPSTORE_EXPORT_DIR) \
		-exportOptionsPlist $(APPSTORE_EXPORT_OPTIONS) \
		-allowProvisioningUpdates
	@if [ -f "$(APPSTORE_PKG_PATH)" ]; then \
		echo "$(GREEN)App Store package ready at: $(APPSTORE_PKG_PATH)$(NC)"; \
	else \
		echo "$(RED)Error: Failed to export $(APPSTORE_PKG_PATH)$(NC)"; \
		exit 1; \
	fi

appstore-upload: ## Upload exported pkg to App Store Connect via altool
	@if [ ! -f "$(APPSTORE_PKG_PATH)" ]; then \
		echo "$(RED)Error: $(APPSTORE_PKG_PATH) not found. Run 'make appstore-export' first.$(NC)"; \
		exit 1; \
	fi
	@if [ -z "$(APP_STORE_CONNECT_APPLE_ID)" ] || [ -z "$(APP_STORE_CONNECT_PASSWORD)" ]; then \
		echo "$(RED)Error: APP_STORE_CONNECT_APPLE_ID and APP_STORE_CONNECT_PASSWORD must be set.$(NC)"; \
		exit 1; \
	fi
	@CMD="xcrun altool --upload-app --type macos --file \"$(APPSTORE_PKG_PATH)\" --apple-id \"$(APP_STORE_CONNECT_APPLE_ID)\" --password \"$(APP_STORE_CONNECT_PASSWORD)\""; \
	if [ -n "$(APP_STORE_CONNECT_PROVIDER)" ]; then \
		CMD="$$CMD --asc-provider \"$(APP_STORE_CONNECT_PROVIDER)\""; \
	fi; \
	echo "$(BLUE)Uploading $(APPSTORE_PKG_PATH) to App Store Connect…$(NC)"; \
	/bin/bash -c "$$CMD"

appstore: clean lint test appstore-export ## Clean, lint, test, and export Mac App Store package
	@echo "$(GREEN)Mac App Store export completed: $(APPSTORE_PKG_PATH)$(NC)"
	@echo "$(YELLOW)Next: configure metadata in App Store Connect, then run 'make appstore-upload'.$(NC)"

#===============================================================================
# UTILITIES
#===============================================================================

clean: ## Clean build artifacts
	@echo "$(BLUE)Cleaning build artifacts…$(NC)"
	@if [ -f "$(XCODE_PROJECT)/project.pbxproj" ]; then \
		xcodebuild -project $(XCODE_PROJECT) -scheme $(SCHEME) clean; \
	fi

clean-all: clean ## Clean all artifacts including caches
	@echo "$(BLUE)Cleaning all artifacts…$(NC)"
	@rm -rf $(BUILD_DIR)
	@rm -rf ~/Library/Developer/Xcode/DerivedData/$(PROJECT_NAME)-*

clean-dev: ## Clean development build artifacts
	@echo "$(BLUE)Cleaning development build…$(NC)"
	@rm -rf $(DEV_BUILD_DIR)

clean-release: ## Clean release build artifacts
	@echo "$(BLUE)Cleaning release build…$(NC)"
	@rm -rf $(PROD_BUILD_DIR)

version: ## Show current version information
	@echo "$(BLUE)Version Information:$(NC)"
	@echo "Project: $(PROJECT_NAME)"
	@echo "Version: $(VERSION)"
	@echo "Build: $(BUILD_NUMBER)"
	@echo "Team ID: $(DEVELOPMENT_TEAM)"
	@echo "Git commit: $(shell git rev-parse --short HEAD 2>/dev/null || echo "N/A")"
	@echo "Git branch: $(shell git branch --show-current 2>/dev/null || echo "N/A")"

status: ## Show project status
	@echo "$(BLUE)Project Status:$(NC)"
	@echo ""
	@echo "$(YELLOW)Git status:$(NC)"
	@git status --short || echo "Not a git repository"
	@echo ""
	@echo "$(YELLOW)Build artifacts:$(NC)"
	@ls -la $(BUILD_DIR) 2>/dev/null || echo "No build artifacts"
	@echo ""
	@echo "$(YELLOW)Development Team:$(NC)"
	@echo "$(DEVELOPMENT_TEAM)"
	@echo ""
	@echo "$(YELLOW)Installed version:$(NC)"
	@if [ -d "/Applications/$(PROJECT_NAME).app" ]; then \
		defaults read "/Applications/$(PROJECT_NAME).app/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo "Cannot read version"; \
	else \
		echo "Not installed"; \
	fi

#===============================================================================
# VERSION MANAGEMENT
#===============================================================================

show-version: ## Show version from xcconfig files
	@echo "$(BLUE)Version from xcconfig:$(NC)"
	@awk -F= '/^MARKETING_VERSION / {gsub(/[[:space:]]/, "", $$2); print "Marketing Version: " $$2} \
		/^CURRENT_PROJECT_VERSION / {gsub(/[[:space:]]/, "", $$2); print "Build Number: " $$2}' Config/Version.xcconfig

bump-version: ## Update version (usage: make bump-version VERSION=2.0.6)
	@if [ -n "$(NEW_VERSION)" ]; then \
		echo "$(RED)Error: Use VERSION=<value> instead of NEW_VERSION$(NC)"; \
		exit 1; \
	fi
	@if [ -z "$(VERSION)" ]; then \
		echo "$(RED)Error: VERSION not specified$(NC)"; \
		echo "Usage: make bump-version VERSION=2.0.6"; \
		exit 1; \
	fi
	@./Scripts/update_version.sh $(VERSION)
	@$(MAKE) generate

bump-build: ## Increment build number only
	@./Scripts/update_version.sh --build-only

.PHONY: mcpb
MCP_HELPER ?= build/release/Kipple.app/Contents/Helpers/KippleMCP
mcpb: ## Package a signed MCP helper without credentials
	python3 Scripts/package_mcpb.py --helper "$(MCP_HELPER)"
