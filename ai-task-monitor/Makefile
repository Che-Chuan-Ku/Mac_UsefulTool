APP := build/AITaskMonitor.app
INSTALL_DIR := $(HOME)/Applications
INSTALL_APP := $(INSTALL_DIR)/AITaskMonitor.app
INSTALL_TMP := $(INSTALL_DIR)/.AITaskMonitor.app.new

# Central knobs. The bundle id is the only place it is defined (Support/Info.plist carries the
# same default and `make app` rewrites it from BUNDLE_ID); permission grants on the author's
# machine are bound to the default, so do not change it casually.
VERSION ?= 0.1.0
BUNDLE_ID ?= local.aitaskmonitor.app
# Fixed self-signed identity (login keychain) so Accessibility grants survive rebuilds.
# To move to a paid account, change only this value, e.g.
#   SIGN_ID="Developer ID Application: Your Name (TEAMID)"
SIGN_ID ?= AITaskMonitor Local Signing
BUILD_NUMBER ?= 1
DIST_DIR := build/dist
ZIP := $(DIST_DIR)/AITaskMonitor-$(VERSION).zip

.PHONY: build test app run clean install uninstall dist

build:
	swift build -c release

test:
	swift test

app: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/AITaskMonitor $(APP)/Contents/MacOS/AITaskMonitor
	cp .build/release/aitm-hook $(APP)/Contents/MacOS/aitm-hook
	cp Support/Info.plist $(APP)/Contents/Info.plist
	plutil -replace CFBundleIdentifier -string '$(BUNDLE_ID)' $(APP)/Contents/Info.plist
	plutil -replace CFBundleShortVersionString -string '$(VERSION)' $(APP)/Contents/Info.plist
	plutil -replace CFBundleVersion -string '$(BUILD_NUMBER)' $(APP)/Contents/Info.plist
	@id='$(SIGN_ID)'; \
	if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$$id\""; then \
	  :; \
	else \
	  echo "WARNING: signing identity '$$id' not found in keychain; falling back to ad-hoc (Accessibility grant will not persist)"; \
	  id=-; \
	fi; \
	codesign --force --sign "$$id" $(APP)/Contents/MacOS/aitm-hook && \
	codesign --force --sign "$$id" $(APP)
	@# FUTURE (Developer ID): sign with `--options runtime --timestamp` (hardened runtime) in the two
	@# codesign calls above once SIGN_ID is a Developer ID Application identity.
	codesign -dvv $(APP) 2>&1 | grep -E 'Identifier|Signature|Authority'

run: app
	open $(APP)

# Gapless install: copy next to the target under a temp name, then atomically swap the two
# directories with renamex_np(RENAME_SWAP), so the hook path exists at every instant.
# First install (no target yet) is a plain rename. A running app is not touched; restart it manually.
install: app
	mkdir -p $(INSTALL_DIR)
	rm -rf $(INSTALL_TMP)
	cp -R $(APP) $(INSTALL_TMP)
	if [ -e $(INSTALL_APP) ]; then \
	  python3 -c 'import ctypes,sys; l=ctypes.CDLL(None,use_errno=True); sys.exit(0 if l.renamex_np(sys.argv[1].encode(),sys.argv[2].encode(),2)==0 else 1)' $(INSTALL_TMP) $(INSTALL_APP) && rm -rf $(INSTALL_TMP); \
	else mv $(INSTALL_TMP) $(INSTALL_APP); fi
	@echo "Installed $(INSTALL_APP). Restart the app if it is running."

# Removes only the installed app.
uninstall:
	rm -rf $(INSTALL_APP) $(INSTALL_TMP)

# Release zip for sharing. Not notarized: recipients must allow the app once in
# System Settings > Privacy & Security (see README).
# FUTURE (notarization), after the `app` step and before `ditto`:
#   1. ditto -c -k --keepParent $(APP) build/notarize.zip
#   2. xcrun notarytool submit build/notarize.zip --keychain-profile <profile> --wait
#   3. xcrun stapler staple $(APP)
# This needs SIGN_ID to be a Developer ID Application identity with hardened runtime.
dist: app
	rm -rf $(DIST_DIR)
	mkdir -p $(DIST_DIR)
	ditto -c -k --keepParent $(APP) $(ZIP)
	@echo "$(ZIP)"
	@shasum -a 256 $(ZIP)

clean:
	rm -rf .build build
