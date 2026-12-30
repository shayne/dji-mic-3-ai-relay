APP := build/Mic Relay.app
CONTENTS := $(APP)/Contents
ICONSET := build/AppIcon.iconset
SOURCES := $(wildcard Sources/*.swift)
ARCHS ?= $(shell uname -m)
SWIFT := xcrun swiftc -swift-version 5
SPARKLE := build/sparkle
FRAMEWORKS := $(SPARKLE)/Sparkle.xcframework/macos-arm64_x86_64
SIGN_IDENTITY ?= -
TIMESTAMP = $(if $(filter -,$(SIGN_IDENTITY)),--timestamp=none,--timestamp)

SIGN := codesign --force --options runtime $(TIMESTAMP) --sign "$(SIGN_IDENTITY)"
FRAMEWORK := $(CONTENTS)/Frameworks/Sparkle.framework

.PHONY: all test clean
all: $(addprefix build/MicRelay-,$(ARCHS)) build/AppIcon.icns
	rm -rf "$(APP)"
	mkdir -p "$(CONTENTS)/Frameworks" "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp Info.plist "$(CONTENTS)/"
	cp LICENSE build/AppIcon.icns "$(CONTENTS)/Resources/"
	xcrun lipo -create $(addprefix build/MicRelay-,$(ARCHS)) -output "$(CONTENTS)/MacOS/MicRelay"
	ditto "$(FRAMEWORKS)/Sparkle.framework" "$(FRAMEWORK)"
	cp $(SPARKLE)/LICENSE "$(CONTENTS)/Resources/Sparkle-LICENSE"
	@set -e; for part in Autoupdate Updater.app XPCServices/Downloader.xpc XPCServices/Installer.xpc; do 		$(SIGN) "$(FRAMEWORK)/Versions/B/$$part"; 	done
	$(SIGN) "$(FRAMEWORK)"
	$(SIGN) "$(APP)"
	codesign --verify --deep --strict --all-architectures "$(APP)"

$(SPARKLE)/.ready: Makefile
	mkdir -p $(SPARKLE)
	curl -fsSL --retry 3 https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip -o $(SPARKLE)/Sparkle.zip
	echo "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628  $(SPARKLE)/Sparkle.zip" | shasum -a 256 -c -
	ditto -xk $(SPARKLE)/Sparkle.zip $(SPARKLE)
	touch $@

build/MicRelay-%: $(SOURCES) Makefile $(SPARKLE)/.ready
	mkdir -p build
	$(SWIFT) -F $(FRAMEWORKS) -Xlinker -rpath -Xlinker @executable_path/../Frameworks -module-name MicRelay -O -target $*-apple-macos14.0 $(SOURCES) -o $@

build/AppIcon.icns: Assets/AppIcon.png Makefile
	mkdir -p $(ICONSET)
	@set -e; for size in 16 32 128 256 512; do \
		name="$(ICONSET)/icon_$${size}x$${size}"; \
		sips -z $$size $$size "$<" --out "$$name.png" >/dev/null; \
		sips -z $$((size*2)) $$((size*2)) "$<" --out "$$name@2x.png" >/dev/null; \
	done
	iconutil -c icns $(ICONSET) -o $@

test: build/tests
	./build/tests

build/tests: $(filter-out Sources/main.swift,$(SOURCES)) Tests/main.swift
	mkdir -p build
	$(SWIFT) $^ -o $@

clean:
	rm -rf build
