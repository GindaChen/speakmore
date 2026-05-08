#!/bin/bash
set -e

# Kill any running instance first
pkill -x Speakmore 2>/dev/null && sleep 0.5 || true

# --reset-onboarding: clear the onboarding flag so it shows again
if [[ "$1" == "--reset-onboarding" || "$1" == "-r" ]]; then
    echo "Resetting onboarding flag..."
    defaults delete com.speakmore.app onboardingComplete 2>/dev/null || true
fi

echo "Building Speakmore (debug)..."
# Use xcodebuild instead of `swift build` — the SPM CLI has a known
# incompatibility with KeyboardShortcuts 2.x on Swift 6.2+ toolchains
# (UserDefaults.standard / NotificationCenter.default not found).
xcodebuild build -scheme Speakmore -destination 'platform=macOS' \
    -configuration Debug \
    -quiet

# Locate the built product in DerivedData
EXECUTABLE=$(find ~/Library/Developer/Xcode/DerivedData/macos-*/Build/Products/Debug/Speakmore \
    -maxdepth 0 -type f 2>/dev/null | head -1)

if [[ ! -x "$EXECUTABLE" ]]; then
    echo "Error: Cannot find Speakmore executable in DerivedData"
    exit 1
fi

echo "Launching ${EXECUTABLE}..."
"$EXECUTABLE"
