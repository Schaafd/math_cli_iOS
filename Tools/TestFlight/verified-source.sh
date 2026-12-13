#!/bin/bash
set -euo pipefail

# A packaging-only change should not require another three-device test run.
# Compare the entire repository apart from documentation and deployment files.
runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/ios.yml/runs?event=push&status=success&per_page=50" \
  --jq '.workflow_runs[] | select(.head_branch == "agent/ios-calculator-workspace" or .head_branch == "main") | "\(.head_sha) \(.id)"')
while read -r sha run; do
  [[ "$sha" =~ ^[0-9a-f]{40}$ && "$run" =~ ^[0-9]+$ ]] || continue
  git merge-base --is-ancestor "$sha" HEAD || continue
  if git diff --quiet "$sha" HEAD -- . ':(exclude)Tools/TestFlight/**' \
      ':(exclude).github/workflows/testflight.yml' ':(exclude)Docs/**' \
      ':(exclude)README.md' ':(exclude).gitignore'; then
    echo "App and tests match $sha."
    echo "Verified against [iOS run $run]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$run)." >> "$GITHUB_STEP_SUMMARY"
    exit 0
  fi
done <<< "$runs"
echo "::error::No matching successful iOS push run. Verify the app branch before promoting it."
exit 1
