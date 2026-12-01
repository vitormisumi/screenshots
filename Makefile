DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

XCODEBUILD ?= xcodebuild
XCODEGEN ?= xcodegen

SCHEME := Screenshots
PROJECT := Screenshots.xcodeproj
CONFIG := Debug
DERIVED := build
BUILD_APP := $(DERIVED)/Build/Products/$(CONFIG)/Screenshots.app
INSTALL_APP := /Applications/Screenshots.app

# A stable local identity makes Screen Recording permission stick across
# rebuilds. Fall back to ad-hoc signing when it has not been created yet.
SIGN_IDENTITY := $(shell security find-identity -v -p codesigning 2>/dev/null | grep -q "Screenshots Local" && echo "Screenshots Local" || echo "-")

.PHONY: all project icon build test run install clean

all: build

project:
	$(XCODEGEN) generate

icon:
	swift scripts/make-icon.swift

build: project
	$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG) -derivedDataPath $(DERIVED) build

test: project
	pkill -x Screenshots || true
	$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG) -derivedDataPath $(DERIVED) -destination 'platform=macOS' test

run: build
	open "$(BUILD_APP)"

install: build
	pkill -x Screenshots || true
	rm -rf "$(INSTALL_APP)"
	ditto "$(BUILD_APP)" "$(INSTALL_APP)"
	codesign --force --sign "$(SIGN_IDENTITY)" "$(INSTALL_APP)"
	@echo "Installed $(INSTALL_APP) (signing identity: $(SIGN_IDENTITY))"
	open "$(INSTALL_APP)"

clean:
	rm -rf "$(DERIVED)"
