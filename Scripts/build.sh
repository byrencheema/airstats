#!/bin/bash
# Builds AirStats for Intel and Apple silicon and assembles a launchable .app bundle.
#
# SwiftPM cannot produce an app bundle, and a menu bar app needs one: LSUIElement,
# a bundle identifier for UserDefaults and notifications, and a code signature so
# macOS will grant it a status item. So we build both architectures and wrap them here.
#
#   Scripts/build.sh            → debug universal build
#   Scripts/build.sh release    → optimised universal build
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="${1:-debug}"
if [ "$#" -gt 0 ]; then shift; fi
# Optimised for size: 18% less machine code, and nothing this app does per tick is
# compute-bound enough to notice. The heaviest Swift on the sampling path costs a few
# microseconds; the collectors' time is spent waiting on the kernel and the SMC.
if [ "$CONFIG" = release ]; then set -- -Xswiftc -Osize "$@"; fi

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  arm64) OTHER_ARCH="x86_64" ;;
  x86_64) OTHER_ARCH="arm64" ;;
  *)
    echo "error: unsupported build host architecture '$HOST_ARCH'" >&2
    exit 1
    ;;
esac

# The regular .build directory keeps the native build products where the README and
# contributor instructions expect them. The other slice gets its own SwiftPM scratch
# directory so the two architectures never overwrite each other's modules or framework.
swift build -c "$CONFIG" "$@"
HOST_BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path "$@")"

OTHER_SCRATCH="$ROOT/.build-$OTHER_ARCH"
OTHER_TRIPLE="$OTHER_ARCH-apple-macosx14.0"
swift build -c "$CONFIG" --scratch-path "$OTHER_SCRATCH" --triple "$OTHER_TRIPLE" "$@"
OTHER_BIN_DIR="$(swift build -c "$CONFIG" --scratch-path "$OTHER_SCRATCH" \
  --triple "$OTHER_TRIPLE" --show-bin-path "$@")"

HOST_BINARY="$HOST_BIN_DIR/AirStats"
OTHER_BINARY="$OTHER_BIN_DIR/AirStats"
HOST_SPARKLE="$HOST_BIN_DIR/Sparkle.framework"
OTHER_SPARKLE="$OTHER_BIN_DIR/Sparkle.framework"
for required in "$HOST_BINARY" "$OTHER_BINARY" "$HOST_SPARKLE" "$OTHER_SPARKLE"; do
  if [ ! -e "$required" ]; then
    echo "error: expected build product is missing: $required" >&2
    exit 1
  fi
done

MERGE_TMP="$(mktemp -d "$ROOT/.build-universal-merge.XXXXXX")"
trap 'rm -rf "$MERGE_TMP"' EXIT

# SwiftPM's swiftbuild backend can write the deployment target into the SDK-version
# slot as well. AppKit uses the latter to select the system appearance, so restore it
# in each thin executable before combining the two architectures.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
prepare_executable() {
  local source="$1"
  local destination="$2"
  local minimum

  minimum="$(vtool -show-build "$source" | awk '/minos/ { print $2; exit }')"
  if [ -z "$minimum" ]; then
    echo "error: could not read the minimum macOS version from $source" >&2
    return 1
  fi
  vtool -set-build-version macos "$minimum" "$SDK_VERSION" -replace \
    -output "$destination" "$source"
}

prepare_executable "$HOST_BINARY" "$MERGE_TMP/AirStats-$HOST_ARCH"
prepare_executable "$OTHER_BINARY" "$MERGE_TMP/AirStats-$OTHER_ARCH"
lipo -create "$MERGE_TMP/AirStats-$HOST_ARCH" "$MERGE_TMP/AirStats-$OTHER_ARCH" \
  -output "$MERGE_TMP/AirStats"
chmod +x "$MERGE_TMP/AirStats"

BIN_DIR="$HOST_BIN_DIR"
APP="$BIN_DIR/AirStats.app"

# A release ships without its symbol table, which is more than half the executable:
# 6.4 MB a slice with it, 2.8 MB without. The symbols go to a dSYM beside the app
# first, so a crash report from a user can still be symbolicated against it.
if [ "$CONFIG" = release ]; then
  rm -rf "$APP.dSYM"
  dsymutil "$MERGE_TMP/AirStats" -o "$APP.dSYM"
  strip -x "$MERGE_TMP/AirStats"
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$MERGE_TMP/AirStats" "$APP/Contents/MacOS/AirStats"
cp Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# SwiftPM emits the UI target's resources as a bundle beside the binary. A signed app
# may hold resources only under Contents/Resources: putting this beside Contents leaves
# an unsealed object at the bundle root. Logo resolves this packaged location before it
# falls back to SwiftPM's development accessor.
#
# Named exactly rather than globbed: a tree built under an earlier package name leaves
# that name's bundle in the bin directory forever, and a glob ships both.
BUNDLE="$HOST_BIN_DIR/AirStats_AirStatUI.bundle"
if [ -d "$BUNDLE" ]; then
  cp -R "$BUNDLE" "$APP/Contents/Resources/"
else
  echo "error: $BUNDLE is missing; the app would launch with no logo" >&2
  exit 1
fi

# Sparkle ships as a framework. Copy the host framework and add the other architecture
# to any thin Mach-O files it contains. Some Sparkle package releases already ship a
# universal framework; those files are kept as-is, then checked alongside merged files.
ditto "$HOST_SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"

has_arch() {
  [[ " $1 " == *" $2 "* ]]
}

merge_framework_architectures() {
  local framework="$1"
  local other_framework="$2"
  local host_file other_file relative host_arches other_arches
  local index=0

  mkdir -p "$MERGE_TMP/framework-universal"

  while IFS= read -r -d '' host_file; do
    host_arches="$(lipo -archs "$host_file" 2>/dev/null)" || continue
    has_arch "$host_arches" "$HOST_ARCH" || continue
    if has_arch "$host_arches" "$OTHER_ARCH"; then continue; fi

    relative="${host_file#"$framework"/}"
    other_file="$other_framework/$relative"
    if [ ! -f "$other_file" ]; then
      echo "error: Sparkle is missing the $OTHER_ARCH build of $relative" >&2
      return 1
    fi
    other_arches="$(lipo -archs "$other_file" 2>/dev/null)" || {
      echo "error: Sparkle's $OTHER_ARCH build of $relative is not a Mach-O binary" >&2
      return 1
    }
    if ! has_arch "$other_arches" "$OTHER_ARCH"; then
      echo "error: Sparkle's $relative does not contain $OTHER_ARCH" >&2
      return 1
    fi

    lipo -create "$host_file" "$other_file" \
      -output "$MERGE_TMP/framework-universal/$index"
    chmod +x "$MERGE_TMP/framework-universal/$index"
    mv "$MERGE_TMP/framework-universal/$index" "$host_file"
    index=$((index + 1))
  done < <(find "$framework" -type f -print0)

  # Sparkle also bundles helper apps and XPC services. A partial merge would make the
  # main app launch but fail later when one of those helpers runs on the other CPU.
  while IFS= read -r -d '' host_file; do
    host_arches="$(lipo -archs "$host_file" 2>/dev/null)" || continue
    if ! has_arch "$host_arches" "$HOST_ARCH" || ! has_arch "$host_arches" "$OTHER_ARCH"; then
      echo "error: Sparkle binary is not universal: ${host_file#"$framework"/}" >&2
      return 1
    fi
  done < <(find "$framework" -type f -print0)
}

merge_framework_architectures \
  "$APP/Contents/Frameworks/Sparkle.framework" "$OTHER_SPARKLE"

# Headers and module maps are for compiling against Sparkle, and nothing compiles
# against the copy inside the app.
for part in Headers PrivateHeaders Modules; do
  rm -rf "$APP/Contents/Frameworks/Sparkle.framework/$part" \
    "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/$part"
done

# Sparkle writes "1.2 is now available—you have 1.1", and nothing else this app puts on
# screen uses an em dash. Only the English values are rewritten: the keys are what the
# framework looks strings up by, so changing one loses the translation entirely, and the
# other languages are somebody else's prose. Patched here rather than upstream because
# Scripts/release.sh signs the framework after this runs, so the signature covers it.
python3 - "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Resources/Base.lproj/Sparkle.strings" <<'PY'
import plistlib, sys

path = sys.argv[1]
with open(path, 'rb') as handle:
    strings = plistlib.load(handle)

patched = {key: value.replace('available—you have', 'available, you have')
           for key, value in strings.items()}
if patched != strings:
    with open(path, 'wb') as handle:
        plistlib.dump(patched, handle, fmt=plistlib.FMT_BINARY)
PY

# Official WidgetKit desktop widgets are an app extension. SwiftPM cannot emit
# one, so Xcode builds the .appex from Widget/project.yml and it is copied into
# Contents/PlugIns. The host writes a snapshot the sandboxed widget can read.
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "error: xcodegen is required to build the WidgetKit extension" >&2
  exit 1
fi
WIDGET_DERIVED="$ROOT/.build/widget-derived"
XCODE_CONFIG="Debug"
if [ "$CONFIG" = release ]; then XCODE_CONFIG="Release"; fi
xcodegen generate --spec "$ROOT/Widget/project.yml" --project "$ROOT/Widget" >/dev/null
xcodebuild -project "$ROOT/Widget/AirStatsWidget.xcodeproj" \
  -scheme AirStatsWidget \
  -configuration "$XCODE_CONFIG" \
  -derivedDataPath "$WIDGET_DERIVED" \
  -destination "generic/platform=macOS" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  build >/dev/null
WIDGET_APPEX="$WIDGET_DERIVED/Build/Products/$XCODE_CONFIG/AirStatsWidget.appex"
if [ ! -d "$WIDGET_APPEX" ]; then
  echo "error: WidgetKit extension was not produced at $WIDGET_APPEX" >&2
  exit 1
fi
mkdir -p "$APP/Contents/PlugIns"
ditto "$WIDGET_APPEX" "$APP/Contents/PlugIns/AirStatsWidget.appex"

# WidgetKit only loads an extension whose signature carries an Apple Team ID.
# Ad-hoc is enough for the menu bar app and is what a contributor without a
# certificate can produce; chronod then ignores the widget. Prefer a real
# identity when the keychain has one.
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$SIGN_IDENTITY" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning \
    | awk -F'"' '/Developer ID Application|Apple Development|Apple Distribution/ { print $2; exit }')"
fi
if [ -z "$SIGN_IDENTITY" ]; then
  SIGN_IDENTITY="-"
  echo "warning: no Apple-issued codesigning identity in the keychain." >&2
  echo "  The menu bar app will run, and macOS will refuse to load the desktop widget." >&2
  echo "  Sign in to Xcode with an Apple ID, create an Apple Development certificate," >&2
  echo "  then rebuild. A Developer ID Application certificate also works." >&2
fi

TEAM_ID=""
APP_GROUP="group.com.airstat.AirStats"
if [ "$SIGN_IDENTITY" != "-" ]; then
  # Apple Development identities put the certificate ID in the CN suffix and the
  # Team ID in OU. Reading the CN would entitle the wrong App Group.
  TEAM_ID="$(security find-certificate -c "$SIGN_IDENTITY" -p 2>/dev/null \
    | openssl x509 -noout -subject -nameopt RFC2253 2>/dev/null \
    | sed -n 's/.*OU=\([A-Z0-9][A-Z0-9]*\).*/\1/p')"
  if [ -z "$TEAM_ID" ]; then
    TEAM_ID="$(printf '%s' "$SIGN_IDENTITY" | sed -n 's/.*(\([A-Z0-9][A-Z0-9]*\))$/\1/p')"
  fi
  if [ -z "$TEAM_ID" ]; then
    echo "error: could not read a Team ID from signing identity '$SIGN_IDENTITY'" >&2
    exit 1
  fi
  # Team-prefixed groups need no provisioning profile on macOS.
  APP_GROUP="${TEAM_ID}.com.airstat.AirStats"
fi

HOST_ENTITLEMENTS="$MERGE_TMP/AirStats.entitlements"
WIDGET_ENTITLEMENTS="$MERGE_TMP/AirStatsWidget.entitlements"
python3 - "$HOST_ENTITLEMENTS" "$WIDGET_ENTITLEMENTS" "$APP_GROUP" <<'PY'
import plistlib, sys
host_path, widget_path, group = sys.argv[1:]
host = {"com.apple.security.application-groups": [group]}
widget = {
    "com.apple.security.app-sandbox": True,
    "com.apple.security.application-groups": [group],
    "com.apple.security.temporary-exception.files.absolute-path.read-only": [
        "/Users/Shared/AirStats/"
    ],
}
for path, payload in ((host_path, host), (widget_path, widget)):
    with open(path, "wb") as handle:
        plistlib.dump(payload, handle)
PY

/usr/libexec/PlistBuddy -c "Delete :AirStatsAppGroup" "$APP/Contents/Info.plist" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :AirStatsAppGroup string $APP_GROUP" "$APP/Contents/Info.plist"
WIDGET_INFO="$APP/Contents/PlugIns/AirStatsWidget.appex/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :AirStatsAppGroup" "$WIDGET_INFO" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :AirStatsAppGroup string $APP_GROUP" "$WIDGET_INFO"

# Nested code is signed before the container so the host seal covers a finished
# Sparkle framework and widget.
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$FRAMEWORK/Versions/B/XPCServices/Installer.xpc"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none --preserve-metadata=entitlements \
  "$FRAMEWORK/Versions/B/XPCServices/Downloader.xpc"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$FRAMEWORK/Versions/B/Autoupdate"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$FRAMEWORK/Versions/B/Updater.app"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$FRAMEWORK"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
  --entitlements "$WIDGET_ENTITLEMENTS" \
  "$APP/Contents/PlugIns/AirStatsWidget.appex"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
  --entitlements "$HOST_ENTITLEMENTS" \
  "$APP"
codesign --verify --deep --strict "$APP"

# PlugInKit elects one copy of a widget identifier. An older AirStats.app left in
# ~/Applications can win that election and keep chronod from launching this build.
if command -v pluginkit >/dev/null 2>&1; then
  pluginkit -mAvvvD -i com.airstat.AirStats.widget 2>/dev/null \
    | awk '/Path = / { print $3 }' \
    | while read -r plugin_path; do
        case "$plugin_path" in
          "$APP/Contents/PlugIns/AirStatsWidget.appex") ;;
          "") ;;
          *)
            echo "warning: another AirStats widget is registered at $plugin_path" >&2
            echo "  WidgetKit may load that copy instead of $APP." >&2
            ;;
        esac
      done
fi

echo "$APP"
