#!/bin/bash
set -e

# Build the app in release mode
echo "Building Speakmore..."
swift build -c release

# Path to the compiled binary
BINARY_PATH=".build/release/Speakmore"

if [ ! -f "$BINARY_PATH" ]; then
    echo "Error: Binary not found at $BINARY_PATH"
    exit 1
fi

echo "Installing Speakmore to ~/Applications..."
# We wrap the binary in a standard .app package structure so it feels native
APP_DIR="$HOME/Applications/Speakmore.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

# Create the bundle structure (in-place update to preserve Accessibility trust)
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# Kill running instance before overwriting binary
pkill -x Speakmore 2>/dev/null && sleep 0.5 || true

# Copy the binary (overwrite in-place)
cp -f "$BINARY_PATH" "$MACOS_DIR/Speakmore"

# Copy app icon
if [ -f "Sources/Speakmore/Resources/AppIcon.icns" ]; then
    cp "Sources/Speakmore/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
    echo "App icon copied ✓"
fi

# Create a minimal Info.plist
cat <<EOF > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>Speakmore</string>
	<key>CFBundleIdentifier</key>
	<string>com.speakmore.app</string>
	<key>CFBundleName</key>
	<string>Speakmore</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSMicrophoneUsageDescription</key>
	<string>Speakmore needs microphone access to transcribe your speech.</string>
</dict>
</plist>
EOF

# Optional: if you have an Info.plist in the Sources directory, use that instead
if [ -f "Sources/Speakmore/Info.plist" ]; then
    cp "Sources/Speakmore/Info.plist" "$CONTENTS_DIR/Info.plist"
elif [ -f "Sources/Speakmore/App/Info.plist" ]; then
    cp "Sources/Speakmore/App/Info.plist" "$CONTENTS_DIR/Info.plist"
fi

# Sign with Apple Development certificate for stable TCC identity.
# This uses the real cert from Keychain so Accessibility trust persists across rebuilds.
# (Ad-hoc signing with '-' changes identity every build — see LESSONS.md)
codesign --force --sign "Apple Development: mikey307@gmail.com (F5YGAV4LF2)" --deep "$APP_DIR"
echo "Code signed (Apple Development) ✓"

echo "Installation complete!"
echo "You can now launch Speakmore from your user Applications folder (~/Applications)."
echo "Note: You may need to grant Microphone and Accessibility permissions on first launch."
