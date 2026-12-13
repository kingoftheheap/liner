.PHONY: bootstrap gen build test test-app test-all test-app-clean test-all-clean run fmt strings package clean

# Build & vendor TagLib as a static lib into Vendor/ (run once / on version bump).
bootstrap: ; ./scripts/bootstrap.sh

# Regenerate Liner.xcodeproj from project.yml.
gen: ; ./scripts/gen.sh

# Generate the project + build the app (arm64, macOS).
build: ; ./scripts/build.sh

# Run the portable logic tests (MetaCore + TagKit) via SwiftPM.
test: ; ./scripts/test.sh

# Run the app-level integration tests (LibraryModel end-to-end) via xcodebuild.
test-app: ; ./scripts/test-app.sh

# Run both test suites.
test-all: test test-app

# Discard Xcode's derived data for this project, then run the app tests.
#
# Incremental xcodebuild runs can pass against stale derived data while a clean
# build fails — this hid a Swift 6 actor-isolation error in the app test target
# until CI caught it (M7c, PR #31). Note `make clean` does NOT cover this: Xcode
# caches under ~/Library/Developer/Xcode/DerivedData/Liner-*, not ./DerivedData.
test-app-clean: ; rm -rf "$$HOME/Library/Developer/Xcode/DerivedData/Liner-"* && ./scripts/test-app.sh

# Both suites, with the app tests built from scratch. This is the gate before
# opening a PR or merging — CI builds clean, so this is what CI will see.
test-all-clean: test test-app-clean

# Build and launch the app.
run: build ; open "$$(xcodebuild -project Liner.xcodeproj -scheme Liner -showBuildSettings 2>/dev/null | awk '/ CODESIGNING_FOLDER_PATH /{print $$3}')"

# Format all Swift sources.
fmt: ; swiftformat .

# Update App/Resources/Localizable.xcstrings from the interface text in the code (NFR-04).
# Command-line builds don't do this (only the Xcode editor does), so run it after adding or
# changing interface text, and commit the catalog. Entries no longer in the code are
# dropped; translator comments and the plural entries are kept. The export itself lands
# in DerivedData/Localizations (git-ignored).
strings: gen
	xcodebuild -exportLocalizations -project Liner.xcodeproj -scheme Liner \
		-localizationPath DerivedData/Localizations -exportLanguage en \
		-derivedDataPath DerivedData >/dev/null
	@echo "Updated App/Resources/Localizable.xcstrings"

# Ad-hoc sign + package a .dmg (M8).
package: ; ./scripts/package.sh

# Remove all generated/derived artifacts.
clean: ; rm -rf .build DerivedData Liner.xcodeproj Vendor/taglib Packages/Core/.build
