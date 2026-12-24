#!/bin/sh
# Builds and runs the tab identity check for the Mac: Shared/Navigation/StockTabs.m as the tweak compiles it, shim/
# standing in for UIKit. With a path to a Spotify.app it reads that Spotify's strings, else stand-ins.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
rm -rf build; mkdir -p build/SPTStrings.bundle build/Strings.xcassets
if [ -n "$1" ]; then
    cp "$1"/SPTStrings.bundle/Assets.car "$1"/SPTStrings.bundle/Info.plist build/SPTStrings.bundle/
else
    asset() {
        mkdir "build/Strings.xcassets/_i18n.$1.dataset"
        printf '%s' "$2" > "build/Strings.xcassets/_i18n.$1.dataset/strings.json"
        echo '{"data":[{"idiom":"universal","filename":"strings.json"}],"info":{"author":"xcode","version":1}}' > "build/Strings.xcassets/_i18n.$1.dataset/Contents.json"
    }
    echo '{"info":{"author":"xcode","version":1}}' > build/Strings.xcassets/Contents.json
    asset KEYS '["Other:sTitle","NavigationUI_TabBarItemsImpl:sNavTitleHome","NavigationUI_TabBarItemsImpl:sNavTitleSearch","NavigationUI_TabBarItemsImpl:sNavTitleCollection","CreateMenu_TabBarItemImpl:sNavTitleCreate","PremiumUpsell_TabBarItemImpl:sNavTitleUpsellPremium","Other:sNavTitleHome","Other:sEdit","Other:sEditToo"]'
    asset INDEX '{"en":0,"de":0}'
    asset en '["No tab of Spotify'"'"'s","Home","Search","Your Library","Create","Premium","Search","Edit","Edit"]'
    asset de '["Anderes","Start","Suche","Bibliothek","Erstellen","Premium","Suche","Bearbeiten","Ändern"]'
    xcrun actool --compile build/SPTStrings.bundle --platform macosx --minimum-deployment-target 14.0 build/Strings.xcassets > build/actool.log
    plutil -create xml1 build/SPTStrings.bundle/Info.plist
    plutil -insert CFBundleIdentifier -string com.vitrine.stocktabs.strings build/SPTStrings.bundle/Info.plist
fi
xcrun clang -fobjc-arc -Wall -Werror -I shim -I "$SRC" check.m "$SRC/Shared/Navigation/StockTabs.m" "$SRC/Shared/Navigation/BarTabs.m" \
    "$SRC/Native/Navbar/NavbarLayout.m" "$SRC/Redesigned/Navbar/NavbarLayout.m" \
    "$SRC/Shared/Gestures/TapActionStore.m" "$SRC/Core/SGPrefs.m" \
    -framework AppKit -framework QuartzCore -o build/stock-tabs-check
# Spotify in German, which the names of now and the words of its controls are looked up in.
mkdir -p build/en.lproj build/de.lproj
build/stock-tabs-check -AppleLanguages '(de)'
