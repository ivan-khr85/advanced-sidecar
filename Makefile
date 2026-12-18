APP := build/Advanced Sidecar.app
INSTALLED := /Applications/Advanced Sidecar.app
VERSION := $(shell plutil -extract CFBundleShortVersionString raw Info.plist)
BUILD := $(shell plutil -extract CFBundleVersion raw Info.plist)

# For releases only: the Apple Developer team that signs them.
TEAM := 8LL664FYD7
ARCHIVE := build/Advanced Sidecar.xcarchive
ZIP := build/AdvancedSidecar-$(VERSION).zip
DMG := build/AdvancedSidecar-$(VERSION).dmg

.PHONY: app install test archive dist dmg clean

app:
	swift build -c release $(ARCHS)
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp Info.plist "$(APP)/Contents/"
	cp icon/AppIcon.icns "$(APP)/Contents/Resources/"
	cp "$$(swift build -c release $(ARCHS) --show-bin-path)/AdvancedSidecar" "$(APP)/Contents/MacOS/"
	codesign --force --options runtime --sign - "$(APP)"

install: app
	killall AdvancedSidecar 2>/dev/null || true
	rm -rf "$(INSTALLED)"
	cp -R "$(APP)" "$(INSTALLED)"
	open "$(INSTALLED)"

test:
	swift test

archive: ARCHS := --arch arm64 --arch x86_64
archive: app
	rm -rf "$(ARCHIVE)"
	mkdir -p "$(ARCHIVE)/Products/Applications"
	cp -R "$(APP)" "$(ARCHIVE)/Products/Applications/"
	plutil -create xml1 "$(ARCHIVE)/Info.plist"
	plutil -insert ArchiveVersion -integer 2 "$(ARCHIVE)/Info.plist"
	plutil -insert Name -string "Advanced Sidecar" "$(ARCHIVE)/Info.plist"
	plutil -insert SchemeName -string AdvancedSidecar "$(ARCHIVE)/Info.plist"
	plutil -insert CreationDate -date "$$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(ARCHIVE)/Info.plist"
	plutil -insert ApplicationProperties -json '{"ApplicationPath": "Applications/Advanced Sidecar.app", \
		"Architectures": ["arm64", "x86_64"], "CFBundleIdentifier": "io.github.ivan-khr85.advanced-sidecar", \
		"CFBundleShortVersionString": "$(VERSION)", "CFBundleVersion": "$(BUILD)", "Team": "$(TEAM)"}' "$(ARCHIVE)/Info.plist"

# The signed and notarized app for a GitHub release, as a disk image and a zip.
dist: archive
	rm -rf build/notarized "$(ZIP)" build/SHA256SUMS build/export.plist
	plutil -create xml1 build/export.plist
	plutil -insert method -string developer-id build/export.plist
	plutil -insert destination -string upload build/export.plist
	plutil -insert signingStyle -string automatic build/export.plist
	plutil -insert teamID -string $(TEAM) build/export.plist
	xcodebuild -exportArchive -archivePath "$(ARCHIVE)" -exportOptionsPlist build/export.plist -allowProvisioningUpdates
	@echo "Waiting for Apple to notarize the app, at most 30 minutes"
	@for attempt in $$(seq 60); do \
		xcodebuild -exportNotarizedApp -archivePath "$(ARCHIVE)" -exportPath build/notarized >build/notarize.log 2>&1 && break; \
		sleep 30; \
	done
	xcrun stapler validate "build/notarized/Advanced Sidecar.app"
	ditto -c -k --keepParent "build/notarized/Advanced Sidecar.app" "$(ZIP)"
	$(MAKE) dmg
	cd build && shasum -a 256 "$(notdir $(DMG))" "$(notdir $(ZIP))" > SHA256SUMS

# hdiutil create is deprecated in macOS 27, but its successor, diskutil image create, leaves .DS_Store out.
dmg:
	rm -rf build/dmg "$(DMG)"
	mkdir -p build/dmg
	ditto "build/notarized/Advanced Sidecar.app" "build/dmg/Advanced Sidecar.app"
	ln -s /Applications build/dmg/Applications
	cp dmg/background.tiff build/dmg/.background.tiff
	cp dmg/DS_Store build/dmg/.DS_Store
	hdiutil create -volname "Advanced Sidecar" -srcfolder build/dmg -fs HFS+ -format UDZO "$(DMG)"

clean:
	rm -rf .build build
