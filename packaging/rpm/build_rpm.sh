#!/bin/bash
# Build the RPM package (RHEL family). The version comes from debian/changelog.
#   packaging/rpm/build_rpm.sh [OUTPUT_DIR]      (default: parent of the source tree)
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$(mkdir -p "${1:-$ROOT/..}" && cd "${1:-$ROOT/..}" && pwd)"
full=$(head -n 1 "$ROOT/debian/changelog" | sed -E 's/^mcsoc \(([^)]+)\).*/\1/')
TOP=$(mktemp -d)
trap 'rm -rf "$TOP"' EXIT
rpmbuild -bb \
    --define "_topdir $TOP" --define "srcroot $ROOT" \
    --define "mcsoc_version ${full%-*}" --define "mcsoc_release ${full##*-}" \
    "$ROOT/packaging/rpm/mcsoc.spec"
cp "$TOP"/RPMS/noarch/*.rpm "$OUT"/
echo "Created in $OUT"
