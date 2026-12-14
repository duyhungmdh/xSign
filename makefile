NAME := Ksign
APPNAME := xSign
PLATFORM := iphoneos
SCHEMES := Ksign
TMP := $(TMPDIR)/$(NAME)
STAGE := $(TMP)/stage
EXT = $(STAGE)/Payload/$(APPNAME).app/PlugIns/XSignShare.appex
APP := $(TMP)/Build/Products/Release-$(PLATFORM)

.PHONY: all clean $(SCHEMES)

all: $(SCHEMES)

clean:
	rm -rf "$(TMP)"
	rm -rf packages
	rm -rf Payload

deps:
	rm -rf deps || true
	mkdir -p deps
	curl -L -o deps/server.crt https://backloop.dev/backloop.dev-cert.crt || true
	curl -L -o deps/server.key1 https://backloop.dev/backloop.dev-key.part1.pem || true
	curl -L -o deps/server.key2 https://backloop.dev/backloop.dev-key.part2.pem || true
	cat deps/server.key1 deps/server.key2 > deps/server.pem 2>/dev/null || true
	rm -f deps/server.key1 deps/server.key2
	echo "*.backloop.dev" > deps/commonName.txt

$(SCHEMES): deps
	xcodebuild \
	    -project Ksign.xcodeproj \
	    -scheme "$@" \
	    -configuration Release \
	    -arch arm64 \
	    -sdk $(PLATFORM) \
	    -derivedDataPath $(TMP) \
	    -skipPackagePluginValidation \
	    CODE_SIGNING_ALLOWED=NO \
	    ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO

	rm -rf Payload
	rm -rf "$(STAGE)/"
	mkdir -p "$(STAGE)/Payload"

	mv "$(APP)/$(APPNAME).app" "$(STAGE)/Payload/$(APPNAME).app"

	# xSign v2.0.1: biên dịch Share Extension và đặt vào PlugIns
	mkdir -p "$(EXT)"
	xcrun -sdk $(PLATFORM) swiftc \
	    -target arm64-apple-ios16.0 \
	    -swift-version 5 -O -parse-as-library \
	    -module-name XSignShare -emit-executable \
	    -Xlinker -e -Xlinker _NSExtensionMain \
	    -o "$(EXT)/XSignShare" \
	    ShareExtension/ShareViewController.swift
	cp ShareExtension/Info.plist "$(EXT)/Info.plist"
	cp ShareExtension/xsign-intro.mp4 "$(EXT)/xsign-intro.mp4"

	chmod -R 0755 "$(STAGE)/Payload/$(APPNAME).app"
	codesign --force --sign - --timestamp=none "$(EXT)"
	codesign --force --sign - --timestamp=none "$(STAGE)/Payload/$(APPNAME).app"

	cp deps/* "$(STAGE)/Payload/$(APPNAME).app/" || true

	rm -rf "$(STAGE)/Payload/$(APPNAME).app/_CodeSignature" "$(EXT)/_CodeSignature"
	ln -sf "$(STAGE)/Payload" Payload
	
	mkdir -p packages
	zip -r9 "packages/$(APPNAME).ipa" Payload