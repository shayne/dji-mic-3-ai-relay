APP := build/Mic Relay.app
CONTENTS := $(APP)/Contents
SOURCES := $(wildcard Sources/*.swift)
ARCHS ?= $(shell uname -m)
SWIFT := xcrun swiftc -swift-version 5 -import-objc-header Sources/ReceiverUSB.h -framework IOKit
SPARKLE := build/sparkle
FRAMEWORKS := $(SPARKLE)/Sparkle.xcframework/macos-arm64_x86_64
SIGN_IDENTITY ?= -
TIMESTAMP = $(if $(filter -,$(SIGN_IDENTITY)),--timestamp=none,--timestamp)

SIGN := codesign --force --options runtime $(TIMESTAMP) --sign "$(SIGN_IDENTITY)"
FRAMEWORK := $(CONTENTS)/Frameworks/Sparkle.framework

.PHONY: all test clean
all: $(addprefix build/MicRelay-,$(ARCHS))
	rm -rf "$(APP)"
	mkdir -p "$(CONTENTS)/Frameworks" "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp Info.plist "$(CONTENTS)/"
	cp LICENSE "$(CONTENTS)/Resources/"
	# Keep asset compiler services from inheriting the Actions runner's log pipes.
	xcrun actool --compile "$(CURDIR)/$(CONTENTS)/Resources" --app-icon AppIcon \
		--platform macosx --target-device mac --minimum-deployment-target 14.0 \
		--output-partial-info-plist "$(CURDIR)/build/icon-info.plist" "$(CURDIR)/Assets/AppIcon.icon" \
		</dev/null >build/actool.log 2>&1 || { cat build/actool.log; exit 1; }
	/usr/libexec/PlistBuddy -c 'Merge build/icon-info.plist' "$(CONTENTS)/Info.plist"
	xcrun lipo -create $(addprefix build/MicRelay-,$(ARCHS)) -output "$(CONTENTS)/MacOS/MicRelay"
	ditto "$(FRAMEWORKS)/Sparkle.framework" "$(FRAMEWORK)"
	cp $(SPARKLE)/LICENSE "$(CONTENTS)/Resources/Sparkle-LICENSE"
	@set -e; for part in Autoupdate Updater.app XPCServices/Downloader.xpc XPCServices/Installer.xpc; do 		$(SIGN) "$(FRAMEWORK)/Versions/B/$$part"; 	done
	$(SIGN) "$(FRAMEWORK)"
	$(SIGN) "$(APP)"
	codesign --verify --deep --strict --all-architectures "$(APP)"
	@echo "Verified $(APP)"

$(SPARKLE)/.ready: Makefile
	mkdir -p $(SPARKLE)
	curl -fsSL --retry 3 https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip -o $(SPARKLE)/Sparkle.zip
	echo "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628  $(SPARKLE)/Sparkle.zip" | shasum -a 256 -c -
	ditto -xk $(SPARKLE)/Sparkle.zip $(SPARKLE)
	touch $@

build/ReceiverUSB-%.o: Sources/ReceiverUSB.c Sources/ReceiverUSB.h
	mkdir -p build
	xcrun clang -O2 -Wall -target $*-apple-macos14.0 -c $< -o $@

build/MicRelay-%: build/ReceiverUSB-%.o $(SOURCES) Makefile $(SPARKLE)/.ready
	mkdir -p build
	$(SWIFT) -F $(FRAMEWORKS) -Xlinker -rpath -Xlinker @executable_path/../Frameworks -module-name MicRelay -O -target $*-apple-macos14.0 $(SOURCES) $< -o $@

test: build/tests
	./build/tests

build/tests: $(filter-out Sources/main.swift,$(SOURCES)) Tests/main.swift build/ReceiverUSB-$(shell uname -m).o
	mkdir -p build
	$(SWIFT) $^ -o $@

clean:
	rm -rf build
