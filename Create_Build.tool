#!/bin/bash
# Create_Build.tool - build MTUSBLegacy.kext, copy the patched RT2870USBWirelessDriver.kext next to it,
# build the MTUSBWiFiBar menu bar app and the Wireless MTUSBLegacy-WIFI.pkg installer.
#   ./Create_Build.tool        release build
#   ./Create_Build.tool -v     show the full compiler output
set -euo pipefail
PARENTDIR=$(dirname "$0")
cd "$PARENTDIR"
# Finder metadata must not end up in the kexts, the app or the package
find . -name ".DS_Store" -type f -delete 2>/dev/null || true
S=Build
rm -rf "$S"; mkdir -p "$S"
if [ "${1:-}" = "-v" ]; then
  xcodebuild -project MTUSBLegacy.xcodeproj -target MTUSBLegacy -configuration Release build SYMROOT="$S" OBJROOT="$S/obj"
else
  R=$(xcodebuild -project MTUSBLegacy.xcodeproj -target MTUSBLegacy -configuration Release build SYMROOT="$S" OBJROOT="$S/obj" 2>&1) || {
    printf '%s\n' "$R" | grep -E 'error:' || printf '%s\n' "$R" | tail -15
    exit 1
  }
fi
K="$S/Release/MTUSBLegacy.kext"
[ -s "$K/Contents/MacOS/MTUSBLegacy" ] || { echo "no kext produced"; exit 1; }
# the patched driver imports this symbol from the shim: it must be exported
# (nm output captured first: with pipefail, grep -q closing the pipe early made nm fail)
SYMS=$(nm -g "$K/Contents/MacOS/MTUSBLegacy")
printf '%s\n' "$SYMS" | grep -q ' __ZN11MTUSBDevice9metaClassE$' \
  || { echo "MTUSBDevice::metaClass is not exported - the patched driver would not link"; exit 1; }
cp -R Prebuilt/RT2870USBWirelessDriver.kext "$S/Release/"
echo "Kext OK"
# ---------------------------------------------------------------- app
APP_NAME="MTUSBWiFiBar"
SRC_DIR="./App/$APP_NAME"
SDK="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
[ -n "$SDK" ] && [ -d "$SDK" ] || { echo "error: no macOS SDK found (install Xcode or the command-line tools)" >&2; exit 1; }
CLANG="$(xcrun -f clang 2>/dev/null || command -v clang)"
CLANGXX="$(xcrun -f clang++ 2>/dev/null || command -v clang++)"
BUNDLE="$S/Release/$APP_NAME.app"
APPOBJ="$S/appobj"
rm -rf "$BUNDLE" "$APPOBJ"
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
[ -s "$BUNDLE/Contents/MacOS/$APP_NAME" ] || { echo "no app produced"; exit 1; }
echo "$APP_NAME OK"
PKG_NAME="Wireless MTUSBLegacy-WIFI.pkg"
echo "Create Package"
mkdir -p ./PKG/statusbarapp
rm -rf ./PKG/statusbarapp/MTUSBWiFiBar.app.zip
( cd ./Build/Release && ditto -c -k --keepParent MTUSBWiFiBar.app ./../../PKG/statusbarapp/MTUSBWiFiBar.app.zip ) 2>/dev/null \
  || ( cd ./Build/Release && zip -r -q -y ../../PKG/statusbarapp/MTUSBWiFiBar.app.zip MTUSBWiFiBar.app )
[ -s ./PKG/statusbarapp/MTUSBWiFiBar.app.zip ] || { echo "error: MTUSBWiFiBar.app.zip was not produced"; exit 1; }
echo "MTUSBWiFiBar.app.zip ready ($(du -h ./PKG/statusbarapp/MTUSBWiFiBar.app.zip | cut -f1))"

echo "= = = = = = = = = = = = = = = = = = = = = = = = =  "
echo "Wireless MTUSBLegacy-WIFI "
echo "= = = = = = = = = = = = = = = = = = = = = = = = =  "
sleep 1
# Remove old build
rm -rf ./InstallerWIFI
rm -rf /Private/tmp/Package-DIR
rm -rf ./*.pkg
rm -rf ./PKG/efifolderclover
rm -rf ./PKG/efifolderoc
sleep 1
# Create necessary folder
mkdir -p ./InstallerWIFI
mkdir -p ./InstallerWIFI/BUILD-PACKAGE
mkdir -p /Private/tmp/Package-DIR
mkdir -p ./PKG/uninstall
mkdir -p ./PKG/statusbarapp
mkdir -p ./PKG/efifolderclover/EFI/CLOVER/kexts/Other
mkdir -p ./PKG/efifolderoc/EFI/OC/Kexts
sleep 1
# Copy kext to bootloader
cp -Rp ./Build/Release/MTUSBLegacy.kext ./PKG/efifolderclover/EFI/CLOVER/kexts/Other
cp -Rp ./Build/Release/RT2870USBWirelessDriver.kext ./PKG/efifolderclover/EFI/CLOVER/kexts/Other
cp -Rp ./Build/Release/MTUSBLegacy.kext ./PKG/efifolderoc/EFI/OC/Kexts
cp -Rp ./Build/Release/RT2870USBWirelessDriver.kext ./PKG/efifolderoc/EFI/OC/Kexts
sleep 1
# Create the Packages with pkgbuild
pkgbuild --root ./PKG/statusbarapp --scripts ./PKG/Script/"script statusbarapp" --identifier com.MTUSBLegacy-WIFI.statusbarapp.pkg --version 1 --install-location /Private/tmp/ ./InstallerWIFI/BUILD-PACKAGE/statusbarapp.pkg
pkgbuild --root ./PKG/agents --identifier com.MTUSBLegacy-WIFI.Agents.pkg --version 1 --install-location /Library/LaunchAgents ./InstallerWIFI/BUILD-PACKAGE/agents.pkg
pkgbuild --root ./PKG/efifolderoc --scripts ./PKG/Script/"script oc" --identifier com.MTUSBLegacy-WIFI.EFIFOLDEROC.pkg --version 1 --install-location /Private/tmp ./InstallerWIFI/BUILD-PACKAGE/efifolderoc.pkg
pkgbuild --root ./PKG/efifolderclover --scripts ./PKG/Script/"script clover" --identifier com.MTUSBLegacy-WIFI.EFIFOLDERCLOVER.pkg --version 1 --install-location /Private/tmp ./InstallerWIFI/BUILD-PACKAGE/efifolderclover.pkg
pkgbuild --root ./PKG/uninstall --scripts ./PKG/Script/"script uninstall" --identifier com.MTUSBLegacy-WIFI.uninstall.pkg --version 1 --install-location / ./InstallerWIFI/BUILD-PACKAGE/uninstall.pkg
sleep 2
# Expend the Packages with pkgutil
pkgutil --expand ./InstallerWIFI/BUILD-PACKAGE/statusbarapp.pkg /tmp/Package-DIR/statusbarapp.pkg
pkgutil --expand ./InstallerWIFI/BUILD-PACKAGE/agents.pkg /tmp/Package-DIR/agents.pkg
pkgutil --expand ./InstallerWIFI/BUILD-PACKAGE/efifolderoc.pkg /tmp/Package-DIR/efifolderoc.pkg
pkgutil --expand ./InstallerWIFI/BUILD-PACKAGE/efifolderclover.pkg /tmp/Package-DIR/efifolderclover.pkg
pkgutil --expand ./InstallerWIFI/BUILD-PACKAGE/uninstall.pkg /tmp/Package-DIR/uninstall.pkg
echo "
= = = = = = = = = = = = = = = = = = = = = = = = =
Create the final Packages with Productbuild "
sleep 2
# Copy resources and distribution
cp -r ./PKG/Resources/Distribution /tmp/Package-DIR
cp -r ./PKG/Resources/Resources /tmp/Package-DIR
sleep 1
# Flatten the Packages with pkgutil
pkgutil --flatten /Private/tmp/Package-DIR ./Build/Release/"Wireless MTUSBLegacy-WIFI.pkg"
sleep 1
mkdir -p ./Build/Release
if [ -d "./Build/App/MTUSBWiFiBar.app" ]; then
  rm -rf ./Build/Release/MTUSBWiFiBar.app
  cp -Rp "./Build/App/MTUSBWiFiBar.app" ./Build/Release/
fi
# Copy PayPal page to Release
if [ -f "./Support_Donate.html" ]; then
  cp -f "./Support_Donate.html" ./Build/Release/
fi
# Copy the project page to Release
if [ -f "./index.html" ]; then
  cp -f "./index.html" ./Build/Release/
fi
# Set the PayPal custom icon on the donation page (osxutils seticon)
if [ -f "./Build/Release/Support_Donate.html" ] && [ -x "./PKG/script/SETICON/seticon" ] && [ -f "./PKG/script/SETICON/Paypal.icns" ]; then
  ./PKG/script/SETICON/seticon -d ./PKG/script/SETICON/Paypal.icns ./Build/Release/"Support_Donate.html" \
    || echo "seticon skipped (x86_64 tool: needs an Intel Mac or Rosetta)"
fi
echo "= = = = = = = = = = = = = = = = = = = = = = = = =  "
echo "Wireless MTUSBLegacy-WIFI.pkg OK
Completed Done!   "
echo "= = = = = = = = = = = = = = = = = = = = = = = = =  "
# Remove old build
rm -rf ./InstallerWIFI
rm -rf ./PKG/efifolderclover
rm -rf ./PKG/efifolderoc
# Open release (guarded: headless CI runners have no GUI session)
open ./Build/Release 2>/dev/null || true
