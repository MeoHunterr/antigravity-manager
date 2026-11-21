# Antigravity Manager

A lightweight Bash script to install, update, and remove Google Antigravity on Linux (Fedora, Ubuntu, Debian, Arch Linux, etc.).

## Quick Start

Run directly via `curl`:

```bash
curl -fsSL https://raw.githubusercontent.com/MeoHunterr/antigravity-manager/main/antigravity.sh | bash
```

## Features

- **Automatic release resolution:** Queries the release API to find the latest version without requiring `jq`.
- **Fast pipe extraction:** Streams archive directly into `/opt/antigravity` via `curl | tar` without writing temporary tarballs to disk.
- **SUID sandbox setup:** Automatically applies `chown root:root` and `chmod 4755` to `chrome-sandbox` to prevent crashes on distributions with restricted unprivileged user namespaces.
- **Desktop integration:** Generates `/usr/share/applications/antigravity.desktop` with standard XDG fields, resolves application icon, and updates the desktop database.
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
- Desktop shortcut: `/usr/share/applications/antigravity.desktop`
- User configuration: `~/.config/antigravity` and `~/.gemini` (kept intact on update/uninstall)
