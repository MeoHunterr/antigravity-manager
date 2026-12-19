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

unwrap_single_dir() {
    local dir="$1"
    local depth=0
    while (( depth < 3 )); do
        local entries=()
        local entry
        while IFS= read -r -d '' entry; do
            entries+=("$entry")
        done < <(find "$dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)

        if (( ${#entries[@]} == 1 )) && [[ -d "${entries[0]}" ]]; then
            local nested="${entries[0]}"
            local tmp_nested="$dir/.unwrap_tmp_$$_${depth}"
            sudo mv "$nested" "$tmp_nested"
            sudo bash -c 'shopt -s dotglob nullglob; mv "$1"/* "$2"/ && rmdir "$1"' _ "$tmp_nested" "$dir"
            depth=$((depth + 1))
        else
            break
        fi
    done
}

find_main_binary() {
    local root_dir="$1"
    local rel candidate=""

    # 1. Known executable names in root or bin/
    for rel in \
        "antigravity-app" \
        "antigravity" \
        "Antigravity" \
        "bin/antigravity" \
        "bin/antigravity-app" \
        "bin/Antigravity"; do
        if [[ -f "$root_dir/$rel" ]]; then
            printf '%s\n' "$rel"
            return 0
        fi
    done

    # 2. Case-insensitive *antigravity* executable in depth 1-2 (excluding resources/ and non-binaries)
    candidate=$(find "$root_dir" -maxdepth 2 \
        -path "$root_dir/resources" -prune -o \
        -type f -iname "*antigravity*" \
        ! -name "*.so" ! -name "*.so.*" \
        ! -name "*.png" ! -name "*.svg" ! -name "*.ico" \
        ! -name "*.pak" ! -name "*.bin" ! -name "*.dat" \
        ! -name "*.json" ! -name "*.txt" ! -name "*.html" ! -name "*.yml" ! -name "*.yaml" \
        ! -name "*.asar" ! -name "*.desktop" \
        -perm -u+x -print 2>/dev/null | head -n 1 || true)
    if [[ -n "$candidate" ]]; then
        printf '%s\n' "${candidate#"$root_dir"/}"
        return 0
    fi

    # 3. Fallback: largest executable binary at root (Electron main binary), excluding helpers/libs
    candidate=$(find "$root_dir" -maxdepth 1 -type f -perm -u+x \
        ! -name "chrome-sandbox" \
        ! -name "chrome_crashpad_handler" \
        ! -name "*.so" ! -name "*.so.*" \
        -printf '%s\t%P\n' 2>/dev/null | sort -rn | head -n 1 | cut -f2- || true)
    if [[ -n "$candidate" ]]; then
        printf '%s\n' "$candidate"
        return 0
    fi

    return 1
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
    sudo chmod 755 "$STAGING_DIR"

    curl -fL --progress-bar "$url" | sudo tar -xz -C "$STAGING_DIR"
    sudo chmod 755 "$STAGING_DIR"
    unwrap_single_dir "$STAGING_DIR"
    sudo chmod 755 "$STAGING_DIR"

    local bin_rel
    if ! bin_rel=$(find_main_binary "$STAGING_DIR"); then
        echo "Error: Could not locate the Antigravity executable in the downloaded archive." >&2
        echo "Your existing installation (if any) was left untouched." >&2
        return 1
    fi

    sudo rm -rf /opt/antigravity
    sudo mv "$STAGING_DIR" /opt/antigravity
    STAGING_DIR=""

    local bin_file="/opt/antigravity/$bin_rel"
    sudo chmod +x "$bin_file"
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
                    if k.lower() in ("icon.png", "antigravity.png"): return v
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
    echo "Executable: /usr/local/bin/antigravity -> $bin_file"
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
    elif [[ -d /opt/antigravity ]]; then
        status="Installed (/opt/antigravity, broken symlink)"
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
