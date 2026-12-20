# Nestory v0.2.0 Beta

**Your Mac. Your storage. Your personal cloud.**

Nestory is a self-hosted personal cloud that turns your Mac
into a private space for storing, accessing, and sharing files
across your devices.

This release introduces a standalone macOS application with
a built-in web server, making Nestory easier to install and
use than ever before.

No Python installation, Xcode, or manual server configuration
is required.

## What's New

### Standalone macOS Application

- Install Nestory directly from a DMG package.
- Built-in Python runtime and FastAPI server.
- Automatic server startup when launching the application.
- Menu bar integration for quick access.
- No external runtime dependencies required.

### Built-in Web Interface

- Access your Mac directly from a web browser.
- Responsive interface for mobile and desktop devices.
- No dedicated mobile application required for web transfers.
- Upload and download files from a dedicated shared folder.

### QR Code Pairing

- Connect your devices by scanning a QR code.
- One-time pairing codes with a two-minute expiration.
- Session-based authentication.
- Disconnect all paired devices directly from your Mac.

### File & Text Transfer

- Upload photos, videos, documents, and other files.
- Download shared files directly from your browser.
- Send text and links between your Mac and mobile devices.
- Support for multiple file uploads.
- Automatic filename conflict handling.
- Support for individual files up to 2 GiB.

### Privacy & Remote Access

- Local-only access by default.
- Optional private network access through Tailscale.
- No public IP address or router port forwarding required.
- Files remain stored on your Mac.
- Web access is restricted to a dedicated shared folder.

## Installation

1. Download `Nestory-arm64.dmg` from the Assets section below.
2. Open the DMG file.
3. Drag Nestory into your Applications folder.
4. Launch Nestory.
5. Open the Web Connection section.
6. Generate a pairing code and connect your device.

## Remote Access

To access Nestory from outside your local network:

1. Install Tailscale on your Mac and mobile device.
2. Connect both devices to the same Tailscale network.
3. Enable mobile access in Nestory.
4. Generate a pairing QR code.
5. Scan the QR code with your mobile device.
6. Start transferring files directly from your browser.

Download Tailscale:
https://tailscale.com/download

## System Requirements

- macOS 14.0 or later
- Apple Silicon Mac (M1 or newer)
- A modern web browser
- Tailscale for remote access

## Downloads

| File | Description |
|------|-------------|
| Nestory-arm64.dmg | macOS installer for Apple Silicon |
| Nestory-arm64.dmg.sha256 | SHA-256 checksum for integrity verification |

## Known Limitations

- This is a beta release.
- The application is ad-hoc signed and has not been
  notarized by Apple. macOS Gatekeeper may prevent it
  from opening.
- Intel-based Macs are not supported by this build.
- The maximum individual file size is 2 GiB.
- Browser-based transfers require the browser to remain open.
- Automatic photo backup is not available through the
  web interface.
- The Mac must remain awake and connected to the network
  for remote access.
- Remote access over Tailscale requires further real-device
  testing.

## Security Notice

Nestory is designed for use on trusted private networks.

Do not expose the web server directly to the public Internet.
Use Tailscale for remote access, and only pair devices
you trust.

All paired devices share access to the same web transfer
folder and recent text messages.

## Roadmap

- [ ] English localization
- [ ] Automatic application updates
- [ ] Custom storage directory selection
- [ ] Improved mobile web experience
- [ ] Resumable browser uploads
- [ ] Device management
- [ ] Intel Mac support
- [ ] Apple Developer ID signing and notarization
- [ ] Enhanced photo and video management

## Feedback

Bug reports, feature requests, and contributions are welcome.

If you encounter any issues, please open a GitHub Issue
with your macOS version, device information, and steps
to reproduce the problem.

---

Built for people who want to keep their data on their
own devices.
