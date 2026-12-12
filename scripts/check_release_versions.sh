#!/usr/bin/env bash
# check_release_versions.sh — release version agreement check.
#
# The v2.7.197 tag failed in CI because the release commit bumped
# pubspec.yaml and package.json but NOT livecontainer_source.json:
# the iOS workflow's feed guard refused the tag ("feed version is
# 2.7.196 but the tag is 2.7.197") and the release had to be fixed
# forward as v2.7.198. This script makes that miss impossible to
# repeat: run it BEFORE creating a release tag, and it fails unless
# all three version sources agree.
#
#   pubspec.yaml            version: X.Y.Z+N   (Flutter, build name X.Y.Z)
#   package.json            "version": "X.Y.Z" (Electron/desktop)
#   livecontainer_source.json  apps[0].version (SideStore feed)
#
# Usage:
#   scripts/check_release_versions.sh [--expected X.Y.Z] [--dry-run]
#   scripts/check_release_versions.sh --help | --version
#
# Exit 0 when all three agree (and match --expected when given),
# exit 1 with a plain-words message otherwise. Changes no state.
set -Eeuo pipefail

readonly SCRIPT_VERSION='1.0.0'

usage() {
  printf 'Usage: %s [--expected X.Y.Z] [--dry-run]\n' "${0##*/}"
  printf '  --expected X.Y.Z   Also require the agreed version to equal X.Y.Z\n'
  printf '  --dry-run          Print the versions found, compare nothing\n'
  printf '  --help             Show this help\n'
  printf '  --version          Show the script version\n'
}

expected=''
dry_run=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --expected)
      if [[ $# -lt 2 ]]; then
        printf 'error: --expected needs a version argument\n' >&2
        exit 1
      fi
      expected="$2"
      shift 2
      ;;
    --expected=*)
      expected="${1#--expected=}"
      shift
      ;;
    --dry-run)
      dry_run=true
      shift
      ;;
    --help)
      usage
      exit 0
      ;;
    --version)
      printf '%s\n' "$SCRIPT_VERSION"
      exit 0
      ;;
    *)
      printf 'error: unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# Resolve the repo root from the script's own location, so the check
# works from any working directory.
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly repo_root

pubspec_version="$(grep -E '^version:' "$repo_root/flutter_admin_app/pubspec.yaml" | sed 's/^version: *//' | tr -d '\r')"
flutter_version="${pubspec_version%%+*}"
package_version="$(python3 -c "import json; print(json.load(open('$repo_root/package.json'))['version'])")"
feed_version="$(python3 -c "import json; print(json.load(open('$repo_root/livecontainer_source.json'))['apps'][0]['version'])")"

printf 'pubspec.yaml (Flutter):      %s\n' "$flutter_version"
printf 'package.json (desktop):      %s\n' "$package_version"
printf 'livecontainer feed:          %s\n' "$feed_version"

if [[ "$dry_run" == true ]]; then
  printf 'dry run: versions listed, nothing compared.\n'
  exit 0
fi

failures=0
if [[ "$flutter_version" != "$package_version" ]]; then
  printf 'MISMATCH: pubspec.yaml (%s) != package.json (%s)\n' \
    "$flutter_version" "$package_version" >&2
  failures=$((failures + 1))
fi
if [[ "$flutter_version" != "$feed_version" ]]; then
  printf 'MISMATCH: pubspec.yaml (%s) != livecontainer feed (%s)\n' \
    "$flutter_version" "$feed_version" >&2
  failures=$((failures + 1))
fi
if [[ -n "$expected" && "$flutter_version" != "$expected" ]]; then
  printf 'MISMATCH: agreed version (%s) != expected (%s)\n' \
    "$flutter_version" "$expected" >&2
  failures=$((failures + 1))
fi

if [[ "$failures" -gt 0 ]]; then
  printf 'Release versions disagree — bump all three before tagging.\n' >&2
  exit 1
fi

printf 'Release versions agree: %s\n' "$flutter_version"
