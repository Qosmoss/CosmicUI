#!/bin/bash
# global config; build.sh sources this. data only — helpers live in common.sh.
ROM_NAME="CosmicUI"
ROM_VERSION="1.3"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$ROOT_DIR/workspace"
OUTPUT="$WORK_DIR/output"
PORT="$WORK_DIR/port"
PORT_ROOTFS="$PORT/rootfs"
PORT_METADATA="$PORT/metadata"
PATCHES=()
SOURCE_ROOTFS="$WORK_DIR/firmwares/$SOURCE/rootfs"
SOURCE_METADATA="$WORK_DIR/firmwares/$SOURCE/metadata"
TARGET_UNPACKED="$WORK_DIR/firmwares/$TARGET/unpacked"
TARGET_ROOTFS="$WORK_DIR/firmwares/$TARGET/rootfs"
TARGET_METADATA="$WORK_DIR/firmwares/$TARGET/metadata"
