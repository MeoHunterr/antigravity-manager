#!/usr/bin/env bash
set -euo pipefail

API_URL_PRIMARY="https://antigravity-hub-auto-updater-974169037038.us-central1.run.app/releases"
API_URL_SECONDARY="https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases"

VERSION=""
EXECUTION_ID=""
DOWNLOAD_URL=""

fetch_latest_release() {
    local json=""
    for url in "$API_URL_PRIMARY" "$API_URL_SECONDARY"; do
        json=$(curl -fsSL --connect-timeout 4 -m 8 "$url" 2>/dev/null || true)
        if [[ "$json" =~ "version" && "$json" =~ "execution_id" ]]; then
            break
        fi
    done

    if [[ -n "$json" ]]; then
        local res=""
        if command -v python3 >/dev/null 2>&1; then
            res=$(python3 -c "import sys, json; d=json.loads(sys.argv[1]); print(d[0]['version'], d[0]['execution_id'])" "$json" 2>/dev/null || true)
        fi

        if [[ -z "$res" ]]; then
            local first_obj
            first_obj=$(echo "$json" | sed 's/},{/\n/g' | head -n 1)
            local v eid
            v=$(echo "$first_obj" | grep -o '"version"[^,]*' | cut -d'"' -f4 || true)
            eid=$(echo "$first_obj" | grep -o '"execution_id"[^,}]*' | cut -d'"' -f4 || true)
            res="$v $eid"
        fi

        read -r VERSION EXECUTION_ID <<< "$res"

        if [[ -n "$VERSION" && -n "$EXECUTION_ID" ]]; then
            DOWNLOAD_URL="https://storage.googleapis.com/antigravity-public/antigravity-hub/${VERSION}-${EXECUTION_ID}/linux-x64/Antigravity.tar.gz"
        fi
    fi
}

install_or_update() {
    local url="$DOWNLOAD_URL"
    if [[ -z "$url" ]]; then
        echo -n "Failed to fetch release automatically. Paste .tar.gz URL: "
        if [[ -r /dev/tty ]]; then
            read -r url < /dev/tty || true
        else
            read -r url || true
        fi
        if [[ -z "$url" ]]; then
            echo "URL is empty. Aborting."
            return 1
        fi
    fi

    sudo -v

    echo "Downloading and extracting Antigravity..."
    sudo rm -rf /opt/antigravity
    sudo mkdir -p /opt/antigravity

    local strip_arg=""
    local first_entry
    first_entry=$(curl -fsSL --range 0-4096 "$url" 2>/dev/null | tar -tz 2>/dev/null | head -n 1 || true)
    if [[ "$first_entry" =~ ^[^/]+/ ]]; then
        strip_arg="--strip-components=1"
    fi

    curl -fL --progress-bar "$url" | sudo tar -xz -C /opt/antigravity $strip_arg

    local nested_dir
    nested_dir=$(find /opt/antigravity -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1 || true)
    if [[ -n "$nested_dir" && ! -f /opt/antigravity/antigravity && -f "$nested_dir/antigravity" ]]; then
        sudo mv "$nested_dir"/* /opt/antigravity/ 2>/dev/null || true
        sudo rmdir "$nested_dir" 2>/dev/null || true
    fi

    local bin_file
    bin_file=$(find /opt/antigravity -maxdepth 2 -type f \( -name "antigravity" -o -name "Antigravity" \) -perm -u+x 2>/dev/null | head -n 1 || true)
    if [[ -z "$bin_file" ]]; then
        bin_file="/opt/antigravity/antigravity"
    fi
    sudo chmod +x "$bin_file" 2>/dev/null || true
    sudo ln -sf "$bin_file" /usr/local/bin/antigravity

    local sandbox_file
    sandbox_file=$(find /opt/antigravity -type f -name "chrome-sandbox" 2>/dev/null | head -n 1 || true)
    if [[ -n "$sandbox_file" && -f "$sandbox_file" ]]; then
        sudo chown root:root "$sandbox_file" || true
        sudo chmod 4755 "$sandbox_file" || true
    fi

    local icon_file
    icon_file=$(find /opt/antigravity -type f \( -iname "*.png" -o -iname "*.svg" \) 2>/dev/null | head -n 1 || true)
    if [[ -z "$icon_file" && -f /opt/antigravity/resources/app.asar ]] && command -v python3 >/dev/null 2>&1; then
        sudo python3 -c '
import struct, json, sys
try:
    with open("/opt/antigravity/resources/app.asar", "rb") as f:
        u1, total_size, u2, json_size = struct.unpack("<IIII", f.read(16))
        header = json.loads(f.read(json_size).decode("utf-8"))
        def find_icon(node):
            if "files" in node:
                for k, v in node["files"].items():
                    if k == "icon.png": return v
                    res = find_icon(v)
                    if res: return res
            return None
        info = find_icon(header)
        if info:
            f.seek(total_size + 8 + int(info["offset"]))
            with open("/opt/antigravity/icon.png", "wb") as out:
                out.write(f.read(int(info["size"])))
except Exception:
    pass
' 2>/dev/null || true
        [[ -f /opt/antigravity/icon.png ]] && icon_file="/opt/antigravity/icon.png"
    fi

    sudo tee /usr/share/applications/antigravity.desktop >/dev/null <<EOF
[Desktop Entry]
Type=Application
Name=Antigravity
Exec=/usr/local/bin/antigravity %U
Icon=${icon_file:-/opt/antigravity/icon.png}
Terminal=false
StartupNotify=true
Categories=Development;IDE;
EOF
    sudo chmod 644 /usr/share/applications/antigravity.desktop
    sudo update-desktop-database /usr/share/applications 2>/dev/null || true

    local ver_display="${VERSION:-latest}"
    echo -e "\nInstalled/Updated Antigravity v${ver_display}."
    echo "Executable: /usr/local/bin/antigravity"
    echo "Desktop file: /usr/share/applications/antigravity.desktop"
}

uninstall() {
    local confirm=""
    echo -n "Are you sure you want to uninstall Antigravity? [y/N]: "
    if [[ -r /dev/tty ]]; then
        read -r confirm < /dev/tty || true
    else
        read -r confirm || true
    fi
    if [[ ! "$confirm" =~ ^[yY]([eE][sS])?$ ]]; then
        echo "Cancelled."
        return 0
    fi

    sudo -v
    sudo rm -rf /opt/antigravity
    sudo rm -f /usr/local/bin/antigravity
    sudo rm -f /usr/share/applications/antigravity.desktop
    sudo update-desktop-database /usr/share/applications 2>/dev/null || true

    echo -e "\nAntigravity has been removed."
}

main() {
    fetch_latest_release

    local status="Not installed"
    if [[ -d /opt/antigravity && -x /usr/local/bin/antigravity ]]; then
        status="Installed (/opt/antigravity)"
    fi

    local ver_label="${VERSION:-Unavailable (Manual paste required)}"

    echo "=== Google Antigravity Manager ==="
    echo "Status: $status | Latest: $ver_label"
    echo ""
    echo "[1] Install / Update Antigravity"
    echo "[2] Uninstall Antigravity"
    echo "[0] Exit"
    echo ""

    local choice="${1:-}"
    if [[ -z "$choice" ]]; then
        echo -n "Choice [0-2]: "
        if [[ -r /dev/tty ]]; then
            read -r choice < /dev/tty || true
        else
            read -r choice || true
        fi
    fi

    case "$choice" in
        1) install_or_update ;;
        2) uninstall ;;
        0|q|Q) exit 0 ;;
        *) echo "Invalid choice." ; exit 1 ;;
    esac
}

main "$@"
