#!/usr/bin/env bash
# Generates the Xcode project, runs package tests, and builds both apps for the simulator.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet

echo "==> Package tests"
(cd Packages/FitnessKit && swift test 2>&1 | grep -E "Test run with|✘|error:" )

echo "==> iOS app (simulator)"
xcodebuild -project FitnessTracker.xcodeproj -scheme FitTrack \
  -destination 'generic/platform=iOS Simulator' -quiet build

echo "==> watchOS app (simulator)"
xcodebuild -project FitnessTracker.xcodeproj -scheme FitTrackWatch \
  -destination 'generic/platform=watchOS Simulator' -quiet build

echo "==> All good"
