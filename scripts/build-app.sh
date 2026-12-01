#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="LumaSync"
APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "Building ${APP_NAME} (release)..."
cd "${ROOT_DIR}"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: compiled binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "Packaging ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# Generate a clean native macOS app icon (.icns)
ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"
swift - "${ICONSET_DIR}" <<'SWIFT_ICON'
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]
let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return nil }

    let inset = s * 0.09
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = bgRect.width * 0.225
    let path = CGPath(roundedRect: bgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Warm dark-slate to amber-gold gradient backdrop
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let colors = [
        NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.22, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.20, green: 0.27, blue: 0.42, alpha: 1.0).cgColor
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: s, y: s),
        options: []
    )

    // Subtle radial sun glow
    let glowColors = [
        NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.28, alpha: 0.38).cgColor,
        NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.28, alpha: 0.0).cgColor
    ] as CFArray
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: s * 0.5, y: s * 0.52),
        startRadius: s * 0.05,
        endCenter: CGPoint(x: s * 0.5, y: s * 0.52),
        endRadius: s * 0.42,
        options: []
    )
    ctx.restoreGState()

    // Crisp sun core & 8 rays
    let cx = s * 0.5
    let cy = s * 0.5
    let coreR = s * 0.165
    let rayInner = s * 0.23
    let rayOuter = s * 0.315
    let sunColor = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.36, alpha: 1.0).cgColor

    ctx.setFillColor(sunColor)
    ctx.fillEllipse(in: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2))

    ctx.setStrokeColor(sunColor)
    ctx.setLineWidth(max(1.5, s * 0.048))
    ctx.setLineCap(.round)
    for i in 0..<8 {
        let angle = CGFloat(i) * (.pi / 4.0)
        let x1 = cx + cos(angle) * rayInner
        let y1 = cy + sin(angle) * rayInner
        let x2 = cx + cos(angle) * rayOuter
        let y2 = cy + sin(angle) * rayOuter
        ctx.move(to: CGPoint(x: x1, y: y1))
        ctx.addLine(to: CGPoint(x: x2, y: y2))
    }
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (sz, filename) in specs {
    if let data = renderIcon(size: sz) {
        try? data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(filename))
    }
}
SWIFT_ICON

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"
rm -rf "$(dirname "${ICONSET_DIR}")"

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>LumaSync</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.lumasync.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LumaSync</string>
    <key>CFBundleDisplayName</key>
    <string>LumaSync</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

if [[ "${1:-}" == "--install" ]]; then
    TARGET_APP="/Applications/${APP_NAME}.app"
    if [[ ! -w "/Applications" ]]; then
        mkdir -p "${HOME}/Applications"
        TARGET_APP="${HOME}/Applications/${APP_NAME}.app"
    fi
    echo "Installing to ${TARGET_APP}..."
    rm -rf "${TARGET_APP}"
    cp -R "${APP_BUNDLE}" "${TARGET_APP}"
    echo "Installed: ${TARGET_APP}"
else
    echo "Built: ${APP_BUNDLE}"
fi
