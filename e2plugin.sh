#!/bin/sh
# ============================================================
#  Enigma2 ChannelTint Plugin Installer
#  Version 1.3.0
#
#  Installs / upgrades / rolls back ANY Enigma2 plugin
#  from a local file or HTTP(S) URL.
#
#  Formats: .tar.gz .tgz .tar.xz .txz .tar.bz2 .tbz2 .tbz .tar .zip .ipk
#
#  Safety:
#   - No certificate bypass
#   - Optional SHA256 sidecar verification (<file>.sha256)
#   - Extracts to temp, inspects, then copies only the plugin dir
#   - Backup + automatic rollback on failure
#   - Dry-run mode
#   - No automatic Enigma2 restart
# ============================================================

set -u

PROG=$(basename "$0")
SCRIPT_VERSION="1.3.0"

# ---------------- Config ----------------
EXTENSIONS_DIR="${E2_EXTENSIONS_DIR:-/usr/lib/enigma2/python/Plugins/Extensions}"
BACKUP_ROOT="${E2_BACKUP_ROOT:-/var/volatile/tmp/e2_installer_backups}"
TMP_BASE="${TMPDIR:-/var/volatile/tmp}"
LOG_FILE="${TMP_BASE}/e2_installer.log"

# ---------------- Colors ----------------
if [ -t 1 ] && [ "${NO_COLOR:-}" = "" ]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
    BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; BOLD=''; NC=''
fi

# ---------------- State ----------------
SOURCE=""
PLUGIN_NAME=""
FORCE=0
DRY_RUN=0
KEEP_BACKUP=0
QUIET=0
MODE="install"
ROLLBACK_NAME=""
WORK_DIR=""
BACKUP_PATH=""
TARGET_DIR=""

# ---------------- Logging ----------------
_ts() { date '+%Y-%m-%d %H:%M:%S'; }
_strip() { printf '%b' "$*" | sed 's/\x1b\[[0-9;]*m//g'; }
_logfile() { [ -n "$LOG_FILE" ] && printf '%s %s\n' "$(_ts)" "$(_strip "$*")" >> "$LOG_FILE" 2>/dev/null || true; }

say() { [ "$QUIET" = "1" ] || printf '%b\n' "$*"; _logfile "$*"; }
say_always() { printf '%b\n' "$*"; _logfile "$*"; }

info() { say "${CYAN}> $*${NC}"; }
ok()   { say "${GREEN}✓ $*${NC}"; }
warn() { say "${YELLOW}⚠ $*${NC}"; }
err()  { say_always "${RED}❌ $*${NC}"; }
die()  { err "$*"; exit 1; }

# ---------------- Cleanup ----------------
cleanup() {
    [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ] && rm -rf "$WORK_DIR" >/dev/null 2>&1
    return 0
}
trap cleanup EXIT INT TERM HUP

# ---------------- Help ----------------
usage() {
    cat <<EOF
Enigma2 Universal Plugin Installer v${SCRIPT_VERSION}

Usage:
  $PROG <source> [options]
  $PROG -r <plugin-name> [options]
  $PROG -l
  $PROG -h

Source:
  Local file or HTTP(S) URL.
  Supports: .tar.gz .tgz .tar.xz .txz .tar.bz2 .tbz2 .tbz .tar .zip .ipk

Options:
  -n, --name NAME         Plugin folder name (auto-detected if omitted)
  -d, --dir DIR           Extensions directory
                          (default: $EXTENSIONS_DIR)
  -b, --backup-dir DIR    Backup root directory
                          (default: $BACKUP_ROOT)
  -f, --force             Do not prompt; overwrite existing plugin
  -D, --dry-run           Show what would be done, change nothing
  -k, --keep-backup       Keep backup after successful install
  -q, --quiet             Less output
  -r, --rollback NAME     Roll back a previously backed-up plugin
  -l, --list-backups      List available backups
  -h, --help              Show this help

Examples:
  $PROG /tmp/ChannelTint.tar.gz
  $PROG https://raw.githubusercontent.com/Ham-ahmed/3011/refs/heads/main/ChannelTint.tar.gz -n ChannelTint -f
  $PROG /tmp/plugin.ipk
  $PROG -l
  $PROG -r ChannelTint
EOF
}

# ---------------- Tools ----------------
have() { command -v "$1" >/dev/null 2>&1; }

check_tools() {
    [ "$(id -u)" = "0" ] || die "Run as root."
    have tar || die "tar not found."
    if ! have wget && ! have curl; then
        die "wget or curl is required for URL downloads."
    fi
}

download() {
    if have wget; then
        wget -q -O "$2" "$1"
    else
        curl -fsSL -o "$2" "$1"
    fi
}

sha256_of() {
    if have sha256sum; then
        sha256sum "$1" 2>/dev/null | awk '{print $1}'
    elif have busybox && busybox sha256sum </dev/null >/dev/null 2>&1; then
        busybox sha256sum "$1" 2>/dev/null | awk '{print $1}'
    elif have openssl; then
        openssl dgst -sha256 "$1" 2>/dev/null | awk '{print $NF}'
    else
        echo ""
    fi
}

# verify_sha256 <file> <sidecar-source>
# 0=verified  1=mismatch  2=sidecar not available
verify_sha256() {
    local f="$1" side="$2" expected actual tmp_side

    actual=$(sha256_of "$f")
    [ -z "$actual" ] && return 2

    tmp_side="${WORK_DIR}/pkg.sha256"
    if printf '%s' "$side" | grep -qE '^https?://'; then
        download "$side" "$tmp_side" 2>/dev/null || return 2
    else
        if [ -f "$side" ]; then
            cp "$side" "$tmp_side" 2>/dev/null || return 2
        else
            return 2
        fi
    fi
    [ -s "$tmp_side" ] || return 2

    expected=$(awk '{print $1}' "$tmp_side" | head -1 | tr 'A-F' 'a-f')
    actual=$(printf '%s' "$actual" | tr 'A-F' 'a-f')
    [ -n "$expected" ] && [ "$expected" = "$actual" ]
    return $?
}

# ---------------- Extraction ----------------
extract_archive() {
    local f="$1" out="$2"
    case "$f" in
        *.tar.gz|*.tgz)          tar -xzf "$f" -C "$out" 2>/dev/null ;;
        *.tar.xz|*.txz)          tar -xJf "$f" -C "$out" 2>/dev/null ;;
        *.tar.bz2|*.tbz2|*.tbz)  tar -xjf "$f" -C "$out" 2>/dev/null ;;
        *.tar)                   tar -xf  "$f" -C "$out" 2>/dev/null ;;
        *.zip)
            if have unzip; then
                unzip -q "$f" -d "$out" 2>/dev/null
            elif have python3; then
                python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$f" "$out" 2>/dev/null
            elif have python; then
                python -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$f" "$out" 2>/dev/null
            else
                return 1
            fi
            ;;
        *) return 1 ;;
    esac
}

# ---------------- Plugin detection ----------------
is_plugin_dir() {
    [ -d "$1" ] || return 1
    [ -f "$1/plugin.py" ] || [ -f "$1/__init__.py" ] || [ -f "$1/plugin.xml" ]
}

find_plugin_root() {
    # $1 = extract dir, $2 = name hint
    local ext="$1" name="$2" p d cand

    if [ -n "$name" ]; then
        for p in \
            "${ext}/usr/lib/enigma2/python/Plugins/Extensions/${name}" \
            "${ext}/Extensions/${name}" \
            "${ext}/Plugins/Extensions/${name}" \
            "${ext}/${name}"
        do
            if is_plugin_dir "$p"; then printf '%s' "$p"; return 0; fi
        done
    fi

    p="${ext}/usr/lib/enigma2/python/Plugins/Extensions"
    if [ -d "$p" ]; then
        for d in "$p"/*; do
            [ -d "$d" ] || continue
            if is_plugin_dir "$d"; then printf '%s' "$d"; return 0; fi
        done
    fi

    if is_plugin_dir "$ext"; then printf '%s' "$ext"; return 0; fi

    cand=$(find "$ext" -type f -name "plugin.py" 2>/dev/null | head -1)
    [ -n "$cand" ] && { dirname "$cand"; return 0; }

    cand=$(find "$ext" -type f -name "__init__.py" 2>/dev/null | head -1)
    [ -n "$cand" ] && { dirname "$cand"; return 0; }

    return 1
}

# ---------------- Backup / Rollback ----------------
backup_existing() {
    local t="$1" name="$2" backup
    [ -d "$t" ] || return 0
    mkdir -p "$BACKUP_ROOT" 2>/dev/null || return 1
    backup="${BACKUP_ROOT}/${name}.$(date +%Y%m%d-%H%M%S)"
    if cp -a "$t" "$backup" 2>/dev/null; then
        BACKUP_PATH="$backup"
        printf '%s\n' "$backup" > "${BACKUP_ROOT}/${name}.latest" 2>/dev/null
        return 0
    fi
    return 1
}

list_backups() {
    if [ ! -d "$BACKUP_ROOT" ]; then
        say "No backups directory at $BACKUP_ROOT"
        return 0
    fi
    local found=0 d
    for d in "$BACKUP_ROOT"/*; do
        [ -d "$d" ] || continue
        found=1
        printf '  %s\n' "$(basename "$d")"
    done
    [ "$found" = "1" ] || say "No backups found."
}

do_rollback() {
    local name="$1" pointer src dest
    pointer="${BACKUP_ROOT}/${name}.latest"
    [ -f "$pointer" ] || die "No '.latest' pointer for '$name'. Use -l to list backups."
    src=$(cat "$pointer")
    [ -d "$src" ] || die "Backup path '$src' is missing."
    dest="${EXTENSIONS_DIR}/${name}"
    info "Rolling back '$name'"
    info "  from: $src"
    info "  to:   $dest"
    if [ "$DRY_RUN" = "1" ]; then
        say "${BOLD}[dry-run]${NC} nothing changed"
        return 0
    fi
    [ -d "$dest" ] && rm -rf "$dest"
    cp -a "$src" "$dest" || die "Rollback copy failed"
    ok "Rolled back '$name'"
}

# ---------------- IPK ----------------
install_ipk() {
    local f="$1"
    if [ "$DRY_RUN" = "1" ]; then
        say "${BOLD}[dry-run]${NC} would run: opkg install $f"
        return 0
    fi
    have opkg || die "opkg not found; cannot install .ipk"
    info "Installing via opkg: $f"
    opkg install "$f" || die "opkg install failed"
    ok "opkg install succeeded"
}

# ---------------- Main install ----------------
install_plugin() {
    local src="$1" local_file="" root name target fail

    WORK_DIR="${TMP_BASE}/e2_installer_$$"
    mkdir -p "$WORK_DIR" || die "Cannot create work dir $WORK_DIR"

    # 1) Fetch
    if printf '%s' "$src" | grep -qE '^https?://'; then
        local_file="${WORK_DIR}/pkg.$(basename "${src%%\?*}")"
        info "Downloading: $src"
        download "$src" "$local_file" || die "Download failed"
        [ -s "$local_file" ] || die "Downloaded file is empty"
        ok "Downloaded ($(wc -c < "$local_file" | tr -d ' ') bytes)"

        local st
        verify_sha256 "$local_file" "${src}.sha256"; st=$?
        [ "$st" = "0" ] && ok "SHA256 verified"
        [ "$st" = "1" ] && die "SHA256 mismatch (possible tampering)"
        [ "$st" = "2" ] && warn "No SHA256 sidecar available at ${src}.sha256"
    else
        [ -f "$src" ] || die "Local file not found: $src"
        local_file="$src"
        info "Using local file: $local_file"
        if [ -f "${src}.sha256" ]; then
            local st
            verify_sha256 "$local_file" "${src}.sha256"; st=$?
            [ "$st" = "0" ] && ok "SHA256 verified"
            [ "$st" = "1" ] && die "SHA256 mismatch"
        fi
    fi

    # 2) IPK short-circuit
    case "$local_file" in
        *.ipk) install_ipk "$local_file"; return 0 ;;
    esac

    # 3) Extract to temp
    local extract="${WORK_DIR}/extract"
    mkdir -p "$extract" || die "Cannot create $extract"
    info "Extracting..."
    extract_archive "$local_file" "$extract" || die "Extraction failed or unsupported format"
    ok "Extracted"

    # 4) Locate plugin root
    root=$(find_plugin_root "$extract" "$PLUGIN_NAME") \
        || die "Could not locate a valid plugin (needs plugin.py / __init__.py / plugin.xml)"
    ok "Plugin root: $root"

    # 5) Determine name
    name="$PLUGIN_NAME"
    if [ -z "$name" ]; then
        if [ "$root" = "$extract" ]; then
            die "Archive is the plugin contents directly. Please specify -n NAME."
        fi
        name=$(basename "$root")
    fi
    [ -n "$name" ] || die "Cannot determine plugin name (use -n NAME)"
    info "Plugin name: $name"

    target="${EXTENSIONS_DIR}/${name}"
    TARGET_DIR="$target"

    # 6) Sanity
    if [ ! -f "$root/plugin.py" ] && [ ! -f "$root/__init__.py" ] && [ ! -f "$root/plugin.xml" ]; then
        die "Plugin at '$root' is missing plugin.py / __init__.py / plugin.xml"
    fi

    # 7) Dry-run
    if [ "$DRY_RUN" = "1" ]; then
        say ""
        say "${BOLD}DRY RUN — no changes made${NC}"
        say "Would install: $root"
        say "To:            $target"
        [ -d "$target" ] && say "Existing target will be backed up first."
        return 0
    fi

    # 8) Confirmation
    if [ -d "$target" ] && [ "$FORCE" = "0" ]; then
        if [ ! -t 0 ]; then
            die "Plugin '$name' already exists. Use --force (no TTY to prompt)."
        fi
        printf '%b' "${YELLOW}Plugin '$name' already exists at $target. Overwrite? [y/N] ${NC}"
        read -r ans || ans=""
        case "$ans" in y|Y|yes|YES) ;; *) die "Aborted by user" ;; esac
    fi

    # 9) Backup
    if [ -d "$target" ]; then
        info "Backing up existing installation..."
        if backup_existing "$target" "$name"; then
            ok "Backup: $BACKUP_PATH"
        else
            warn "Backup failed — rollback will not be possible"
            BACKUP_PATH=""
        fi
    fi

    # 10) Install
    info "Installing to $target ..."
    mkdir -p "$EXTENSIONS_DIR" || die "Cannot create $EXTENSIONS_DIR"
    [ -d "$target" ] && rm -rf "$target"
    if ! cp -a "$root" "$target"; then
        err "Copy failed"
        if [ -n "$BACKUP_PATH" ] && [ -d "$BACKUP_PATH" ]; then
            rm -rf "$target"
            cp -a "$BACKUP_PATH" "$target" 2>/dev/null && warn "Rolled back to previous version"
        fi
        return 1
    fi

    # 11) Permissions
    find "$target" -type d -exec chmod 755 {} \; 2>/dev/null
    find "$target" -type f -exec chmod 644 {} \; 2>/dev/null
    find "$target" -type f \( -name "*.so" -o -name "*.sh" -o -name "*.bin" \) -exec chmod 755 {} \; 2>/dev/null
    chown -R root:root "$target" 2>/dev/null

    # 12) Verify
    info "Verifying installation..."
    fail=0
    [ -d "$target" ] || fail=1
    { [ -f "$target/plugin.py" ] || [ -f "$target/__init__.py" ] || [ -f "$target/plugin.xml" ]; } || fail=1

    if [ "$fail" = "1" ]; then
        err "Post-install verification failed"
        if [ -n "$BACKUP_PATH" ] && [ -d "$BACKUP_PATH" ]; then
            rm -rf "$target"
            cp -a "$BACKUP_PATH" "$target" 2>/dev/null && warn "Rolled back to previous version"
        fi
        return 1
    fi

    # 13) Cleanup backup unless kept
    if [ "$KEEP_BACKUP" = "0" ] && [ -n "$BACKUP_PATH" ]; then
        rm -rf "$BACKUP_PATH" 2>/dev/null
        rm -f "${BACKUP_ROOT}/${name}.latest" 2>/dev/null
        BACKUP_PATH=""
    fi

    return 0
}

# ---------------- Args ----------------
parse_args() {
    [ $# -eq 0 ] && { usage; exit 1; }

    while [ $# -gt 0 ]; do
        case "$1" in
            -n|--name)       [ $# -ge 2 ] || die "Missing value for $1"; PLUGIN_NAME="$2"; shift 2 ;;
            -d|--dir)        [ $# -ge 2 ] || die "Missing value for $1"; EXTENSIONS_DIR="$2"; shift 2 ;;
            -b|--backup-dir) [ $# -ge 2 ] || die "Missing value for $1"; BACKUP_ROOT="$2"; shift 2 ;;
            -f|--force)      FORCE=1; shift ;;
            -D|--dry-run)    DRY_RUN=1; shift ;;
            -k|--keep-backup)KEEP_BACKUP=1; shift ;;
            -q|--quiet)      QUIET=1; shift ;;
            -r|--rollback)   [ $# -ge 2 ] || die "Missing value for $1"; MODE="rollback"; ROLLBACK_NAME="$2"; shift 2 ;;
            -l|--list-backups) MODE="list"; shift ;;
            -h|--help)       usage; exit 0 ;;
            --)              shift; break ;;
            -*)              die "Unknown option: $1 (try --help)" ;;
            *)               if [ -z "$SOURCE" ]; then SOURCE="$1"; else die "Unexpected argument: $1"; fi; shift ;;
        esac
    done

    while [ $# -gt 0 ]; do
        if [ -z "$SOURCE" ]; then SOURCE="$1"; else die "Unexpected argument: $1"; fi
        shift
    done
}

# ---------------- Main ----------------
main() {
    parse_args "$@"

    case "$MODE" in
        list)
            list_backups
            exit 0
            ;;
        rollback)
            check_tools
            do_rollback "$ROLLBACK_NAME"
            exit 0
            ;;
    esac

    [ -n "$SOURCE" ] || { usage; exit 1; }
    check_tools

    if install_plugin "$SOURCE"; then
        [ "$DRY_RUN" = "1" ] && exit 0
        say ""
        say "${GREEN}${BOLD}═══════════════════════════════════════${NC}"
        say "${GREEN}${BOLD}  ✓  INSTALLATION SUCCESSFUL${NC}"
        say "${GREEN}${BOLD}═══════════════════════════════════════${NC}"
        say "  Plugin:  ${PLUGIN_NAME:-$(basename "$TARGET_DIR")}"
        say "  Path:    $TARGET_DIR"
        if [ -n "$BACKUP_PATH" ] && [ "$KEEP_BACKUP" = "1" ]; then
            say "  Backup:  $BACKUP_PATH (kept)"
        fi
        say ""
        say "${YELLOW}Restart Enigma2 manually to load the plugin:${NC}"
        say "  killall -9 enigma2"
        exit 0
    else
        say ""
        say "${RED}${BOLD}  ✗  INSTALLATION FAILED${NC}"
        exit 1
    fi
}

main "$@"