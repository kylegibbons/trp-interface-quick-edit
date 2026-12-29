#!/bin/sh
# Package build/web as a release, in the files the recorder and the
# registry look for:
#
#   <id>-<version>.zip           one folder, <id>-<version>/, holding
#                                build/web's files (hidden ones left out)
#   <id>-<version>-<file name>   each screenshot interface.json lists, again on
#                                its own, so the store can show it
#   SHA256SUMS                   every file's checksum
#
# Based on the interface template's package.sh. The release workflow runs it
# after building and testing build/web; you can too, to see what a release
# will hold (run `dart run tool/build_interface.dart` first):
#
#   .github/package.sh               # into dist/
#   .github/package.sh v0.1.0        # and check the tag is v<version>
#   OUT=/tmp/x .github/package.sh    # somewhere else (a new or empty folder)
#
# It checks interface.json first, as the recorder and the registry will. The
# zip is the same every time for the same files: sorted, with fixed times and
# permissions. Needs only sh and Node.js.
set -eu
cd "$(dirname "$0")/.."
exec node .github/package.mjs "$@"
