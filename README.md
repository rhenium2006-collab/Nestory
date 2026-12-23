# Nestory

Send files, photos and messages between your Mac and a browser. Files stay on your Mac.

## Get started

1. Drag Nestory from the DMG to Applications. The Apple silicon build is ad hoc signed and has not been notarized. Verify the source and checksum before opening it.
2. Open **Web Access**. To try it locally, select **Generate code**, then **Open in browser**.
3. To connect a phone, join the same [Tailscale network](https://tailscale.com/download) on both devices. Verify the Mac’s private address, select **Enable phone access**, then generate a code and scan the QR code.
4. Use **Files** or **Messages** in the browser. Select **Open in Finder** on the Mac to share files.

All paired browsers can read shared files and recent messages. Uploads are limited to 2 GiB per file. Keep port 18765 off the public internet.

English is the default. Choose Simplified Chinese in the Mac toolbar, the browser header or iOS **Settings**. Each client remembers its own choice.

Local settings and transfer data live in `~/Library/Application Support/Nestory/`. Native backups use the configured external drive.

[Setup guide](docs/Setup.txt) · [Release notes](CHANGELOG.md) · [Native backup and development](docs/architecture.md)
