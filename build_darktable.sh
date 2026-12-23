#!/bin/bash

# ==============================================================================
# Script: build_darktable.sh
# Purpose: Build darktable with specific features.
# Dependencies: Requires git (the darktable source is cloned automatically).
# Usage: ./build_darktable.sh [VERSION] [--no-update] [--purge-target]
#   VERSION         Version to build: a release tag (e.g. 5.8.0 or
#                   release-5.8.0) or a branch (master). If darktable/ is
#                   missing or on a different version, it is (re-)cloned.
#   --version V     Same as the positional VERSION argument.
#   --no-update     Skip git pull/submodule update; build what is already in the repo
#   --purge-target  Completely wipe /opt/darktable before building to prevent library conflicts
# ==============================================================================

set -euo pipefail

GIT_URL="https://github.com/darktable-org/darktable.git"

# -----------------------------------------------------------------------------
# Parse Arguments
# -----------------------------------------------------------------------------
DO_UPDATE=1
PURGE_TARGET=0
TARGET_REF=""

while [ $# -gt 0 ]; do
	case "$1" in
		--no-update)
			DO_UPDATE=0
			shift
			;;
		--purge-target)
			PURGE_TARGET=1
			shift
			;;
		--version)
			if [ $# -lt 2 ]; then
				echo "Error: --version requires an argument"
				exit 1
			fi
			TARGET_REF="$2"
			shift 2
			;;
		-h|--help)
			echo "Usage: $0 [VERSION] [--no-update] [--purge-target] [--version VERSION]"
			echo "  VERSION         Release tag (e.g. 5.8.0, release-5.8.0) or branch (master)."
			echo "                  Clones or switches darktable/ to this version if needed."
			echo "  --version V     Same as the positional VERSION argument."
			echo "  --no-update     Skip git pull/submodule update; build what is already in the repo"
			echo "  --purge-target  Completely wipe /opt/darktable before building to prevent library conflicts"
			exit 0
			;;
		-*)
			echo "Error: unknown option: $1"
			echo "Usage: $0 [VERSION] [--no-update] [--purge-target] [--version VERSION]"
			exit 1
			;;
		*)
			TARGET_REF="$1"
			shift
			;;
	esac
done

# Normalize bare version numbers: 5.8.0 -> release-5.8.0
if [ -n "$TARGET_REF" ] && [[ "$TARGET_REF" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
	TARGET_REF="release-${TARGET_REF}"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
DARKTABLE_DIR="${SCRIPT_DIR}/darktable"

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
clone_darktable() {
	local ref="$1"
	echo "Cloning darktable (${ref}) ..."
	if ! git clone --recurse-submodules --depth 1 --branch "$ref" "$GIT_URL" "$DARKTABLE_DIR"; then
		echo "Error: Failed to clone darktable at '$ref'."
		exit 1
	fi
}

# Print the currently checked-out branch, or the exact tag if HEAD is detached.
current_ref() {
	local branch
	branch=$(git -C "$DARKTABLE_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null) || { echo ""; return; }
	if [ "$branch" = "HEAD" ]; then
		git -C "$DARKTABLE_DIR" describe --tags --exact-match 2>/dev/null || echo ""
	else
		echo "$branch"
	fi
}

# -----------------------------------------------------------------------------
# Ensure Source Exists At The Requested Version
# -----------------------------------------------------------------------------
if [ ! -d "$DARKTABLE_DIR/.git" ]; then
	clone_darktable "${TARGET_REF:-master}"
elif [ -n "$TARGET_REF" ]; then
	CUR_REF="$(current_ref)"
	if [ "$CUR_REF" != "$TARGET_REF" ]; then
		echo "Target version '$TARGET_REF' differs from checked-out version ('${CUR_REF:-unknown}')."
		if [ -n "$(git -C "$DARKTABLE_DIR" status --porcelain)" ]; then
			echo "Error: darktable working tree has uncommitted changes."
			echo "Commit or remove them (or delete the darktable/ directory) before switching versions."
			exit 1
		fi
		echo "Re-cloning darktable at '$TARGET_REF' ..."
		rm -rf "$DARKTABLE_DIR"
		clone_darktable "$TARGET_REF"
	else
		echo "Already at '$TARGET_REF'; skipping re-clone."
	fi
fi

# -----------------------------------------------------------------------------
# Fetch and Update Source
# -----------------------------------------------------------------------------
cd "$DARKTABLE_DIR"

CUR_BRANCH=$(git rev-parse --abbrev-ref HEAD)

if [ "$DO_UPDATE" -eq 1 ]; then
	if [ "$CUR_BRANCH" != "HEAD" ]; then
		echo "Updating source code and submodules..."
		if ! git pull --recurse-submodules; then
			echo "Error: Failed to pull from remote."
			exit 1
		fi
		if ! git submodule update --init --recursive; then
			echo "Error: Failed to update submodules."
			exit 1
		fi
	else
		CUR_TAG=$(git describe --tags --exact-match 2>/dev/null || echo "unknown commit")
		echo "Note: darktable is checked out at tag '$CUR_TAG' (detached HEAD); tags never move, so git pull is skipped."
		echo "      To move to another version, run: $0 <version> (e.g. $0 5.9.0),"
		echo "      or delete the darktable/ directory to re-clone the latest master."
		if ! git submodule update --init --recursive; then
			echo "Error: Failed to update submodules."
			exit 1
		fi
	fi
else
	echo "Skipping source update and submodules (--no-update); building current repo state."
fi

# -----------------------------------------------------------------------------
# Clean System Target Directory (Optional via flag)
# -----------------------------------------------------------------------------
if [ -d "/opt/darktable" ]; then
	echo "Notice: System target directory /opt/darktable exists. Admin privileges (sudo) may be required."
	if [ "$PURGE_TARGET" -eq 1 ]; then
		echo "Purging old installation target directory..."
		sudo rm -rf /opt/darktable
	else
		echo "Skipping target directory purge. Use --purge-target if you encounter stale library conflicts."
	fi
fi

# -----------------------------------------------------------------------------
# Clean Build Directory
# -----------------------------------------------------------------------------
if [ -d "${DARKTABLE_DIR}/build" ]; then
	echo "Cleaning old build directory: ${DARKTABLE_DIR}/build"
	rm -rf "${DARKTABLE_DIR}/build"
fi

# -----------------------------------------------------------------------------
# Build Options
# -----------------------------------------------------------------------------
BUILD_OPTIONS=(
	--prefix /opt/darktable
	--build-type Release
	--enable-ai
	--install
	--sudo
	--
	-DCMAKE_C_FLAGS='-Wno-error=nonnull -Wno-dev'
	-DDONT_USE_INTERNAL_LUA=Off
)

# -----------------------------------------------------------------------------
# Build
# -----------------------------------------------------------------------------
echo "Starting darktable build..."
if ! ./build.sh "${BUILD_OPTIONS[@]}"; then
	echo "Error: darktable build failed."
	exit 1
fi

echo "Build completed successfully."
