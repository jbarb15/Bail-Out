#!/bin/bash
# Puts files on a branch of their own, in place of what was there. Only for GitHub's machines.
set -euo pipefail
branch=$1; shift
out="$RUNNER_TEMP/$branch"
mkdir "$out" && cp "$@" "$out/"
cd "$out" && git init -q -b "$branch" && git add .
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit -qm "Build $GITHUB_RUN_NUMBER from $GITHUB_SHA"
git push -qf "https://x-access-token:$GH_TOKEN@github.com/$GITHUB_REPOSITORY.git" "$branch"
