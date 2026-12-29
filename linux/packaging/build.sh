#!/bin/sh
# Builds the RPM. Run it on Oracle Linux 10 (or a container of it) as a normal user:
#   sudo dnf install rpm-build python3-devel desktop-file-utils libappstream-glib
#   sh linux/packaging/build.sh [output folder]
set -e
cd "$(dirname "$0")/.."
version=$(sed -n 's/^VERSION = "\(.*\)"/\1/p' finderbreck/__init__.py)
out=$(realpath "${1:-dist}" 2>/dev/null || echo "$PWD/dist"); mkdir -p "$out"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/SOURCES"
tar czf "$work/SOURCES/finderbreck-$version.tar.gz" --exclude=__pycache__ --transform "s,^,finderbreck-$version/," finderbreck data tests
rpmbuild --quiet -bb --define "_topdir $work" --define "app_version $version" packaging/finderbreck.spec
cp "$work"/RPMS/noarch/*.rpm "$out/"
ls -l "$out"/*.rpm
