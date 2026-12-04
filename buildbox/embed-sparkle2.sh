#!/bin/bash
set -euo pipefail
destination="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Sparkle.framework"
case " ${SWIFT_ACTIVE_COMPILATION_CONDITIONS:-} " in
    *' APP_STORE '*) rm -rf "$destination"; exit 0 ;;
esac
source="$BUILT_PRODUCTS_DIR/Sparkle.framework"
# Nanogram ships sparkle-project/Sparkle 2.10.1 (submodules/Sparkle at ab7d7129) with its own updater driver, not
# Telegram's 2.9.6 fork. Bump this together with the submodule.
expected_version=2.10.1
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$source/Resources/Info.plist")
if [ "$version" != "$expected_version" ] || [ ! -x "$source/Versions/B/Autoupdate" ] || [ ! -x "$source/Versions/B/Updater.app/Contents/MacOS/Updater" ]; then
    echo "error: Expected the Sparkle $expected_version framework with Autoupdate and Updater.app, found ${version:-no version}" >&2
    exit 1
fi
# Nanogram's direct edition runs in the App Sandbox, so Sparkle installs through its Installer XPC service
# (direct.xcconfig: SPARKLE_EMBED_INSTALLER_LAUNCHER_XPC_SERVICE = 1, the Downloader service off). Exactly that one
# service is allowed; tools/dev/nanogram/editions.py checks the signed result.
xpc_services=""
if [ -d "$source/Versions/B/XPCServices" ]; then
    xpc_services=$(cd "$source/Versions/B/XPCServices" && ls -1 | tr '\n' ' ')
fi
if [ -d "$source/Versions/A" ] || [ "$xpc_services" != "Installer.xpc " ]; then
    echo "error: Sparkle must use Versions/B without legacy files, with Installer.xpc as its only XPC service (found: ${xpc_services:-none})" >&2
    exit 1
fi
rm -rf "$destination"
mkdir -p "$(dirname "$destination")"
/usr/bin/ditto "$source" "$destination"
rm -rf "$destination/Headers" "$destination/PrivateHeaders" "$destination/Modules" "$destination/Versions/B/Headers" "$destination/Versions/B/PrivateHeaders" "$destination/Versions/B/Modules"
if [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --preserve-metadata=identifier,entitlements,flags "$destination"
fi
