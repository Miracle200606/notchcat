#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
PLIST="$ROOT_DIR/Resources/Info.plist"
BUILD_DIR="$ROOT_DIR/build"
KEY_PATH="${NOTCHCAT_SIGNING_KEY_PATH:-$HOME/.config/notchcat/release-ed25519.key}"
PLISTBUDDY="/usr/libexec/PlistBuddy"

usage() {
    cat <<EOF
Usage:
  ./scripts/release.sh --keygen [--force]   Generate Ed25519 signing key at \$NOTCHCAT_SIGNING_KEY_PATH (default ~/.config/notchcat/release-ed25519.key)
  ./scripts/release.sh <X.Y.Z>              Build, sign update-v1.json, tag, push, and atomically publish GitHub Release
EOF
    exit 1
}

if [ "$#" -lt 1 ]; then
    usage
fi

if [ "$1" = "--keygen" ]; then
    umask 077
    FORCE=0
    if [ "${2:-}" = "--force" ]; then
        FORCE=1
    elif [ -n "${2:-}" ]; then
        usage
    fi

    if [ -e "$KEY_PATH" ] && [ "$FORCE" -ne 1 ]; then
        echo "Error: Signing key already exists at $KEY_PATH. Pass --force to overwrite." >&2
        exit 1
    fi

    KEY_DIR=$(dirname "$KEY_PATH")
    if [ ! -d "$KEY_DIR" ]; then
        mkdir -p "$KEY_DIR"
        chmod 700 "$KEY_DIR"
    fi

    PUB_B64=$(swift - "$KEY_PATH" <<'SWIFT'
import CryptoKit
import Darwin
import Foundation

let keyPath = CommandLine.arguments[1]
let priv = Curve25519.Signing.PrivateKey()
let privB64 = priv.rawRepresentation.base64EncodedString() + "\n"
let tmpPath = keyPath + ".tmp.\(getpid())"
let fd = open(tmpPath, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY, 0o600)
guard fd >= 0 else {
    fputs("Error: Failed to create temporary key file.\n", stderr)
    exit(1)
}
let data = Data(privB64.utf8)
let ok = data.withUnsafeBytes { rawBuf -> Bool in
    guard let base = rawBuf.baseAddress else { return false }
    var off = 0
    while off < rawBuf.count {
        let n = write(fd, base.advanced(by: off), rawBuf.count - off)
        if n > 0 { off += n }
        else if n < 0 && errno == EINTR { continue }
        else { return false }
    }
    return true
}
let closeRC = close(fd)
guard ok, closeRC == 0, rename(tmpPath, keyPath) == 0 else {
    unlink(tmpPath)
    fputs("Error: Failed to save private key atomically.\n", stderr)
    exit(1)
}
print(priv.publicKey.rawRepresentation.base64EncodedString())
SWIFT
)
    chmod 600 "$KEY_PATH"
    echo "Private key saved (mode 0600): $KEY_PATH"
    echo "Public key (Base64): $PUB_B64"
    echo ""
    echo "Add this public key to Resources/Info.plist (NotchCatUpdatePublicKeys) via:"
    echo "  $PLISTBUDDY -c \"Add :NotchCatUpdatePublicKeys: string $PUB_B64\" \"$PLIST\""
    exit 0
fi

VERSION="$1"
if ! printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "Error: Version must be strict 3-part SemVer (e.g. 1.2.0), got: $VERSION" >&2
    exit 1
fi
TAG="v$VERSION"
ASSET_NAME="NotchCat-$TAG-arm64.zip"
ZIP_PATH="$BUILD_DIR/$ASSET_NAME"
MANIFEST_PATH="$BUILD_DIR/update-v1.json"

# 1. Pre-flight: on main branch, clean git working tree
cd "$ROOT_DIR"
BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [ "$BRANCH" != "main" ]; then
    echo "Error: Release must be run from 'main' branch (current: $BRANCH)." >&2
    exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
    echo "Error: Git working tree is not clean. Commit or stash changes before releasing." >&2
    exit 1
fi

if git rev-parse "$TAG" >/dev/null 2>&1; then
    echo "Error: Git tag $TAG already exists." >&2
    exit 1
fi

if [ ! -f "$KEY_PATH" ]; then
    echo "Error: Signing private key not found at $KEY_PATH. Run ./scripts/release.sh --keygen first." >&2
    exit 1
fi

# 2. Pre-flight: verify public key matching local private key is registered in Resources/Info.plist
KEY_COUNT=$(swift - "$PLIST" "$KEY_PATH" <<'SWIFT'
import CryptoKit
import Foundation

let plistPath = CommandLine.arguments[1]
let keyPath = CommandLine.arguments[2]
guard let plistData = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
      let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
      let pubKeys = plist["NotchCatUpdatePublicKeys"] as? [String],
      !pubKeys.isEmpty else {
    fputs("Error: Resources/Info.plist NotchCatUpdatePublicKeys is missing or empty.\n", stderr)
    exit(1)
}
guard let rawStr = try? String(contentsOfFile: keyPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
      let rawKey = Data(base64Encoded: rawStr),
      let priv = try? Curve25519.Signing.PrivateKey(rawRepresentation: rawKey) else {
    fputs("Error: Failed to parse Ed25519 private key at \(keyPath).\n", stderr)
    exit(1)
}
let expectedPub = priv.publicKey.rawRepresentation.base64EncodedString()
let normalized = pubKeys.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
guard normalized.contains(expectedPub) else {
    fputs("Error: Local private key's public key (\(expectedPub)) is NOT registered in Resources/Info.plist NotchCatUpdatePublicKeys.\n", stderr)
    exit(1)
}
print(normalized.count)
SWIFT
)
echo "Verified signing key against Resources/Info.plist ($KEY_COUNT trusted key(s))."

# Guard: restore Info.plist automatically if any step fails before commit
PLIST_COMMITTED=0
cleanup_on_fail() {
    if [ "$PLIST_COMMITTED" -eq 0 ]; then
        git checkout -- "$PLIST" >/dev/null 2>&1 || true
    fi
}
trap cleanup_on_fail EXIT INT TERM

# 3. Bump CFBundleShortVersionString and monotonically increment integer CFBundleVersion (+1)
CUR_BUILD=$("$PLISTBUDDY" -c "Print :CFBundleVersion" "$PLIST")
if ! printf '%s' "$CUR_BUILD" | grep -Eq '^[0-9]+$'; then
    echo "Error: CFBundleVersion in Info.plist is not an integer: $CUR_BUILD" >&2
    exit 1
fi
NEXT_BUILD=$((CUR_BUILD + 1))
"$PLISTBUDDY" -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
"$PLISTBUDDY" -c "Set :CFBundleVersion $NEXT_BUILD" "$PLIST"
echo "Updated Info.plist: CFBundleShortVersionString=$VERSION, CFBundleVersion=$NEXT_BUILD"

# 4. Run unit tests, build & sign bundle
mkdir -p "$BUILD_DIR"
swiftc -O -parse-as-library -target arm64-apple-macos15.0 -sdk "$(xcrun --show-sdk-path)" -framework AppKit -framework AVFoundation -D NOTCHCAT_UNIT_TEST \
    "$ROOT_DIR/Sources/NotchCat/UpdateManager.swift" \
    "$ROOT_DIR/Sources/NotchCat/SocketServer.swift" \
    "$ROOT_DIR/Sources/NotchCat/SoundManager.swift" \
    "$ROOT_DIR/scripts/test-update.swift" \
    -o "$BUILD_DIR/test-update"
"$BUILD_DIR/test-update"

"$ROOT_DIR/scripts/build.sh"
codesign --verify --deep --strict "$BUILD_DIR/NotchCat.app"

# 5. Archive zip via ditto
rm -f "$ZIP_PATH" "$MANIFEST_PATH"
ditto -c -k --sequesterRsrc --keepParent "$BUILD_DIR/NotchCat.app" "$ZIP_PATH"

# 6. Sign update-v1.json and self-verify against Info.plist public keys
swift - "$ZIP_PATH" "$MANIFEST_PATH" "$TAG" "$ASSET_NAME" "$KEY_PATH" "$PLIST" <<'SWIFT'
import CryptoKit
import Foundation

struct ReleaseManifest: Codable {
    let format: Int
    let tag: String
    let asset: String
    let sha256: String
    let size: Int64
    let signature: String
}

let args = CommandLine.arguments
let zipURL = URL(fileURLWithPath: args[1])
let manifestURL = URL(fileURLWithPath: args[2])
let tag = args[3]
let asset = args[4]
let keyPath = args[5]
let plistPath = args[6]

let zipData = try Data(contentsOf: zipURL)
let sha = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
let size = Int64(zipData.count)

let rawStr = try String(contentsOfFile: keyPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
guard let rawKey = Data(base64Encoded: rawStr) else {
    fputs("Error: Invalid private key encoding.\n", stderr)
    exit(1)
}
let priv = try Curve25519.Signing.PrivateKey(rawRepresentation: rawKey)
let canonical = Data("notchcat-update-v1\n\(tag)\n\(asset)\n\(sha)\n\(size)\n".utf8)
let sig = try priv.signature(for: canonical)

let manifest = ReleaseManifest(
    format: 1,
    tag: tag,
    asset: asset,
    sha256: sha,
    size: size,
    signature: sig.base64EncodedString()
)
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
let json = try encoder.encode(manifest)
try json.write(to: manifestURL, options: .atomic)

// Self-verify against Resources/Info.plist public key array
let plistData = try Data(contentsOf: URL(fileURLWithPath: plistPath))
guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
      let pubKeys = plist["NotchCatUpdatePublicKeys"] as? [String] else {
    fputs("Error: Self-verify failed: missing NotchCatUpdatePublicKeys.\n", stderr)
    exit(1)
}
let decoded = try JSONDecoder().decode(ReleaseManifest.self, from: try Data(contentsOf: manifestURL))
let verifyPayload = Data("notchcat-update-v1\n\(decoded.tag)\n\(decoded.asset)\n\(decoded.sha256)\n\(decoded.size)\n".utf8)
guard let decodedSig = Data(base64Encoded: decoded.signature) else {
    fputs("Error: Self-verify failed: invalid signature base64.\n", stderr)
    exit(1)
}
let verified = pubKeys.contains { b64 in
    guard let d = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)),
          let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: d) else { return false }
    return pub.isValidSignature(decodedSig, for: verifyPayload)
}
guard verified else {
    fputs("Error: Self-verify failed against Resources/Info.plist public keys!\n", stderr)
    exit(1)
}
print("Signed & self-verified \(manifestURL.lastPathComponent) (sha256=\(sha), size=\(size))")
SWIFT

# 7. Commit version bump, tag, push, and atomically publish draft -> public release
git add "$PLIST"
git commit -m "chore(release): bump version to $TAG (build $NEXT_BUILD)"
PLIST_COMMITTED=1
git tag "$TAG"
git push origin main
git push origin "$TAG"

gh release create "$TAG" "$ZIP_PATH" "$MANIFEST_PATH" \
    --draft \
    --title "NotchCat $TAG" \
    --generate-notes

LOCAL_ZIP_SIZE=$(stat -f "%z" "$ZIP_PATH")
LOCAL_MANIFEST_SIZE=$(stat -f "%z" "$MANIFEST_PATH")
ASSET_REPORT=$(gh release view "$TAG" --json assets --jq '.assets[] | "\(.name):\(.size)"')
printf '%s\n' "$ASSET_REPORT" | grep -Fxq "$ASSET_NAME:$LOCAL_ZIP_SIZE"
printf '%s\n' "$ASSET_REPORT" | grep -Fxq "update-v1.json:$LOCAL_MANIFEST_SIZE"

gh release edit "$TAG" --draft=false
echo "Published GitHub Release $TAG with $ASSET_NAME and update-v1.json."
