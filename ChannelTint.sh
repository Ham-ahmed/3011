#!/bin/sh
# ==================================================
#  ChannelTint Installation Script
#  Version 1.3.1 (Fixed)
#  - Detects the real archive type (gzip / tar / zip / bz2 / xz / ipk)
#  - Rejects HTML / 404 pages instead of calling them "corrupted"
#  - Tries several download links + wget/curl, or a local file
#  - Extracts to a staging folder first, then installs safely
#  - Backs up the old version and restores it if install fails
#  - NO automatic restart
#
#  Usage:
#    wget -q --no-check-certificate <script-url> -O - | /bin/sh
#    sh ChannelTint.sh [custom-archive-url-or-local-path]
# ==================================================

# ---------- Settings ----------
plugin=ChannelTint
version=1.3.1
ROOT="${ROOT:-}"                       # leave empty on a real receiver
plugins_dir="$ROOT/usr/lib/enigma2/python/Plugins/Extensions"
tmpdir="${TMPDIR_CT:-/var/volatile/tmp}"
package="$tmpdir/$plugin-pkg.bin"
stage="$tmpdir/${plugin}_stage"
backup="$tmpdir/${plugin}_backup"
custom="$1"

base1="https://raw.githubusercontent.com/Ham-ahmed/3011/main"
base2="https://raw.githubusercontent.com/Ham-ahmed/3011/refs/heads/main"
base3="https://github.com/Ham-ahmed/3011/raw/main"
names="ChannelTint.tar.gz ChannelTint.tar ChannelTint.zip ChannelTint.ipk"

# ---------- Colors / output ----------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; WHITE='\033[1;37m'; NC='\033[0m'
say() { printf "%b\n" "$1"; }

cleanup() { rm -rf "$stage" "$package" 2>/dev/null; }
fail() {
    say "${RED}❌ $1${NC}"
    # restore old version if we had moved it
    if [ -d "$backup/$plugin" ] && [ ! -d "$plugins_dir/$plugin" ]; then
        mv "$backup/$plugin" "$plugins_dir/$plugin" 2>/dev/null &&
            say "${YELLOW}> Old version restored${NC}"
    fi
    rm -rf "$backup" 2>/dev/null
    cleanup
    say "${RED}######## INSTALLATION FAILED ########${NC}"
    exit 1
}

say "${CYAN}"
echo "########################################"
echo "#   ChannelTint Installation Script    #"
echo "#          Version $version            #"
echo "########################################"
say "${NC}"

# ---------- Must be root ----------
[ "$(id -u)" = "0" ] || { say "${RED}❌ Please run as root${NC}"; exit 1; }

# ---------- Helpers ----------
detect_type() {
    # prints: gz bz2 xz zip ar html tar unknown
    m=$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
    case "$m" in
        1f8b*)     echo gz ;;
        425a68*)   echo bz2 ;;
        fd377a58)  echo xz ;;
        504b0304)  echo zip ;;
        213c6172)  echo ar ;;
        3c*|0a3c*|efbbbf3c) echo html ;;
        *)  if tar -tf "$1" >/dev/null 2>&1; then echo tar; else echo unknown; fi ;;
    esac
}

fetch() {  # $1=url  $2=output
    rm -f "$2"
    if command -v wget >/dev/null 2>&1; then
        wget -q --no-check-certificate -T 30 -O "$2" "$1" 2>/dev/null
    fi
    if [ ! -s "$2" ] && command -v curl >/dev/null 2>&1; then
        curl -fsSLk --max-time 60 -o "$2" "$1" 2>/dev/null
    fi
    [ -s "$2" ]
}

# ---------- Step 1: Prepare ----------
say "${YELLOW}> Cleaning temporary files...${NC}"
mkdir -p "$tmpdir" || fail "Cannot create $tmpdir"
rm -rf "$stage" "$backup" "$package" 2>/dev/null
say "${GREEN}✓ Done${NC}"

# ---------- Step 2: Get the package ----------
say ""
say "${BLUE}> Getting $plugin package, please wait...${NC}"
got=0; type=""

try_file() {  # $1 = file just fetched/located, $2 = label
    t=$(detect_type "$1")
    if [ "$t" = "html" ] || [ "$t" = "unknown" ]; then
        say "${YELLOW}  - $2 -> not a valid package ($t), skipping${NC}"
        return 1
    fi
    if [ "$t" != "ar" ] && [ "$t" != "zip" ]; then
        tar -t$( [ "$t" = gz ] && echo z; [ "$t" = bz2 ] && echo j; [ "$t" = xz ] && echo J )f "$1" >/dev/null 2>&1 || {
            say "${YELLOW}  - $2 -> $t archive is damaged, skipping${NC}"; return 1; }
    fi
    type="$t"; return 0
}

if [ -n "$custom" ]; then
    if [ -f "$custom" ]; then
        cp "$custom" "$package" && try_file "$package" "$custom" && got=1
    else
        fetch "$custom" "$package" && try_file "$package" "$custom" && got=1
    fi
else
    # local copy dropped by the user in /tmp or /home/root?
    for f in /tmp/$plugin.tar.gz /tmp/$plugin.tar /tmp/$plugin.zip /tmp/$plugin.ipk \
             /home/root/$plugin.tar.gz /home/root/$plugin.zip /home/root/$plugin.ipk; do
        if [ -f "$f" ]; then
            cp "$f" "$package" && try_file "$package" "$f" && { got=1; break; }
        fi
    done
    if [ $got -eq 0 ]; then
        for base in "$base1" "$base2" "$base3"; do
            for n in $names; do
                if fetch "$base/$n" "$package"; then
                    try_file "$package" "$base/$n" && { got=1; break 2; }
                fi
            done
        done
    fi
fi

if [ $got -eq 0 ]; then
    say "${RED}"
    echo "The package could not be downloaded as a valid archive."
    echo "Possible reasons: the file is missing/renamed in the repository,"
    echo "no internet/DNS on the receiver, or the uploaded file is damaged."
    say "${NC}${WHITE}Manual option:${NC} copy the plugin archive to /tmp, then run:"
    echo "   sh /tmp/ChannelTint.sh /tmp/YourArchive.tar.gz"
    fail "No valid ChannelTint package found"
fi
say "${GREEN}✓ Valid package obtained (type: $type)${NC}"

# ---------- Step 3: IPK special case ----------
if [ "$type" = "ar" ]; then
    mv "$package" "$tmpdir/$plugin.ipk"
    say "${YELLOW}> Installing IPK with opkg...${NC}"
    opkg install --force-reinstall --force-overwrite "$tmpdir/$plugin.ipk" \
        || fail "opkg install failed"
    rm -f "$tmpdir/$plugin.ipk"
    say "${GREEN}✓ INSTALLED SUCCESSFULLY${NC}"
    say "${YELLOW}> Restart GUI manually:  ${WHITE}killall -9 enigma2${NC}"
    exit 0
fi

# ---------- Step 4: Extract to staging ----------
say ""
say "${YELLOW}> Extracting...${NC}"
mkdir -p "$stage" || fail "Cannot create staging folder"
case "$type" in
    gz)  tar -xzf "$package" -C "$stage" ;;
    bz2) tar -xjf "$package" -C "$stage" ;;
    xz)  tar -xJf "$package" -C "$stage" ;;
    tar) tar -xf  "$package" -C "$stage" ;;
    zip) unzip -oq "$package" -d "$stage" ;;
esac
[ $? -eq 0 ] || fail "Extraction failed (not enough free space in $tmpdir?)"

# Remove packaging leftovers, they must never reach the root filesystem
rm -rf "$stage/CONTROL" "$stage/control" "$stage"/postinst "$stage"/preinst \
       "$stage"/prerm "$stage"/postrm "$stage"/control.tar.gz "$stage"/debian-binary 2>/dev/null

# ---------- Step 5: Locate plugin inside the archive ----------
plugfile=$(find "$stage" \( -name plugin.py -o -name plugin.pyc -o -name plugin.so \) 2>/dev/null \
           | grep -i "$plugin" | head -n 1)
[ -z "$plugfile" ] && plugfile=$(find "$stage" \( -name plugin.py -o -name plugin.pyc \) 2>/dev/null | head -n 1)
[ -n "$plugfile" ] || fail "Archive contains no Enigma2 plugin (plugin.py not found)"

srcdir=$(dirname "$plugfile")
name=$(basename "$srcdir")
say "${GREEN}✓ Plugin folder found in archive: $name${NC}"

# ---------- Step 6: Remove old version (with backup) ----------
mkdir -p "$backup" "$plugins_dir" || fail "Cannot create $plugins_dir"
for old in "$plugins_dir/$name" "$plugins_dir/$plugin"; do
    if [ -d "$old" ]; then
        mv "$old" "$backup/$(basename "$old")" 2>/dev/null &&
            say "${GREEN}✓ Old version moved to backup: $old${NC}"
    fi
done

# ---------- Step 7: Install ----------
say "${YELLOW}> Installing...${NC}"
case "$srcdir" in
    */Plugins/Extensions/*)
        # archive carries the full path (usr/lib/enigma2/...): copy the whole tree
        cp -a "$stage"/. "$ROOT"/ 2>/dev/null || cp -r "$stage"/. "$ROOT"/
        ;;
    *)
        cp -a "$srcdir" "$plugins_dir/$name" 2>/dev/null || cp -r "$srcdir" "$plugins_dir/$name"
        ;;
esac
rc=$?
sync
[ $rc -eq 0 ] || fail "Copy failed (check free space with: df -h)"

# ---------- Step 8: Verify ----------
target="$plugins_dir/$name"
[ -d "$target" ] || fail "Plugin folder missing after install"
ok=0
for f in plugin.py plugin.pyc plugin.so; do
    [ -f "$target/$f" ] && ok=1
done
[ $ok -eq 1 ] || fail "plugin file missing after install"
chmod -R 755 "$target" 2>/dev/null

rm -rf "$backup"
cleanup

say "${GREEN}"
echo "######################################################"
echo "#           ✓ INSTALLED SUCCESSFULLY ✓               #"
echo "#               $plugin v$version                    #"
echo "#   Please restart Enigma2 / the receiver MANUALLY   #"
echo "######################################################"
say "${NC}"
say "${GREEN}✓ Installed in: $target${NC}"
say "${YELLOW}> Restart GUI:   ${WHITE}killall -9 enigma2${NC}"
say "${YELLOW}> Reboot:        ${WHITE}reboot${NC}"
exit 0
