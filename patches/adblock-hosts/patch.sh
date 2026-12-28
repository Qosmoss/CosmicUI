curl -fsSL --retry 4 https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts \
    -o "$PORT_ROOTFS/system/system/etc/hosts"
