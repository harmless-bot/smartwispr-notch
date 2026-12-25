.DEFAULT_GOAL := help

APP_NAME     := SmartWispr
DEBUG_APP    := .build/debug/$(APP_NAME).app
RELEASE_APP  := .build/release/$(APP_NAME).app
INSTALL_APP  := /Applications/$(APP_NAME).app
DMG_OUT      := dist/$(APP_NAME)-1.1.0.dmg

.PHONY: help build release run install test dmg notchmod install-notchmod clean

help: ## Show available targets
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / {printf "  %-10s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

build: ## Build debug .app bundle
	./scripts/build-app.sh debug

release: ## Build release .app bundle
	./scripts/build-app.sh release

run: build ## Build debug app, stop any running instance, and launch it
	-pkill -x $(APP_NAME) >/dev/null 2>&1 || true
	open $(DEBUG_APP)

install: release ## Build release app, install to /Applications, and launch it
	-pkill -x $(APP_NAME) >/dev/null 2>&1 || true
	rm -rf $(INSTALL_APP)
	ditto $(RELEASE_APP) $(INSTALL_APP)
	open $(INSTALL_APP)

test: ## Run Swift test suite
	swift test

dmg: release ## Build release app and package it into a DMG installer
	./scripts/create-dmg.sh $(RELEASE_APP) $(DMG_OUT)

MOD_OUT      := dist/$(APP_NAME).notchmod
MOD_DIR      := $(HOME)/Library/Application Support/SmartNotch/Modules

notchmod: release ## Build the SmartNotch mod into dist/SmartWispr.notchmod (and a zip)
	rm -rf $(MOD_OUT) dist/$(APP_NAME).notchmod.zip
	mkdir -p dist
	cp -R notchmod/$(APP_NAME).notchmod $(MOD_OUT)
	rm -rf $(MOD_OUT)/server/__pycache__
	cp $(RELEASE_APP)/Contents/MacOS/$(APP_NAME) $(MOD_OUT)/server/smartwispr-engine
	chmod +x $(MOD_OUT)/server/smartwispr-engine $(MOD_OUT)/server/run.py
	cd dist && ditto -c -k --keepParent $(APP_NAME).notchmod $(APP_NAME).notchmod.zip

install-notchmod: notchmod ## Build the mod and copy it into SmartNotch's Modules folder
	rm -rf "$(MOD_DIR)/$(APP_NAME).notchmod"
	ditto $(MOD_OUT) "$(MOD_DIR)/$(APP_NAME).notchmod"

clean: ## Remove build artifacts and packaged output
	rm -rf .build dist
