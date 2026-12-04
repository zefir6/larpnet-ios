#!/usr/bin/env bash
# Fails unless every release-notes file (TestFlight/WhatToTest.<locale>.txt) names the current
# MARKETING_VERSION on its first line and fits App Store Connect's 4000-character limit. These
# files are the single source of release notes: Xcode Cloud attaches them as TestFlight "What to
# Test" on every upload, and scripts/asc_submit.py copies them into the App Store "What's New"
# when main is submitted for review. Run by whatsnew-check.yml on PRs into test and main.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | sort -u)
[ -n "$version" ] || { echo "MARKETING_VERSION not found in project.yml"; exit 1; }
[ "$(printf '%s\n' "$version" | wc -l)" -eq 1 ] || { echo "MARKETING_VERSION differs between targets: $version"; exit 1; }
status=0
for locale in pl en-US; do
  f="TestFlight/WhatToTest.$locale.txt"
  if [ ! -f "$f" ]; then
    echo "::error::$f is missing"
    status=1
    continue
  fi
  if ! head -n 1 "$f" | grep -qF "$version"; then
    echo "::error file=$f::first line must name version $version (e.g. 'Co nowego w $version:'). Update the notes for this release."
    status=1
  fi
  chars=$(python3 -c 'import sys; print(len(open(sys.argv[1], encoding="utf-8").read()))' "$f")
  if [ "$chars" -gt 4000 ]; then
    echo "::error file=$f::$chars characters; App Store Connect allows 4000."
    status=1
  fi
done
[ "$status" -eq 0 ] && echo "Release notes OK for $version"
exit "$status"
