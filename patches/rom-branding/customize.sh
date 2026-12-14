#!/bin/bash
# Set the public Build.DISPLAY value without changing the firmware identity.

NEW_ID="${ROM_NAME:?ROM_NAME is required}"
[ -z "${ROM_VERSION:-}" ] || NEW_ID="${NEW_ID}_v${ROM_VERSION}"
case "$NEW_ID" in
    *$'\n'*|*$'\r'*) die "rom-branding: invalid multiline name" ;;
esac

module_build_prop system >/dev/null \
    || die "rom-branding: system build.prop not found"
set_prop system ro.build.display.id "$NEW_ID"

# Other partitions may override properties at boot. Report, don't rewrite
# their identities; verify the effective value with getprop on the device.
for candidate in "$PORT_ROOTFS"/{system_ext,product,vendor,odm}/{build.prop,etc/build.prop}; do
    if sudo test -f "$candidate" && sudo grep -qE '^[[:space:]]*ro\.build\.display\.id[[:space:]]*=' "$candidate"; then
        warn "rom-branding: additional definition in $candidate"
        sudo grep -nE '^[[:space:]]*ro\.build\.display\.id[[:space:]]*=' "$candidate" >&2
    fi
done
