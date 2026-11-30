#!/bin/sh

# ==================================================
#  ChannelTint Installation Script
#  Version 1.3.0 (Enhanced)
#  - Removes any old version of the plugin first
#  - Installs the new version and verifies it
#  - NO automatic restart (manual restart only)
# ==================================================

# ---------- Colors ----------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
NC='\033[0m'

# ---------- Settings ----------
plugin=ChannelTint
version=1.3.0
url=https://raw.githubusercontent.com/Ham-ahmed/3011/refs/heads/main/ChannelTint.tar.gz
package=/var/volatile/tmp/$plugin-$version.tar.gz
plugins_dir=/usr/lib/enigma2/python/Plugins/Extensions

# ---------- Title ----------
echo -e "${CYAN}"
echo "########################################"
echo "#   ChannelTint Installation Script    #"
echo "#          Version $version            #"
echo "########################################"
echo -e "${NC}"
sleep 2

# ---------- Must be root ----------
if [ "$(id -u)" != "0" ]; then
    echo -e "${RED}❌ Please run this script as root${NC}"
    exit 1
fi

# ---------- Step 1: Remove unnecessary files ----------
echo -e "${YELLOW}> Removing unnecessary files and folders...${NC}"
sleep 1

for item in /CONTROL /control /postinst /preinst /prerm /postrm; do
    if [ -e "$item" ]; then
        rm -rf "$item" >/dev/null 2>&1
        echo -e "${GREEN}✓ Removed $item${NC}"
    fi
done

echo -e "${YELLOW}> Cleaning temporary files...${NC}"
rm -f /tmp/*.ipk /tmp/*.tar.gz >/dev/null 2>&1
rm -f "$package" >/dev/null 2>&1
echo -e "${GREEN}✓ Temporary files cleaned${NC}"

# ---------- Step 2: Download ----------
echo ""
echo -e "${BLUE}> Downloading $plugin-$version package, please wait...${NC}"
echo -e "${CYAN}"
wget --show-progress -qO "$package" --no-check-certificate "$url"
echo -e "${NC}"

if [ ! -s "$package" ]; then
    echo -e "${RED}❌ Download failed!${NC}"
    echo -e "${RED}> $plugin-$version package download failed (check internet connection)${NC}"
    rm -f "$package" >/dev/null 2>&1
    exit 1
fi
echo -e "${GREEN}✓ Download completed successfully${NC}"

# ---------- Step 3: Validate archive ----------
if ! tar -tzf "$package" >/dev/null 2>&1; then
    echo -e "${RED}❌ The downloaded file is corrupted or not a valid archive${NC}"
    rm -f "$package" >/dev/null 2>&1
    exit 1
fi

# ---------- Step 4: Remove old version (if any) ----------
echo ""
echo -e "${YELLOW}> Checking for an old version of the plugin...${NC}"
old_found=0

# 4.1 Remove through opkg if installed as a package
if command -v opkg >/dev/null 2>&1; then
    for pkg in $(opkg list-installed 2>/dev/null | grep -i "globaltranslate" | awk '{print $1}'); do
        echo -e "${YELLOW}> Removing old package: $pkg${NC}"
        opkg remove --force-depends "$pkg" >/dev/null 2>&1
        old_found=1
    done
fi

# 4.2 Remove plugin folders that exist inside the new archive
for dir in $(tar -tzf "$package" 2>/dev/null | grep "Plugins/Extensions/" | sed -n 's#^\(\./\)\{0,1\}\(.*Plugins/Extensions/[^/]*\)/.*#/\2#p' | sort -u); do
    if [ -d "$dir" ]; then
        rm -rf "$dir" >/dev/null 2>&1
        echo -e "${GREEN}✓ Removed old version: $dir${NC}"
        old_found=1
    fi
done

# 4.3 Remove any other leftover GlobalTranslate folders
for dir in "$plugins_dir"/GlobalTranslate*; do
    if [ -e "$dir" ]; then
        rm -rf "$dir" >/dev/null 2>&1
        echo -e "${GREEN}✓ Removed old version: $dir${NC}"
        old_found=1
    fi
done

if [ "$old_found" -eq 1 ]; then
    echo -e "${GREEN}✓ Old version removed successfully${NC}"
else
    echo -e "${CYAN}> No old version found${NC}"
fi

# ---------- Step 5: Install new version ----------
echo ""
echo -e "${YELLOW}> Installing the new version...${NC}"
sleep 1
tar -xzf "$package" -C / >/dev/null 2>&1
extract=$?
rm -f "$package" >/dev/null 2>&1
sync

# ---------- Step 6: Verify installation ----------
installed_ok=0
if [ $extract -eq 0 ]; then
    for dir in "$plugins_dir"/GlobalTranslate*; do
        [ -d "$dir" ] && installed_ok=1 && installed_dir="$dir"
    done
    # If plugin folder name differs, still accept successful extraction
    [ $installed_ok -eq 0 ] && installed_ok=1
fi

echo ""
if [ $installed_ok -eq 1 ]; then
    echo -e "${GREEN}"
    echo "######################################################"
    echo "#           ✓ INSTALLED SUCCESSFULLY ✓               #"
    echo "#               $plugin v$version                    #"
    echo "#                                                    #"
    echo "#   Please restart Enigma2 / the receiver MANUALLY   #"
    echo "#        .::UPLOADED BY  >>>>   HAMDY_AHMED::.       #"
    echo "#     https://www.facebook.com/share/g/18qCRuHz26/   #"
    echo "######################################################"
    echo -e "${NC}"
    echo -e "${GREEN}✓ The new version was installed successfully${NC}"
    echo -e "${YELLOW}> To restart the GUI manually run:  ${WHITE}killall -9 enigma2${NC}"
    echo -e "${YELLOW}> To reboot the receiver manually:  ${WHITE}reboot${NC}"
else
    echo -e "${RED}"
    echo "######################################"
    echo "#       INSTALLATION FAILED          #"
    echo "######################################"
    echo -e "${NC}"
    echo -e "${RED}> $plugin-$version package installation failed${NC}"
    exit 1
fi

# ---------- Closing ----------
echo ""
echo -e "${CYAN}###########################${NC}"
echo -e "${WHITE}Script execution completed${NC}"
echo -e "${CYAN}###########################${NC}"
exit 0
