#!/bin/sh
# Compile SUMusicWidget (3-column edition) using local Xcode toolchain + iPhoneOS16.2 SDK.
# Produces:
#   .build/SUMusicWidget          - the Airaw Control widget dylib (arm64+arm64e)
#   .build/SUMusicWidgetPrefs     - the settings panel bundle (arm64+arm64e)
set -eu
cd "$(dirname "$0")"

SDK=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS16.2.sdk
CLANG="xcrun -sdk iphoneos clang"
OUT=.build/SUMusicWidget
PREFS=.build/SUMusicWidgetPrefs
mkdir -p .build

COMMON_FLAGS="-fobjc-arc -fobjc-weak -fmodules -O2 -IHeaders -IWidget -IWidget/Classes -IShared \
  -FFrameworks -isysroot $SDK -miphoneos-version-min=14.0 \
  -Wno-deprecated-declarations -Wno-objc-root-class -Wno-unused-parameter"

WIDGET_SOURCES="Widget/SUMusicWidget.m Widget/Classes/*.m Shared/SUImageStore.m Shared/SUWeather.m Shared/SUBMWBridge.m"
WIDGET_FW="-framework UIKit -framework Foundation -framework QuartzCore -framework MediaRemote -framework CoreLocation"
WIDGET_INSTALL="/var/jb/Library/Airaw/Widgets/Controls/SUMusicWidget.bundle/SUMusicWidget"

echo "==> widget arm64"
$CLANG -arch arm64 $COMMON_FLAGS -dynamiclib \
  -Wl,-install_name,$WIDGET_INSTALL -o ${OUT}.arm64 \
  Widget/SUMusicWidget.m Widget/Classes/*.m Shared/SUImageStore.m Shared/SUWeather.m Shared/SUBMWBridge.m \
  $WIDGET_FW

echo "==> widget arm64e"
$CLANG -arch arm64e $COMMON_FLAGS -dynamiclib \
  -Wl,-install_name,$WIDGET_INSTALL -o ${OUT}.arm64e \
  Widget/SUMusicWidget.m Widget/Classes/*.m Shared/SUImageStore.m Shared/SUWeather.m Shared/SUBMWBridge.m \
  $WIDGET_FW

xcrun lipo -create -arch arm64 ${OUT}.arm64 -arch arm64e ${OUT}.arm64e -output ${OUT}
xcrun lipo -info ${OUT}

# Settings panel: runtime-provided Preference classes resolved via dynamic_lookup.
PREFS_FLAGS="-fobjc-arc -fobjc-weak -fmodules -O2 -IHeaders -IShared \
  -isysroot $SDK -miphoneos-version-min=14.0 \
  -Wno-deprecated-declarations -Wno-objc-root-class"
PREFS_SOURCES="Prefs/SUMusicWidgetPrefsRootListController.m Shared/SUImageStore.m"
PREFS_INSTALL="/var/jb/Library/PreferenceBundles/SUMusicWidgetPrefs.bundle/SUMusicWidgetPrefs"
PREFS_FW="-framework UIKit -framework Foundation -framework CoreFoundation"

echo "==> prefs arm64"
$CLANG -arch arm64 $PREFS_FLAGS -dynamiclib -Wl,-undefined,dynamic_lookup \
  -Wl,-install_name,$PREFS_INSTALL -o ${PREFS}.arm64 \
  Prefs/SUMusicWidgetPrefsRootListController.m Shared/SUImageStore.m $PREFS_FW

echo "==> prefs arm64e"
$CLANG -arch arm64e $PREFS_FLAGS -dynamiclib -Wl,-undefined,dynamic_lookup \
  -Wl,-install_name,$PREFS_INSTALL -o ${PREFS}.arm64e \
  Prefs/SUMusicWidgetPrefsRootListController.m Shared/SUImageStore.m $PREFS_FW

xcrun lipo -create -arch arm64 ${PREFS}.arm64 -arch arm64e ${PREFS}.arm64e -output ${PREFS}
xcrun lipo -info ${PREFS}

echo "==> ad-hoc codesign"
codesign --force --sign - ${OUT}
codesign --force --sign - ${PREFS}

echo "==> done"
echo "  widget: $OUT"
echo "  prefs:  $PREFS"
