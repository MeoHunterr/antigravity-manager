#!/usr/bin/env bash
set -euo pipefail

API_URL_PRIMARY="https://antigravity-hub-auto-updater-974169037038.us-central1.run.app/releases"
API_URL_SECONDARY="https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases"

VERSION=""
EXECUTION_ID=""
DOWNLOAD_URL=""
STAGING_DIR=""

cleanup() {
    if [[ -n "${STAGING_DIR:-}" && -d "$STAGING_DIR" ]]; then
        sudo rm -rf "$STAGING_DIR" 2>/dev/null || true
    fi
}
trap cleanup EXIT

read_input() {
    local __var="$1"
    local __val=""
    if (exec </dev/tty) 2>/dev/null; then
        read -r __val </dev/tty || true
    else
        read -r __val || true
    fi
    printf -v "$__var" '%s' "$__val"
}

check_requirements() {
    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        echo "Error: Please run this script as a regular user (without sudo)." >&2
        echo "The script will prompt for sudo automatically when needed." >&2
        exit 1
    fi

    local arch
    arch=$(uname -m)
    if [[ "$arch" != "x86_64" ]]; then
        echo "Error: Unsupported architecture '$arch'. Only x86_64 is currently supported." >&2
        exit 1
    fi

    local missing=()
    local cmd
    for cmd in curl tar sudo; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done
    if (( ${#missing[@]} > 0 )); then
        echo "Error: Missing required command(s): ${missing[*]}" >&2
        exit 1
    fi
}

fetch_latest_release() {
    local json=""
    for url in "$API_URL_PRIMARY" "$API_URL_SECONDARY"; do
        json=$(curl -fsSL --connect-timeout 4 -m 8 "$url" 2>/dev/null || true)
        if [[ "$json" == *'"version"'* && "$json" == *'"execution_id"'* ]]; then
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

        read -r VERSION EXECUTION_ID <<< "$res" || true

        if [[ -n "$VERSION" && -n "$EXECUTION_ID" ]]; then
            DOWNLOAD_URL="https://storage.googleapis.com/antigravity-public/antigravity-hub/${VERSION}-${EXECUTION_ID}/linux-x64/Antigravity.tar.gz"
        fi
    fi
}

install_or_update() {
    local url="$DOWNLOAD_URL"
    if [[ -z "$url" ]]; then
        echo -n "Failed to fetch release automatically. Paste .tar.gz URL: "
        read_input url
        if [[ -z "$url" ]]; then
            echo "URL is empty. Aborting."
            return 1
        fi
    fi

    sudo -v

    echo "Downloading and extracting Antigravity..."
    sudo mkdir -p /opt
    STAGING_DIR=$(sudo mktemp -d /opt/antigravity.staging.XXXXXX)

    local tar_args=(-xz -C "$STAGING_DIR")
    local first_entry
    first_entry=$(curl -fsSL --range 0-4096 "$url" 2>/dev/null | tar -tz 2>/dev/null | head -n 1 || true)
    if [[ "$first_entry" =~ ^[^/]+/ ]]; then
        tar_args+=(--strip-components=1)
    fi

    curl -fL --progress-bar "$url" | sudo tar "${tar_args[@]}"

    local nested_dir
    nested_dir=$(find "$STAGING_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1 || true)
    if [[ -n "$nested_dir" && ! -f "$STAGING_DIR/antigravity" && -f "$nested_dir/antigravity" ]]; then
        sudo bash -c 'shopt -s dotglob nullglob; mv "$1"/* "$2"/ && rmdir "$1"' _ "$nested_dir" "$STAGING_DIR" 2>/dev/null || true
    fi

    sudo chmod 755 "$STAGING_DIR"
    sudo rm -rf /opt/antigravity
    sudo mv "$STAGING_DIR" /opt/antigravity
    STAGING_DIR=""

    local bin_file
    bin_file=$(find /opt/antigravity -maxdepth 2 -type f \( -name "antigravity" -o -name "Antigravity" \) -perm -u+x 2>/dev/null | head -n 1 || true)
    if [[ -z "$bin_file" ]]; then
        bin_file="/opt/antigravity/antigravity"
    fi
    sudo chmod +x "$bin_file" 2>/dev/null || true
    sudo mkdir -p /usr/local/bin
    sudo ln -sf "$bin_file" /usr/local/bin/antigravity

    local sandbox_file
    sandbox_file=$(find /opt/antigravity -type f -name "chrome-sandbox" 2>/dev/null | head -n 1 || true)
    if [[ -n "$sandbox_file" && -f "$sandbox_file" ]]; then
        sudo chown root:root "$sandbox_file" || true
        sudo chmod 4755 "$sandbox_file" || true
    fi

    if command -v restorecon >/dev/null 2>&1; then
        sudo restorecon -RF /opt/antigravity 2>/dev/null || true
    fi

    local icon_file
    icon_file=$(find /opt/antigravity -maxdepth 4 -type f \( -iname "antigravity.png" -o -iname "antigravity.svg" -o -iname "icon.png" -o -iname "code.png" \) 2>/dev/null | head -n 1 || true)
    if [[ -z "$icon_file" && -f /opt/antigravity/resources/app.asar ]] && command -v python3 >/dev/null 2>&1; then
        sudo python3 -c '
import struct, json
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
        if [[ -f /opt/antigravity/icon.png ]]; then
            sudo chmod 644 /opt/antigravity/icon.png 2>/dev/null || true
            icon_file="/opt/antigravity/icon.png"
        fi
    fi
    if [[ -z "$icon_file" ]]; then
        icon_file=$(find /opt/antigravity -type f \( -iname "*.png" -o -iname "*.svg" \) 2>/dev/null | head -n 1 || true)
    fi

    local desktop_dir="$HOME/.local/share/applications"
    local desktop_file="$desktop_dir/antigravity.desktop"
    mkdir -p "$desktop_dir"
    cat > "$desktop_file" <<EOF
[Desktop Entry]
Type=Application
Name=Antigravity
Comment=Google Antigravity
Exec=/usr/local/bin/antigravity %U
Icon=${icon_file:-/opt/antigravity/icon.png}
Terminal=false
StartupNotify=true
StartupWMClass=Antigravity
Categories=Development;IDE;
EOF
    chmod 644 "$desktop_file"
    update-desktop-database "$desktop_dir" 2>/dev/null || true

    local ver_display="${VERSION:-latest}"
    echo -e "\nInstalled/Updated Antigravity v${ver_display}."
    echo "Executable: /usr/local/bin/antigravity"
    echo "Desktop file: $desktop_file"
}

uninstall() {
    local confirm=""
    echo -n "Are you sure you want to uninstall Antigravity? [y/N]: "
    read_input confirm
    if [[ ! "$confirm" =~ ^[yY]([eE][sS])?$ ]]; then
        echo "Cancelled."
        return 0
    fi

    sudo -v
    sudo rm -rf /opt/antigravity
    sudo rm -f /usr/local/bin/antigravity
    rm -f "$HOME/.local/share/applications/antigravity.desktop"
    update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
    if [[ -f /usr/share/applications/antigravity.desktop ]]; then
        sudo rm -f /usr/share/applications/antigravity.desktop 2>/dev/null || true
        sudo update-desktop-database /usr/share/applications 2>/dev/null || true
    fi

    echo -e "\nAntigravity has been removed."
}

main() {
    check_requirements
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
        read_input choice
    fi

    case "$choice" in
        1) install_or_update ;;
        2) uninstall ;;
        0|q|Q) exit 0 ;;
        *) echo "Invalid choice." ; exit 1 ;;
    esac
}

main "$@"
