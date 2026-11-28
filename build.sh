#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build_dir=${HDMI_BUILD_DIR:-$(mktemp -d "${TMPDIR:-/tmp/}hdmiview-build.XXXXXX")}
app_destination=${1:-"$PWD/../HDMI View.app"}
xcodebuild -project HDMIView.xcodeproj -scheme 'HDMI View' -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$build_dir" CODE_SIGNING_ALLOWED=NO build
# Copy only generated app content; Finder metadata can otherwise invalidate signing.
ditto --norsrc --noextattr "$build_dir/Build/Products/Release/HDMI View.app" "$app_destination"
xattr -cr "$app_destination"
codesign --force --sign - "$app_destination"
codesign --verify --deep --strict "$app_destination"
print "Built: $app_destination"
