#!/usr/bin/env bash
# Applies DotBot's platform settings to the folders made by `flutter create`.
# Safe to run more than once.
set -euo pipefail
cd "$(dirname "$0")/.."

# ---------- Android ----------
GRADLE=android/app/build.gradle.kts
[ -f "$GRADLE" ] || GRADLE=android/app/build.gradle
if [ -f "$GRADLE" ]; then
  # flutter_edge_ai's LiteRT-LM engine needs Android 11 (API 30)+
  sed -i.bak -E 's/minSdk( = |Version )flutter\.minSdkVersion/minSdk\1 30/' "$GRADLE"
  sed -i.bak -E 's/minSdk = [0-9]+/minSdk = 30/' "$GRADLE"
  rm -f "$GRADLE.bak"
fi

MANIFEST=android/app/src/main/AndroidManifest.xml
if [ -f "$MANIFEST" ]; then
  # Release builds need INTERNET (Gemini, model download, web skills)
  grep -q 'android.permission.INTERNET' "$MANIFEST" || \
    sed -i.bak 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' "$MANIFEST"
  # Optional GPU acceleration for the on-device model
  grep -q 'libOpenCL.so' "$MANIFEST" || \
    sed -i.bak 's#</application>#    <uses-native-library android:name="libOpenCL.so" android:required="false"/>\n        <uses-native-library android:name="libvndksupport.so" android:required="false"/>\n    </application>#' "$MANIFEST"
  sed -i.bak -E 's/android:label="[^"]*"/android:label="DotBot"/' "$MANIFEST"
  rm -f "$MANIFEST.bak"
fi

# ---------- iOS ----------
PLIST=ios/Runner/Info.plist
if [ -f "$PLIST" ]; then
  sed -i.bak -E '/<key>CFBundleDisplayName<\/key>/{n;s#<string>[^<]*</string>#<string>DotBot</string>#;}' "$PLIST"
  rm -f "$PLIST.bak"
fi
PBX=ios/Runner.xcodeproj/project.pbxproj
if [ -f "$PBX" ]; then
  sed -i.bak -E 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;/IPHONEOS_DEPLOYMENT_TARGET = 15.0;/g' "$PBX"
  rm -f "$PBX.bak"
fi

echo "Platform settings applied."
