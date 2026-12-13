#!/bin/bash
# Set the public Build.DISPLAY value without changing the firmware identity.

PROP=""
for candidate in "$PORT_ROOTFS/system/system/build.prop" "$PORT_ROOTFS/system/build.prop"; do
    if sudo test -f "$candidate" && ! sudo test -L "$candidate"; then
        if [ -n "$PROP" ]; then
            echo 'rom-branding: ambiguous system build.prop layout' >&2
            return 1
        fi
        PROP="$candidate"
    fi
done
[ -n "$PROP" ] || { echo 'rom-branding: system build.prop not found' >&2; return 1; }

NEW_ID="${ROM_NAME:?ROM_NAME is required}"
[ -z "${ROM_VERSION:-}" ] || NEW_ID="${NEW_ID}_v${ROM_VERSION}"
case "$NEW_ID" in
    *$'\n'*|*$'\r'*) echo 'rom-branding: invalid multiline name' >&2; return 1 ;;
esac

# Normalize duplicate definitions, preserving every unrelated property.
# Write back to the existing inode to retain its ownership and xattrs.
TMP_PROP=$(mktemp)
trap 'rm -f "$TMP_PROP"' EXIT
sudo awk '!/^[[:space:]]*ro\.build\.display\.id[[:space:]]*=/' "$PROP" > "$TMP_PROP"
printf 'ro.build.display.id=%s\n' "$NEW_ID" >> "$TMP_PROP"
sudo tee "$PROP" < "$TMP_PROP" >/dev/null

ACTUAL=$(sudo grep -E '^[[:space:]]*ro\.build\.display\.id[[:space:]]*=' "$PROP")
[ "$ACTUAL" = "ro.build.display.id=$NEW_ID" ] || {
    echo 'rom-branding: property verification failed' >&2
    return 1
}

# Other partitions may override properties at boot. Report, don't rewrite
# their identities; verify the effective value with getprop on the device.
for candidate in "$PORT_ROOTFS"/{system_ext,product,vendor,odm}/{build.prop,etc/build.prop}; do
    if sudo test -f "$candidate" && sudo grep -qE '^[[:space:]]*ro\.build\.display\.id[[:space:]]*=' "$candidate"; then
        echo "rom-branding: additional definition in $candidate" >&2
        sudo grep -nE '^[[:space:]]*ro\.build\.display\.id[[:space:]]*=' "$candidate" >&2
    fi
done

echo "rom-branding: verified $PROP -> $NEW_ID"
