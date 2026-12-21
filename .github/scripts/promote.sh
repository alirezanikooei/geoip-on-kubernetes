#!/usr/bin/env bash
# Run from a clean checkout of main. Never push to main or overwrite a branch.
set -euo pipefail

tag=${GITHUB_REF_NAME:?}
digest=${IMAGE_DIGEST:?}
[[ $tag =~ ^geoip-v[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]
[[ $(git branch --show-current) == main && -z $(git status --porcelain) ]]
git merge-base --is-ancestor "$GITHUB_SHA" HEAD || {
  echo "Release commit is outside main history" >&2
  exit 1
}

file=gitops/clusters/lab/release.yaml
branch="promote/$tag"
pattern='^      digest: sha256:[0-9a-f]{64}$'
[[ $(grep -Ec "$pattern" "$file") == 1 ]]
previous=$(grep -E "$pattern" "$file" | awk '{print $2}')
if [[ $previous == "$digest" ]]; then
  echo "Digest already selected on main"
  exit 0
fi

pr=$(gh pr list --repo "$GITHUB_REPOSITORY" --base main --head "$branch" \
  --state all --json url --jq '.[0].url // empty')
if [[ -n $pr ]]; then
  echo "Promotion already proposed for this tag. Review $pr"
  exit 0
fi

sed -Ei "s/$pattern/      digest: $digest/" "$file"
git add -- "$file"
# A previous run may have pushed successfully before PR creation failed.
if git show-ref --verify --quiet "refs/remotes/origin/$branch"; then
  git diff --cached --exit-code "origin/$branch" -- || {
    echo "Existing promotion branch differs. Review it manually." >&2
    exit 1
  }
else
  git switch -c "$branch"
  git -c user.name='github-actions[bot]' \
      -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
      commit -m "Promote $tag to lab" -- "$file"
  git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
      push origin "HEAD:refs/heads/$branch"
fi

gh pr create --repo "$GITHUB_REPOSITORY" --base main --head "$branch" \
  --title "Promote $tag to lab" --body "Release commit \`$GITHUB_SHA\`

Current digest \`$previous\`
Proposed digest \`$digest\`

[Review the tested build]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID).
Confirm this is the intended release and review migrations before approving.
Merging triggers Flux deployment and the Helm smoke test."
