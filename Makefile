APP := build/ReadAlong.app
BIN := .build/release/ReadAlong
ICON_SRC := Support/AppIcon.png
ICON := Support/AppIcon.icns

.PHONY: build debug test icon app run clean

# Release build for all targets (ReadAlong app, readalong-cli, ReadAlongCore)
build:
	swift build -c release

# Debug build
debug:
	swift build

# Unit tests + optional sample integration tests (configured via environment variables)
test:
	swift test

# Generate multi-resolution Retina .icns from Support/AppIcon.png
icon: $(ICON)

$(ICON): $(ICON_SRC)
	@tmp=$$(mktemp -d); \
	trap 'rm -rf "$$tmp"' EXIT; \
	iconset="$$tmp/AppIcon.iconset"; \
	mkdir -p "$$iconset"; \
	/usr/bin/sips -z 16 16     $(ICON_SRC) --out "$$iconset/icon_16x16.png" >/dev/null && \
	/usr/bin/sips -z 32 32     $(ICON_SRC) --out "$$iconset/icon_16x16@2x.png" >/dev/null && \
	/usr/bin/sips -z 32 32     $(ICON_SRC) --out "$$iconset/icon_32x32.png" >/dev/null && \
	/usr/bin/sips -z 64 64     $(ICON_SRC) --out "$$iconset/icon_32x32@2x.png" >/dev/null && \
	/usr/bin/sips -z 128 128   $(ICON_SRC) --out "$$iconset/icon_128x128.png" >/dev/null && \
	/usr/bin/sips -z 256 256   $(ICON_SRC) --out "$$iconset/icon_128x128@2x.png" >/dev/null && \
	/usr/bin/sips -z 256 256   $(ICON_SRC) --out "$$iconset/icon_256x256.png" >/dev/null && \
	/usr/bin/sips -z 512 512   $(ICON_SRC) --out "$$iconset/icon_256x256@2x.png" >/dev/null && \
	/usr/bin/sips -z 512 512   $(ICON_SRC) --out "$$iconset/icon_512x512.png" >/dev/null && \
	/usr/bin/sips -z 1024 1024 $(ICON_SRC) --out "$$iconset/icon_512x512@2x.png" >/dev/null && \
	/usr/bin/iconutil -c icns "$$iconset" -o $(ICON)

# Package a double-clickable local .app bundle (development-signed, non-sandboxed)
app: build $(ICON)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(BIN) $(APP)/Contents/MacOS/ReadAlong
	cp Support/Info.plist $(APP)/Contents/Info.plist
	cp $(ICON) $(APP)/Contents/Resources/AppIcon.icns
	touch $(APP)

# Package and launch ReadAlong.app
run: app
	open $(APP)

clean:
	rm -rf $(APP) .build $(ICON)
