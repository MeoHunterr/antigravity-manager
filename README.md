# Antigravity Manager

A lightweight Bash script to install, update, and remove Google Antigravity on Linux — supporting both traditional distributions (Fedora, Ubuntu, Debian, Arch Linux, etc.) and immutable distributions (Bazzite, Fedora Silverblue, Universal Blue).

## Quick Start

Run directly via `curl` (as a regular user, **do not** run with `sudo`):

```bash
curl -fsSL https://raw.githubusercontent.com/MeoHunterr/antigravity-manager/main/antigravity.sh | bash
```

## Features

- **Immutable distro ready:** Installs the desktop entry into `~/.local/share/applications/antigravity.desktop` (avoiding read-only `/usr` partitions on Bazzite / Silverblue / Universal Blue) and restores SELinux contexts via `restorecon` when available.
- **Automatic release resolution:** Queries the release API to find the latest version without requiring `jq`.
- **Safe atomic updates:** Streams and extracts the archive into a temporary staging directory before swapping `/opt/antigravity`, keeping your existing installation intact if a download fails.
- **SUID sandbox setup:** Automatically applies `chown root:root` and `chmod 4755` to `chrome-sandbox` to prevent crashes on distributions with restricted unprivileged user namespaces.
- **Desktop integration:** Generates `~/.local/share/applications/antigravity.desktop` with standard XDG fields (`StartupWMClass`, icon resolution / `app.asar` extraction) and updates the desktop database.
- **One-liner compatible:** Reads user input from `/dev/tty` so prompts work when piped to `bash`.

## Local Usage

```bash
chmod +x antigravity.sh

# Interactive menu
./antigravity.sh

# Direct flags / options
./antigravity.sh 1   # Install / Update
./antigravity.sh 2   # Uninstall
./antigravity.sh 0   # Exit
```

## Paths

- Install directory: `/opt/antigravity`
- Binary symlink: `/usr/local/bin/antigravity`
- Desktop shortcut: `~/.local/share/applications/antigravity.desktop`
- User configuration: `~/.config/antigravity` and `~/.gemini` (kept intact on update/uninstall)
