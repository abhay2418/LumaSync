# LumaSync

A lightweight, native macOS menu bar app that automatically syncs your external DisplayPort/USB-C monitor's **real hardware backlight brightness** (via DDC/CI) to your Apple Silicon MacBook's built-in display brightness—including automatic adjustments from macOS's ambient light sensor.

Built in pure Swift (SwiftUI + AppKit + IOKit) with **zero third-party dependencies**.

## Why LumaSync?

MacBooks automatically adjust their built-in screen brightness as room lighting changes throughout the day, but external monitors don't—forcing you to repeatedly reach for the monitor's physical buttons.

**LumaSync** bridges that gap:
- Reads your MacBook's live auto-adjusted brightness (`DisplayServicesGetBrightness`).
- Maps it through a customizable brightness curve (because external monitors and MacBook Retina screens rarely match 1:1).
- Sends real **DDC/CI luminance commands (VCP `0x10`)** directly over DisplayPort/USB-C using Apple Silicon's `IOAVService` I²C interface—adjusting the monitor's actual physical backlight instead of drawing a dim software overlay.

## Features

- **True hardware brightness control (DDC/CI):** Controls the monitor's real backlight via I²C-over-DisplayPort-AUX.
- **Automatic ambient-light sync:** Follows both macOS Auto-Brightness changes and your MacBook keyboard brightness keys.
- **Zero-jolt first-run auto-calibration:** On first launch, LumaSync aligns its offset to match your monitor's current brightness instead of suddenly flashing brighter or dimmer.
- **Live tunable brightness curve:**
  - Interactive transfer-curve preview graph (`Mac % → External %`)
  - **Offset** (`-40%` to `+40%`), **Curve / Gamma** (`0.5` to `2.0`), and **Min / Max** clamps
  - One-click **Match Now** calibration and quick presets (`1:1`, `Balanced`, `Night`)
- **Manual override without fighting you:** Dragging the external brightness slider pauses sync cleanly and offers **Save as Offset** or **Resume**.
- **Hardware-friendly writes:** Coalesces rapid updates, debounces ambient-light ripples, and never sends redundant DDC writes when brightness hasn't changed (protecting monitor EEPROM longevity).
- **Sleep/wake, hot-plug & clamshell resilience:** Automatically re-probes DDC/CI after wake or monitor reconnect, and gracefully pauses auto-sync when the MacBook lid is closed.
- **Start at Login:** Built-in toggle manages a lightweight user LaunchAgent (`~/Library/LaunchAgents/com.lumasync.app.plist`).

## Requirements

- **Apple Silicon Mac** (M1 / M2 / M3 / M4) running **macOS 14 (Sonoma) or later**
- An external monitor with **DDC/CI** support (enabled in the monitor's on-screen menu; usually on by default) connected via **USB-C / DisplayPort** (direct USB-C to DisplayPort cables work most reliably)
- **Xcode Command Line Tools** (`xcode-select --install`) to build from source

## Quick Start

```bash
git clone https://github.com/abhay2418/LumaSync.git
cd LumaSync
./scripts/build-app.sh --install
open /Applications/LumaSync.app
```

> `./scripts/build-app.sh --install` compiles a release binary (`swift build -c release`), generates the app icon, bundles and ad-hoc signs `dist/LumaSync.app`, and installs it to `/Applications/LumaSync.app` (falling back to `~/Applications/LumaSync.app` if `/Applications` is not writable).

## Using LumaSync

1. Click the **sun icon + brightness %** in your macOS menu bar.
2. Use the top-right toggle to pause or resume **Auto-Sync**.
3. Drag the main slider anytime to set your external monitor's hardware brightness directly.
4. Expand **Tune Brightness Curve** to shape how your monitor tracks your MacBook:
   - Adjust your external monitor until it visually matches your MacBook, then click **Match Now** (or **Save as Offset**) to shift the curve through that exact point.
   - Lower **Curve (< 1.0)** to keep your external monitor brighter at mid-range Mac brightness; raise **Curve (> 1.0)** to keep it dimmer.
   - Set **Min** and **Max** bounds to prevent the monitor from ever getting too dark or too harsh.
5. Check **At Login** in the footer to launch LumaSync automatically on sign-in.
6. **Right-click** the menu bar icon for quick actions (Pause/Resume, Match Current Brightness, Reconnect, Quit).

## CLI Diagnostics

You can verify DDC/CI compatibility with your monitor directly from Terminal:

```bash
# Read MacBook brightness and external monitor DDC/CI luminance (read-only)
/Applications/LumaSync.app/Contents/MacOS/LumaSync --probe

# Test hardware write + readback + restore (temporarily steps brightness by 1% and restores it)
/Applications/LumaSync.app/Contents/MacOS/LumaSync --verify-write
```

## Project Structure

```text
LumaSync/
├── Package.swift
├── scripts/
│   └── build-app.sh                     # Release build, icon generation, .app packaging & install
└── Sources/LumaSync/
    ├── LumaSyncApp.swift                # Entry point, NSStatusItem, NSPopover, CLI diagnostics
    ├── SyncEngine.swift                 # Polling loop, debouncing, smooth stepping, sleep/wake recovery
    ├── DDCController.swift              # Thread-safe Apple Silicon IOAVService DDC/CI engine
    ├── BuiltInBrightnessReader.swift    # DisplayServices built-in brightness reader
    ├── BrightnessMapper.swift           # Tunable gamma/range/offset mapping & calibration math
    ├── PopoverView.swift                # SwiftUI popover UI & live Canvas transfer curve graph
    └── LaunchAtLoginManager.swift       # User LaunchAgent manager
```

## Troubleshooting

- **Monitor shows disconnected / `--probe` returns no response:**
  - Check your monitor's physical OSD menu and ensure **DDC/CI** is set to **On**.
  - Some HDMI ports, cheap dongles, or DisplayLink adapters block DDC/CI; a direct **USB-C to DisplayPort** cable is recommended.
  - Click **Reconnect** in the LumaSync popover after waking or replugging.
- **Uninstall:** Quit LumaSync (uncheck **At Login** first if enabled), then delete `/Applications/LumaSync.app`.

## License

[MIT](LICENSE)
