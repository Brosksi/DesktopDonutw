# DesktopDonutw

A macOS desktop widget with a 3D ASCII donut, live system stats, network graph, VPN status, and headphone visualization.

## Install

```bash
curl -L https://github.com/Brosksi/DesktopDonutw/releases/latest/download/DesktopDonutw.zip -o /tmp/DesktopDonutw.zip && unzip -o /tmp/DesktopDonutw.zip -d /Applications && rm /tmp/DesktopDonutw.zip && open /Applications/DesktopDonutw.app
```

> **First launch**: macOS Gatekeeper will block it since it's not App Store signed. Go to **System Settings → Privacy & Security** — scroll down and click **"Open Anyway"**.

## Usage

| Action | Result |
|---|---|
| **Single-click** | Toggle stats panel |
| **Double-click** | Switch shape (donut ↔ chip) |
| **Triple-click** | Toggle headphones on/off |
| **Right-click** (two fingers) | Lock Position / Unlock Position / Quit |

The widget stays on your desktop below all app windows. Drag to reposition. Position auto-saves.

## Auto-start on login

```bash
launchctl load ~/Library/LaunchAgents/com.desktopdonutw.plist
```

## Build from source

Open `DesktopDonutw.xcodeproj` in Xcode and run. No external dependencies.
