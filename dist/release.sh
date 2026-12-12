#!/bin/bash
# Publishes target/Underlay-NX.dmg as a GitHub release of the commit it was
# built from.
#
#   dist/release.sh [-n NOTES.md] [-d]
#
# Build the app and its disk image first, with NixOS's builder and cache
# (dist/bundle.sh -N … -c …, dist/dmg.sh). The tag is nx-v<version>-<commit>:
# the workspace's version (Cargo.toml) is upstream's, which a fork's
# releases follow for some time, and Underlay's own tags are v<version>.
# Needs gh, logged in, and a clean tree whose head is pushed, to any
# branch: the tag names what anyone can fetch, and the image should be
# built from it. -d makes a draft, which nobody sees until it is published.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
notes= kind=--latest
while [ $# -gt 0 ]; do
    case "$1" in
        -n) notes=$2; shift 2 ;;
        -d) kind=--draft; shift ;;
        *) echo "usage: release.sh [-n NOTES.md] [-d]" >&2; exit 2 ;;
    esac
done
dmg=target/Underlay-NX.dmg
[ -f "$dmg" ] || { echo "no $dmg: run dist/bundle.sh and dist/dmg.sh" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "the tree has changes" >&2; exit 1; }
# A workflow's checkout is of a commit that was pushed.
if [ -z "${GITHUB_ACTIONS:-}" ]; then
    git fetch -q origin
    git branch -r --contains HEAD | grep -q '^ *origin/' || { echo "head is on no branch of origin: push first" >&2; exit 1; }
fi
head=$(git rev-parse --short HEAD)
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
tag=nx-v$version-$head
sum=$(shasum -a 256 "$dmg" | cut -d' ' -f1)
body=$(mktemp)
{
    [ -n "$notes" ] && cat "$notes" && echo
    cat <<NOTES
**Install.** Open the image and drag Underlay NX to Applications. macOS
blocks the first launch; allow it with

    xattr -dr com.apple.quarantine "/Applications/Underlay NX.app"

or under System Settings, Privacy & Security, Open Anyway. Apple silicon,
macOS 26 or later.

\`Underlay-NX.dmg\` sha256 \`$sum\`, built from $head.
NOTES
} > "$body"
# The tag is pushed with git and the release made on it: asked to place a
# release at a commit, GitHub refuses a token without the workflow scope
# whenever that commit's workflows are not the default branch's, as they
# are not on a branch of the fork.
if [ -z "${GITHUB_ACTIONS:-}" ]; then
    git tag -m "Underlay NX $version ($head)" "$tag" HEAD
    git push -q origin "refs/tags/$tag"
fi
# On origin's repository: gh would pick upstream's where a fork has it as a remote.
repo=$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')
gh release create -R "$repo" "$tag" "$dmg" --verify-tag --title "Underlay NX $version ($head)" \
    --notes-file "$body" $kind
rm -f "$body"
