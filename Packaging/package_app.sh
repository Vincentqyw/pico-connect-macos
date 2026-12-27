#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="0.1.0"
BUILD_NUMBER="1"
BIN_DIR=""
OUT_DIR="${ROOT_DIR}/dist"
APP_NAME="PICO Connect"
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
CREATE_DMG=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2#v}"
      shift 2
      ;;
    --build-number)
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --bin-dir)
      BIN_DIR="$2"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="$2"
      shift 2
      ;;
    --no-dmg)
      CREATE_DMG=0
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

# Auto-detect binary directory (prefer SwiftPM release, fall back to Makefile .build/local)
if [[ -z "${BIN_DIR}" ]]; then
  if [[ -x "${ROOT_DIR}/.build/release/PicoConnectMenuBar" ]]; then
    BIN_DIR="${ROOT_DIR}/.build/release"
  elif [[ -x "${ROOT_DIR}/.build/arm64-apple-macosx/release/PicoConnectMenuBar" ]]; then
    BIN_DIR="${ROOT_DIR}/.build/arm64-apple-macosx/release"
  elif [[ -x "${ROOT_DIR}/.build/local/PicoConnectMenuBar" ]]; then
    BIN_DIR="${ROOT_DIR}/.build/local"
  else
    echo "Error: PicoConnectMenuBar binary not found. Run 'swift build -c release' or 'make build' first." >&2
    exit 1
  fi
fi

MENUBAR_BIN="${BIN_DIR}/PicoConnectMenuBar"
CLI_BIN="${BIN_DIR}/pico-connect-macos"

if [[ ! -x "${MENUBAR_BIN}" ]]; then
  echo "Error: Missing executable ${MENUBAR_BIN}" >&2
  exit 1
fi

ARCH="$(uname -m)"
APP_DIR="${OUT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

# 1. Copy binaries
cp "${MENUBAR_BIN}" "${MACOS_DIR}/PicoConnectMenuBar"
chmod +x "${MACOS_DIR}/PicoConnectMenuBar"

if [[ -x "${CLI_BIN}" ]]; then
  mkdir -p "${RESOURCES_DIR}/bin"
  cp "${CLI_BIN}" "${RESOURCES_DIR}/bin/pico-connect-macos"
  chmod +x "${RESOURCES_DIR}/bin/pico-connect-macos"
fi

# 2. Generate Info.plist
sed \
  -e "s/__VERSION__/${VERSION}/g" \
  -e "s/__BUILD_NUMBER__/${BUILD_NUMBER}/g" \
  "${ROOT_DIR}/Packaging/Info.plist" > "${CONTENTS_DIR}/Info.plist"

printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

# 3. Generate AppIcon.icns using native macOS AppKit + sips + iconutil
ICON_WORK="$(mktemp -d)"
trap 'rm -rf "${ICON_WORK}"' EXIT

cat > "${ICON_WORK}/gen_icon.swift" << 'SWIFT'
import AppKit

let outIcnsPath = CommandLine.arguments[1]

func renderPNG(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    ctx.imageInterpolation = .high
    NSGraphicsContext.current = ctx

    let s = CGFloat(pixels) / 1024.0
    let xform = NSAffineTransform()
    xform.scale(by: s)
    xform.concat()

    let inset = NSRect(x: 76, y: 76, width: 872, height: 872)
    let bgPath = NSBezierPath(roundedRect: inset, xRadius: 200, yRadius: 200)
    let grad = NSGradient(colors: [
        NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.24, alpha: 1.0),
        NSColor(calibratedRed: 0.06, green: 0.28, blue: 0.46, alpha: 1.0),
        NSColor(calibratedRed: 0.07, green: 0.54, blue: 0.72, alpha: 1.0),
    ])!
    grad.draw(in: bgPath, angle: -45)

    NSColor(calibratedWhite: 1.0, alpha: 0.18).setStroke()
    bgPath.lineWidth = 10
    bgPath.stroke()

    let visor = NSBezierPath(roundedRect: NSRect(x: 204, y: 368, width: 616, height: 296), xRadius: 120, yRadius: 120)
    NSColor(calibratedWhite: 1.0, alpha: 0.95).setFill()
    visor.fill()

    let glass = NSBezierPath(roundedRect: NSRect(x: 244, y: 406, width: 536, height: 220), xRadius: 92, yRadius: 92)
    let glassGrad = NSGradient(colors: [
        NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.18, alpha: 1.0),
        NSColor(calibratedRed: 0.11, green: 0.22, blue: 0.36, alpha: 1.0),
    ])!
    glassGrad.draw(in: glass, angle: 90)

    let accent = NSBezierPath(roundedRect: NSRect(x: 318, y: 486, width: 388, height: 56), xRadius: 28, yRadius: 28)
    NSColor(calibratedRed: 0.20, green: 0.88, blue: 0.98, alpha: 0.95).setFill()
    accent.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    data.append(Data(bytes: &be, count: 4))
}

// Use only Apple's official PNG-backed ICNS OSTypes (omitting icp4/icp5/icp6 which
// some macOS IconServices paths misinterpret as raw pixel data).
let entries: [(String, Int)] = [
    ("ic11", 32), ("ic12", 64),
    ("ic07", 128), ("ic08", 256), ("ic13", 256),
    ("ic09", 512), ("ic14", 512), ("ic10", 1024),
]

var body = Data()
for (fourCC, px) in entries {
    let png = renderPNG(pixels: px)
    body.append(contentsOf: fourCC.utf8)
    appendUInt32BE(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data("icns".utf8)
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)
try icns.write(to: URL(fileURLWithPath: outIcnsPath))
SWIFT

SWIFT_ICON_ARGS=()
if [[ -f "${ROOT_DIR}/.build/local/clt_vfs_overlay.yaml" ]]; then
  SWIFT_ICON_ARGS+=(-vfsoverlay "${ROOT_DIR}/.build/local/clt_vfs_overlay.yaml")
fi

if swiftc ${SWIFT_ICON_ARGS[@]+"${SWIFT_ICON_ARGS[@]}"} -framework AppKit "${ICON_WORK}/gen_icon.swift" -o "${ICON_WORK}/gen_icon" 2>/dev/null; then
  "${ICON_WORK}/gen_icon" "${RESOURCES_DIR}/AppIcon.icns"
fi

# 4. Code sign
# Priority: explicit CODESIGN_IDENTITY env var > local "PICO Connect Local Dev" cert >
# Developer ID Application > Apple Development > ad-hoc ("-")
if [[ -z "${CODESIGN_IDENTITY:-}" ]]; then
  DETECTED_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/PICO Connect Local Dev/{print $2; exit}')"
  if [[ -z "${DETECTED_ID}" ]]; then
    DETECTED_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/{print $2; exit}')"
  fi
  if [[ -z "${DETECTED_ID}" ]]; then
    DETECTED_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/{print $2; exit}')"
  fi
  SIGN_IDENTITY="${DETECTED_ID:--}"
fi

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  codesign --force --deep --sign - "${APP_DIR}"
  echo "Signed app bundle with: ad-hoc (-)"
elif [[ "${SIGN_IDENTITY}" == Developer\ ID\ Application:* ]]; then
  codesign --force --deep --options runtime --timestamp --sign "${SIGN_IDENTITY}" "${APP_DIR}"
  echo "Signed app bundle with: ${SIGN_IDENTITY} (Hardened Runtime)"
else
  codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_DIR}"
  echo "Signed app bundle with: ${SIGN_IDENTITY}"
fi

echo "Built app bundle: ${APP_DIR}"

# 5. Create ZIP archive of the .app
ZIP_PATH="${OUT_DIR}/PICO-Connect-${VERSION}-macOS-${ARCH}.zip"
rm -f "${ZIP_PATH}"
ditto -c -k --sequesterRsrc --keepParent "${APP_DIR}" "${ZIP_PATH}"
echo "Built zip archive: ${ZIP_PATH}"

# 6. Create DMG installer with Applications symlink
if [[ "${CREATE_DMG}" -eq 1 ]]; then
  DMG_STAGE="${ICON_WORK}/dmg_stage"
  mkdir -p "${DMG_STAGE}"
  cp -R "${APP_DIR}" "${DMG_STAGE}/"
  ln -s /Applications "${DMG_STAGE}/Applications"

  DMG_PATH="${OUT_DIR}/PICO-Connect-${VERSION}-macOS-${ARCH}.dmg"
  rm -f "${DMG_PATH}"
  hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "${DMG_STAGE}" \
    -ov -format UDZO \
    "${DMG_PATH}" >/dev/null
  echo "Built DMG installer: ${DMG_PATH}"
fi

# 7. Also package standalone CLI tarball
if [[ -x "${CLI_BIN}" ]]; then
  CLI_TAR="${OUT_DIR}/pico-connect-macos-cli-${VERSION}-${ARCH}.tar.gz"
  rm -f "${CLI_TAR}"
  tar -czf "${CLI_TAR}" -C "${BIN_DIR}" pico-connect-macos
  echo "Built CLI archive: ${CLI_TAR}"
fi

# 8. Generate SHA-256 checksums
(
  cd "${OUT_DIR}"
  shasum -a 256 PICO-Connect-"${VERSION}"-macOS-"${ARCH}".* pico-connect-macos-cli-"${VERSION}"-"${ARCH}".tar.gz 2>/dev/null > SHA256SUMS.txt || true
)
