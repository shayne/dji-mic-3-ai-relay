APP := build/Mic Relay.app
CONTENTS := $(APP)/Contents
ICONSET := build/AppIcon.iconset
SOURCES := $(wildcard Sources/*.swift)
ARCHS ?= $(shell uname -m)
SWIFT := xcrun swiftc -swift-version 5
SIGN_IDENTITY ?= -
TIMESTAMP = $(if $(filter -,$(SIGN_IDENTITY)),--timestamp=none,--timestamp)

.PHONY: all test clean
all: $(addprefix build/MicRelay-,$(ARCHS)) build/AppIcon.icns
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp Info.plist "$(CONTENTS)/"
	cp LICENSE build/AppIcon.icns "$(CONTENTS)/Resources/"
	xcrun lipo -create $(addprefix build/MicRelay-,$(ARCHS)) -output "$(CONTENTS)/MacOS/MicRelay"
	codesign --force --options runtime $(TIMESTAMP) --sign "$(SIGN_IDENTITY)" "$(APP)"
	codesign --verify --strict "$(APP)"

build/MicRelay-%: $(SOURCES) Makefile
	mkdir -p build
	$(SWIFT) -module-name MicRelay -O -target $*-apple-macos14.0 $(SOURCES) -o $@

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
