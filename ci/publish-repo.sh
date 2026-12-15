#!/usr/bin/env bash
# Publish the apt repository to the `repo` branch of this repository.
#
# apt reads https://raw.githubusercontent.com/<owner>/<repo>/repo/..., so the
# branch must contain both the index (dists/) and the packages it points at
# (packages/). Both come straight from this tree; the branch is a publishing
# surface, not a second copy of anything.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

branch=${REPO_BRANCH:-repo}
./ci/build-repo.sh

work=$(mktemp -d)
trap 'git worktree remove --force "$work" >/dev/null 2>&1 || rm -rf "$work"' EXIT

if git rev-parse --verify --quiet "refs/remotes/origin/$branch" >/dev/null; then
    git worktree add --force --detach "$work" "origin/$branch" >/dev/null
else
    git worktree add --force --detach "$work" HEAD >/dev/null
    find "$work" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
fi

rm -rf "$work/dists" "$work/packages"
cp -r repo/dists "$work/dists"
cp -r packages "$work/packages"
# The keyring is published too, so a fresh install can fetch and verify it.
mkdir -p "$work/archive" && cp archive/* "$work/archive/"

git -C "$work" add -A
if git -C "$work" diff --cached --quiet; then
    echo "repository is unchanged; nothing to publish"
    exit 0
fi
git -C "$work" -c user.name="moalgebry" \
    -c user.email="moalgebry@users.noreply.github.com" \
    commit -q -m "Publish the apt index"
git -C "$work" push --force origin "HEAD:refs/heads/$branch"
echo "published to branch $branch"
