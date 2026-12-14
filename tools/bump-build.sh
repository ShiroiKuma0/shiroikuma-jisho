#!/usr/bin/env bash
# Number the next build: raise the build counter (+NNN) in pubspec.yaml
# and the version code (FORK_VERSION_CODE) in android/gradle.properties.
#
# Usage: tools/bump-build.sh [X.Y.Z]
#
#   no argument, pubspec holds X.Y.Z+N  -> X.Y.Z+(N+1)
#   no argument, pubspec holds X.Y.Z    -> X.Y.Z+000
#   argument X.Y.Z (a raised version)   -> X.Y.Z+000
#
# A new X.Y.Z starts its counter at +000; within one X.Y.Z the counter
# rises by one with every build. The version code is a plain number
# that rises by one with every build and is never reset.
#
# The counter is always written zero-padded to three digits (+007,
# +014, +123) so APK filenames sort in build order in a file
# manager's plain lexical listing -- unpadded, +10 sorts before +9.
#
# Both files hold the numbers of the LAST build; they are committed
# with the next commit.
#
# Prints the new full version string to stdout for easy capture in
# shell blocks via new_ver=$(tools/bump-build.sh).

set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PUBSPEC="$REPO_ROOT/pubspec.yaml"
GRADLE_PROPS="$REPO_ROOT/android/gradle.properties"

[[ -f "$PUBSPEC" ]] || die "pubspec not found: $PUBSPEC"
[[ -f "$GRADLE_PROPS" ]] || die "gradle.properties not found: $GRADLE_PROPS"
[[ $# -le 1 ]] || die "usage: tools/bump-build.sh [X.Y.Z]"

# Accept either X.Y.Z or X.Y.Z+N.
CURRENT_LINE=$(grep -E '^version: [0-9]+\.[0-9]+\.[0-9]+(\+[0-9]+)?$' "$PUBSPEC" || true)
[[ -n "$CURRENT_LINE" ]] || die "pubspec version must match X.Y.Z or X.Y.Z+N, got: $(grep '^version:' "$PUBSPEC" || echo '<none>')"

CURRENT_CODE=$(grep -E '^FORK_VERSION_CODE=[0-9]+$' "$GRADLE_PROPS" || true)
[[ -n "$CURRENT_CODE" ]] || die "FORK_VERSION_CODE=<number> not found in $GRADLE_PROPS"
CURRENT_CODE=${CURRENT_CODE#FORK_VERSION_CODE=}

CURRENT_VER=${CURRENT_LINE#version: }
CURRENT_SEMVER=${CURRENT_VER%+*}

if [[ $# -eq 1 ]]; then
    [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the new version must be X.Y.Z, got: $1"
    [[ "$1" != "$CURRENT_SEMVER" ]] || die "$1 is the present version; run without an argument to raise the counter"
    NEW_FULL="$1+000"
elif [[ "$CURRENT_VER" == *+* ]]; then
    # 10# forces base-10: a zero-padded counter (008, 009) would
    # otherwise be read as octal and either misparse or hard-error.
    NEW_FULL=$(printf '%s+%03d' "$CURRENT_SEMVER" "$((10#${CURRENT_VER##*+} + 1))")
else
    NEW_FULL="$CURRENT_VER+000"
fi
NEW_CODE=$((CURRENT_CODE + 1))

# Precise match on the full current line so nothing similar-looking
# elsewhere in the file gets rewritten.
sed -i "s|^version: ${CURRENT_VER}\$|version: ${NEW_FULL}|" "$PUBSPEC"
grep -q "^version: ${NEW_FULL}\$" "$PUBSPEC" || die "pubspec rewrite failed"
sed -i "s|^FORK_VERSION_CODE=${CURRENT_CODE}\$|FORK_VERSION_CODE=${NEW_CODE}|" "$GRADLE_PROPS"
grep -q "^FORK_VERSION_CODE=${NEW_CODE}\$" "$GRADLE_PROPS" || die "gradle.properties rewrite failed"

printf '%s\n' "$NEW_FULL"
