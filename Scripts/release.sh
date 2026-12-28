#!/usr/bin/env bash
# Prepares a release of the version in VERSION: checks, tests, app and DMG.
# With --tag it also creates the git tag (never pushed). It commits nothing.
set -euo pipefail
cd "$(dirname "$0")/.."

{ read -r VERSION; read -r BUILD; } < VERSION
TAG="v${VERSION}"
fail() { echo "✗ $1" >&2; exit 1; }

[[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "${BUILD}" =~ ^[0-9]+$ ]] || fail "VERSION must hold a version (0.4.0) and a build number."
[[ -z "$(git tag --list "${TAG}")" ]] || fail "${TAG} exists already: raise the version and the build number in VERSION."
awk -v heading="## [${VERSION}]" '
    index($0, "## ") == 1 { inside = index($0, heading) == 1 }
    inside && /^- / { found = 1 }
    END { exit !found }
' CHANGELOG.md || fail "CHANGELOG.md has no entries for ${VERSION}."
LAST="$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)"
if [[ -n "${LAST}" ]]; then
    LAST_BUILD="$(git show "${LAST}:VERSION" | sed -n 2p)"
    (( BUILD > LAST_BUILD )) || fail "Build ${BUILD} must be higher than ${LAST_BUILD} (${LAST})."
fi
if [[ "${1:-}" == "--tag" ]]; then
    [[ -z "$(git status --porcelain)" ]] || fail "Commit everything first, so the tag holds what is released."
fi

echo "▸ Testing…"
./Scripts/test.sh
./Scripts/package.sh
./Scripts/dmg.sh

if [[ "${1:-}" == "--tag" ]]; then
    git tag -a "${TAG}" -m "Kynora ${VERSION}"
    echo "▸ Tagged ${TAG}. To publish it: git push origin ${TAG}"
else
    echo "▸ Ready. After committing: ./Scripts/release.sh --tag"
fi
