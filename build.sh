#!/bin/bash
set -euo pipefail

# SlapBack Build, Sign & Package Script
# Usage:
#   ./build.sh [release|debug] [--no-sign] [--notarize <keychain-profile>]
#
# Environment overrides:
#   APP_SIGN_IDENTITY        SHA-1 hash or name of Developer ID Application certificate
#   INSTALLER_SIGN_IDENTITY  SHA-1 hash or name of Developer ID Installer certificate
#   NOTARY_PROFILE           Keychain profile name for xcrun notarytool

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT="$SCRIPT_DIR/SlapBack.xcodeproj"
SCHEME="SlapBack"
ENTITLEMENTS="$SCRIPT_DIR/SlapBack/SlapBack.entitlements"
BUILD_DIR="$SCRIPT_DIR/build"
DERIVED_DATA="$BUILD_DIR/DerivedData"

CONFIG="Release"
DO_SIGN=1
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        release|Release) CONFIG="Release"; shift ;;
        debug|Debug)     CONFIG="Debug"; DO_SIGN=0; shift ;;
        --sign)          DO_SIGN=1; shift ;;
        --no-sign)       DO_SIGN=0; shift ;;
        --notarize)
            NOTARY_PROFILE="${2:-}"
            if [[ -z "$NOTARY_PROFILE" ]]; then
                echo "ERROR: --notarize requires a keychain profile name"
                exit 1
            fi
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [release|debug] [--sign|--no-sign] [--notarize <keychain-profile>]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: $0 [release|debug] [--sign|--no-sign] [--notarize <keychain-profile>]"
            exit 1
            ;;
    esac
done

# Extract version from Xcode build settings
VERSION=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/MARKETING_VERSION/{print $2; exit}')
BUILD_NUMBER=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/CURRENT_PROJECT_VERSION/{print $2; exit}')
VERSION="${VERSION:-2.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-2}"

# Resolve signing identities automatically (using SHA-1 hashes to avoid CN ambiguity)
resolve_app_identity() {
    if [[ -n "${APP_SIGN_IDENTITY:-}" ]]; then
        echo "$APP_SIGN_IDENTITY"
        return
    fi
    security find-identity -v -p codesigning 2>/dev/null \
        | awk '/Developer ID Application:/ {print $2; exit}'
}

resolve_installer_identity() {
    if [[ -n "${INSTALLER_SIGN_IDENTITY:-}" ]]; then
        echo "$INSTALLER_SIGN_IDENTITY"
        return
    fi
    # Pick the most recently issued valid (non-revoked, non-expired) Developer ID Installer cert hash
    local best_hash=""
    local best_epoch=0
    while read -r hash; do
        [[ -z "$hash" ]] && continue
        local cert_pem
        cert_pem=$(security find-certificate -a -c "Developer ID Installer" -Z -p 2>/dev/null \
            | awk -v target="$hash" '
                /SHA-1 hash:/ { match_h = ($3 == target) }
                match_h && /BEGIN CERTIFICATE/,/END CERTIFICATE/ { print }
            ')
        [[ -z "$cert_pem" ]] && continue
        local start_date
        start_date=$(printf '%s\n' "$cert_pem" | openssl x509 -noout -startdate 2>/dev/null | cut -d= -f2)
        local epoch
        epoch=$(date -j -f "%b %e %T %Y %Z" "$start_date" "+%s" 2>/dev/null || echo 0)
        if (( epoch >= best_epoch )); then
            best_epoch=$epoch
            best_hash=$hash
        fi
    done < <(security find-identity -v -p basic 2>/dev/null \
        | awk '/Developer ID Installer:/ && !/CSSMERR/ {print $2}')
    echo "$best_hash"
}

echo "=== SlapBack Build Script ==="
echo "Version:       $VERSION ($BUILD_NUMBER)"
echo "Configuration: $CONFIG"
echo ""

rm -rf "$BUILD_DIR/SlapBack.app" "$BUILD_DIR/pkg_staging" "$BUILD_DIR/dmg_staging"
mkdir -p "$BUILD_DIR"

# 1. Compile with isolated DerivedData
echo "-> Building SlapBack ($CONFIG)..."
if [[ "$CONFIG" == "Debug" || "$DO_SIGN" -eq 0 ]]; then
    xcodebuild \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$DERIVED_DATA" \
        CODE_SIGN_IDENTITY="-" \
        CODE_SIGN_STYLE=Manual \
        clean build | tail -20
else
    APP_ID="$(resolve_app_identity)"
    INSTALLER_ID="$(resolve_installer_identity)"
    if [[ -z "$APP_ID" ]]; then
        echo "ERROR: No valid 'Developer ID Application' certificate found in keychain."
        echo "Pass --no-sign for an ad-hoc unsigned build or set APP_SIGN_IDENTITY."
        exit 1
    fi
    echo "-> App signing identity:       $APP_ID"
    if [[ -n "$INSTALLER_ID" ]]; then
        echo "-> Installer signing identity: $INSTALLER_ID"
    fi

    xcodebuild \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$DERIVED_DATA" \
        CODE_SIGN_IDENTITY="$APP_ID" \
        CODE_SIGN_STYLE=Manual \
        ENABLE_HARDENED_RUNTIME=YES \
        OTHER_CODE_SIGN_FLAGS="--timestamp" \
        clean build | tail -20
fi

BUILT_APP="$DERIVED_DATA/Build/Products/$CONFIG/SlapBack.app"
if [[ ! -d "$BUILT_APP" ]]; then
    echo "ERROR: Built app not found at $BUILT_APP"
    exit 1
fi

APP_PATH="$BUILD_DIR/SlapBack.app"
echo "-> Copying app bundle to $APP_PATH..."
ditto "$BUILT_APP" "$APP_PATH"
/usr/bin/xattr -cr "$APP_PATH"

# 2. Sign & strictly verify .app
if [[ "$DO_SIGN" -eq 1 ]]; then
    echo "-> Signing SlapBack.app with Hardened Runtime + secure timestamp..."
    codesign --force --deep --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" \
        --sign "$APP_ID" \
        "$APP_PATH"

    echo "-> Verifying SlapBack.app code signature..."
    codesign --verify --deep --strict --verbose=2 "$APP_PATH"
    codesign -dvv "$APP_PATH" 2>&1 | grep -E "(Authority|TeamIdentifier|Identifier|Runtime Version|Flags|Timestamp)" || true
else
    echo "-> Ad-hoc signing SlapBack.app (unsigned mode)..."
    codesign --force --deep --sign - --entitlements "$ENTITLEMENTS" "$APP_PATH"
fi

# 3. Release packaging (.app.zip, .dmg, .pkg, SHA256SUMS.txt)
if [[ "$CONFIG" == "Release" ]]; then
    ZIP_PATH="$BUILD_DIR/SlapBack-${VERSION}.app.zip"
    DMG_PATH="$BUILD_DIR/SlapBack-${VERSION}.dmg"
    PKG_PATH="$BUILD_DIR/SlapBack-${VERSION}.pkg"

    rm -f "$ZIP_PATH" "$DMG_PATH" "$PKG_PATH" "$BUILD_DIR/SHA256SUMS.txt"

    # 3a. .app.zip archive
    echo ""
    echo "-> Creating $ZIP_PATH..."
    ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"

    # 3b. DMG installer
    echo "-> Creating $DMG_PATH..."
    DMG_STAGING="$BUILD_DIR/dmg_staging"
    rm -rf "$DMG_STAGING"
    mkdir -p "$DMG_STAGING"
    ditto "$APP_PATH" "$DMG_STAGING/SlapBack.app"
    ln -s /Applications "$DMG_STAGING/Applications"
    hdiutil create \
        -volname "SlapBack ${VERSION}" \
        -srcfolder "$DMG_STAGING" \
        -ov \
        -format UDZO \
        "$DMG_PATH" >/dev/null
    rm -rf "$DMG_STAGING"

    if [[ "$DO_SIGN" -eq 1 ]]; then
        echo "-> Signing DMG..."
        codesign --force --timestamp --sign "$APP_ID" "$DMG_PATH"
        codesign --verify --verbose=2 "$DMG_PATH"
    fi

    # 3c. Signed PKG installer (non-relocatable -> always installs to /Applications/SlapBack.app)
    echo "-> Creating $PKG_PATH..."
    PKG_STAGING="$BUILD_DIR/pkg_staging"
    PKG_ROOT="$PKG_STAGING/root"
    PKG_SCRIPTS="$PKG_STAGING/scripts"
    COMPONENT_PLIST="$PKG_STAGING/component.plist"
    COMPONENT_PKG="$PKG_STAGING/SlapBack-component.pkg"
    DIST_XML="$PKG_STAGING/distribution.xml"

    rm -rf "$PKG_STAGING"
    mkdir -p "$PKG_ROOT" "$PKG_SCRIPTS"
    ditto "$APP_PATH" "$PKG_ROOT/SlapBack.app"

    cat > "$PKG_SCRIPTS/preinstall" <<'EOF'
#!/bin/sh
/usr/bin/pkill -x SlapBack 2>/dev/null || true
exit 0
EOF
    chmod +x "$PKG_SCRIPTS/preinstall"

    cat > "$COMPONENT_PLIST" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<array>
    <dict>
        <key>BundleHasStrictIdentifier</key>
        <true/>
        <key>BundleIsRelocatable</key>
        <false/>
        <key>BundleIsVersionChecked</key>
        <true/>
        <key>BundleOverwriteAction</key>
        <string>upgrade</string>
        <key>RootRelativeBundlePath</key>
        <string>SlapBack.app</string>
    </dict>
</array>
</plist>
EOF

    pkgbuild \
        --root "$PKG_ROOT" \
        --scripts "$PKG_SCRIPTS" \
        --component-plist "$COMPONENT_PLIST" \
        --identifier "com.slapback.app" \
        --version "$VERSION" \
        --install-location "/Applications" \
        "$COMPONENT_PKG" >/dev/null

    cat > "$DIST_XML" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>SlapBack ${VERSION}</title>
    <organization>com.slapback</organization>
    <domains enable_localSystem="true"/>
    <options customize="never" require-scripts="false" hostArchitectures="arm64"/>
    <allowed-os-versions>
        <os-version min="14.0"/>
    </allowed-os-versions>
    <pkg-ref id="com.slapback.app"/>
    <choices-outline>
        <line choice="default">
            <line choice="com.slapback.app"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="com.slapback.app" visible="false">
        <pkg-ref id="com.slapback.app"/>
    </choice>
    <pkg-ref id="com.slapback.app" version="${VERSION}" onConclusion="none">SlapBack-component.pkg</pkg-ref>
</installer-gui-script>
EOF

    if [[ "$DO_SIGN" -eq 1 && -n "${INSTALLER_ID:-}" ]]; then
        productbuild \
            --distribution "$DIST_XML" \
            --package-path "$PKG_STAGING" \
            --sign "$INSTALLER_ID" \
            --timestamp \
            "$PKG_PATH" >/dev/null
        echo "-> Verifying PKG signature..."
        pkgutil --check-signature "$PKG_PATH"
    else
        productbuild \
            --distribution "$DIST_XML" \
            --package-path "$PKG_STAGING" \
            "$PKG_PATH" >/dev/null
        echo "   (PKG built unsigned — no Developer ID Installer certificate selected)"
    fi
    rm -rf "$PKG_STAGING"

    # 3d. Optional notarization + stapling
    if [[ -n "$NOTARY_PROFILE" && "$DO_SIGN" -eq 1 ]]; then
        echo ""
        echo "-> Submitting DMG for notarization (profile: $NOTARY_PROFILE)..."
        xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG_PATH"

        echo "-> Submitting PKG for notarization (profile: $NOTARY_PROFILE)..."
        xcrun notarytool submit "$PKG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$PKG_PATH"

        echo "-> Re-archiving notarized .app.zip..."
        xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$APP_PATH"
        rm -f "$ZIP_PATH"
        ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"
    fi

    # 3e. Generate SHA-256 checksums
    echo ""
    echo "-> Generating SHA256SUMS.txt..."
    (
        cd "$BUILD_DIR"
        shasum -a 256 \
            "SlapBack-${VERSION}.app.zip" \
            "SlapBack-${VERSION}.dmg" \
            "SlapBack-${VERSION}.pkg" > SHA256SUMS.txt
    )
    cat "$BUILD_DIR/SHA256SUMS.txt"
fi

echo ""
echo "=== Build Complete ==="
echo "App: $APP_PATH"
if [[ "$CONFIG" == "Release" ]]; then
    echo "ZIP: $ZIP_PATH"
    echo "DMG: $DMG_PATH"
    echo "PKG: $PKG_PATH"
fi
