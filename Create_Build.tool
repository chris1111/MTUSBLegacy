#!/bin/bash
# Create_Build.tool - build MTUSBLegacy.kext, copy the patched RT2870USBWirelessDriver.kext next to it,
# build the MTUSBWiFiBar menu bar app and the Wireless MTUSBLegacy-WIFI.pkg installer.
#   ./Create_Build.tool        release build
#   ./Create_Build.tool -v     show the full compiler output
set -euo pipefail
cd "$(dirname "$0")"

S=Build
R="$S/Release"
PKG_NAME="Wireless MTUSBLegacy-WIFI.pkg"
APP_NAME="MTUSBWiFiBar"

# One private work folder per run, always removed - also when a step fails
WORK=$(mktemp -d "${TMPDIR:-/tmp}/MTUSBLegacy-build.XXXXXX")
cleanup() { rm -rf "$WORK" ./PKG/efifolderclover ./PKG/efifolderoc; }
trap cleanup EXIT

# ---------------------------------------------------------------- version
VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Shim/Info.plist)
[ -n "$VER" ] || { echo "error: no CFBundleShortVersionString in Shim/Info.plist"; exit 1; }
# The pages follow the shim: every "Release x.y.z" becomes "Release $VER"
for F in README.md index.html Support_Donate.html; do
  [ -f "$F" ] || continue
  if ! grep -qE "Release [0-9]+(\.[0-9]+)+" "$F"; then
    echo "warning: no \"Release x.y.z\" found in $F"
  elif ! grep -q "Release $VER" "$F"; then
    sed -i '' -E "s/Release [0-9]+(\.[0-9]+)+/Release $VER/g" "$F"
  fi
done
echo "Wireless MTUSBLegacy-WIFI $VER"

# Finder metadata must not end up in the kexts, the app or the package
find . -name ".DS_Store" -type f -delete 2>/dev/null || true
rm -rf "$S"; mkdir -p "$S"

# ---------------------------------------------------------------- kexts
XCB=(xcodebuild -project MTUSBLegacy.xcodeproj -target MTUSBLegacy -configuration Release build
     SYMROOT="$S" OBJROOT="$S/obj")
if [ "${1:-}" = "-v" ]; then
  "${XCB[@]}"
else
  OUT=$("${XCB[@]}" 2>&1) || {
    printf '%s\n' "$OUT" | grep -E 'error:' || printf '%s\n' "$OUT" | tail -15
    exit 1
  }
fi
K="$R/MTUSBLegacy.kext"
[ -s "$K/Contents/MacOS/MTUSBLegacy" ] || { echo "error: no kext produced"; exit 1; }
# the patched driver imports this symbol from the shim: it must be exported
# (nm output captured first: with pipefail, grep -q closing the pipe early made nm fail)
SYMS=$(nm -g "$K/Contents/MacOS/MTUSBLegacy")
printf '%s\n' "$SYMS" | grep -q ' __ZN11MTUSBDevice9metaClassE$' \
  || { echo "error: MTUSBDevice::metaClass is not exported - the patched driver would not link"; exit 1; }
cp -R Prebuilt/RT2870USBWirelessDriver.kext "$R/"
echo "Kext OK"

# ---------------------------------------------------------------- app
SRC_DIR="./App/$APP_NAME"
SDK="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
[ -n "$SDK" ] && [ -d "$SDK" ] || { echo "error: no macOS SDK found (install Xcode or the command-line tools)" >&2; exit 1; }
CLANG="$(xcrun -f clang 2>/dev/null || command -v clang)"
CLANGXX="$(xcrun -f clang++ 2>/dev/null || command -v clang++)"
BUNDLE="$R/$APP_NAME.app"
APPOBJ="$S/appobj"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$APPOBJ"
COMMON=(-fobjc-arc -fno-modules -Wall -Wno-deprecated-declarations
        -arch x86_64 -arch arm64 -mmacosx-version-min=11.0 -isysroot "$SDK" -I "$SRC_DIR")
OBJS=()
for SRC in main.m AppDelegate.m ProfileStore.m MWBLog.m SignalIcon.m MWBCrashReporter.m; do
  OBJ="$APPOBJ/${SRC%.m}.o"
  "$CLANG" "${COMMON[@]}" -c "$SRC_DIR/$SRC" -o "$OBJ"
  OBJS+=("$OBJ")
done
"$CLANGXX" -std=c++17 "${COMMON[@]}" -c "$SRC_DIR/DriverClient.mm" -o "$APPOBJ/DriverClient.o"
OBJS+=("$APPOBJ/DriverClient.o")
"$CLANGXX" "${COMMON[@]}" -framework Cocoa -framework IOKit -framework Security \
  -o "$BUNDLE/Contents/MacOS/$APP_NAME" "${OBJS[@]}"
cp -f "$SRC_DIR/Info.plist" "$BUNDLE/Contents/Info.plist"
cp -f "$SRC_DIR/$APP_NAME.icns" "$BUNDLE/Contents/Resources/$APP_NAME.icns"
for LPROJ in "$SRC_DIR"/*.lproj; do
  [ -d "$LPROJ" ] && cp -R "$LPROJ" "$BUNDLE/Contents/Resources/"
done
codesign --force --sign - "$BUNDLE" 2>/dev/null || echo "[app] codesign unavailable - skipped"
[ -s "$BUNDLE/Contents/MacOS/$APP_NAME" ] || { echo "error: no app produced"; exit 1; }
echo "$APP_NAME OK"

# ---------------------------------------------------------------- package
echo "Create Package"
mkdir -p ./PKG/statusbarapp ./PKG/uninstall
ZIP=./PKG/statusbarapp/$APP_NAME.app.zip
rm -f "$ZIP"
( cd "$R" && ditto -c -k --keepParent "$APP_NAME.app" "../../$ZIP" ) 2>/dev/null \
  || ( cd "$R" && zip -r -q -y "../../$ZIP" "$APP_NAME.app" )
[ -s "$ZIP" ] || { echo "error: $APP_NAME.app.zip was not produced"; exit 1; }
echo "$APP_NAME.app.zip ready ($(du -h "$ZIP" | cut -f1))"

# Kexts for the two bootloaders
rm -rf ./PKG/efifolderclover ./PKG/efifolderoc
mkdir -p ./PKG/efifolderclover/EFI/CLOVER/kexts/Other ./PKG/efifolderoc/EFI/OC/Kexts
for KX in MTUSBLegacy.kext RT2870USBWirelessDriver.kext; do
  cp -Rp "$R/$KX" ./PKG/efifolderclover/EFI/CLOVER/kexts/Other/
  cp -Rp "$R/$KX" ./PKG/efifolderoc/EFI/OC/Kexts/
done

# Component packages - versioned with the release
COMP="$WORK/components"
mkdir -p "$COMP"
ID=com.MTUSBLegacy-WIFI
pkgbuild --quiet --root ./PKG/statusbarapp    --scripts "./PKG/script/script statusbarapp" --identifier $ID.statusbarapp.pkg    --version "$VER" --install-location /private/tmp          "$COMP/statusbarapp.pkg"
pkgbuild --quiet --root ./PKG/agents                                                       --identifier $ID.Agents.pkg          --version "$VER" --install-location /Library/LaunchAgents "$COMP/agents.pkg"
pkgbuild --quiet --root ./PKG/efifolderoc     --scripts "./PKG/script/script oc"           --identifier $ID.EFIFOLDEROC.pkg     --version "$VER" --install-location /private/tmp          "$COMP/efifolderoc.pkg"
pkgbuild --quiet --root ./PKG/efifolderclover --scripts "./PKG/script/script clover"       --identifier $ID.EFIFOLDERCLOVER.pkg --version "$VER" --install-location /private/tmp          "$COMP/efifolderclover.pkg"
pkgbuild --quiet --root ./PKG/uninstall       --scripts "./PKG/script/script uninstall"    --identifier $ID.uninstall.pkg       --version "$VER" --install-location /                     "$COMP/uninstall.pkg"

# Final product package: expand the components next to the Distribution and the resources,
# then flatten (productbuild cannot write the .rtfd resources)
PD="$WORK/Package-DIR"
mkdir -p "$PD"
for P in statusbarapp agents efifolderoc efifolderclover uninstall; do
  pkgutil --expand "$COMP/$P.pkg" "$PD/$P.pkg"
done
sed "/<pkg-ref /s/version=\"1\.0\"/version=\"$VER\"/" ./PKG/Resources/Distribution > "$PD/Distribution"
cp -R ./PKG/Resources/Resources "$PD/"
pkgutil --flatten "$PD" "$R/$PKG_NAME"
[ -s "$R/$PKG_NAME" ] || { echo "error: $PKG_NAME was not produced"; exit 1; }

# Real Mac installer (Intel Macs without OpenCore or Clover), next to the kexts and the app
if [ -f ./tools/Install_RealMac.command ]; then
  cp -f ./tools/Install_RealMac.command "$R/"
  chmod 755 "$R/Install_RealMac.command"
fi

# ---------------------------------------------------------------- pages
[ -f Support_Donate.html ] && cp -f Support_Donate.html "$R/"
# PayPal icon on the donation page (osxutils seticon, x86_64)
if [ -f "$R/Support_Donate.html" ] && [ -x ./PKG/script/SETICON/seticon ] && [ -f ./PKG/script/SETICON/Paypal.icns ]; then
  ./PKG/script/SETICON/seticon -d ./PKG/script/SETICON/Paypal.icns "$R/Support_Donate.html" \
    || echo "seticon skipped (x86_64 tool: needs an Intel Mac or Rosetta)"
fi

echo "= = = = = = = = = = = = = = = = = = = = = = = = ="
echo "$PKG_NAME $VER OK - Completed Done!"
echo "= = = = = = = = = = = = = = = = = = = = = = = = ="
# Open release (guarded: headless CI runners have no GUI session)
open "$R" 2>/dev/null || true
