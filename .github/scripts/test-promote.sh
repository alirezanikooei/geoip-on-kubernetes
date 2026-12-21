#!/usr/bin/env bash
# Real local Git operations, fake GitHub CLI. No registry or GitHub credentials.
set -euo pipefail
script="$PWD/.github/scripts/promote.sh"
file=gitops/clusters/lab/release.yaml
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/work/$(dirname "$file")"
cp "$file" "$tmp/work/$file"
cat > "$tmp/gh" <<'MOCK'
#!/usr/bin/env bash
set -eu
case "$1 $2" in
  'pr list') echo "${EXISTING_PR:-}" ;;
  'pr create') echo "$*" >> "$LOG" ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$tmp/gh"
export PATH="$tmp:$PATH" LOG="$tmp/requests"
export GITHUB_REPOSITORY=example/demo GITHUB_SERVER_URL=https://example.org GITHUB_RUN_ID=123
export GITHUB_REF_NAME=geoip-v0.1.2
export IMAGE_DIGEST="sha256:$(printf 'a%.0s' {1..64})"
cd "$tmp/work"
git init -q -b main
git add "$file"
git -c user.name=test -c user.email=test@example.org commit -qm base
GITHUB_SHA=$(git rev-parse HEAD)
export GITHUB_SHA
git clone -q --bare . "$tmp/origin"
git remote add origin "$tmp/origin"
git fetch -q origin

reject() {
  if env "$@" bash "$script"; then echo "Unexpected success: $*" >&2; exit 1; fi
}
reject IMAGE_DIGEST=latest
reject GITHUB_REF_NAME=geoip-v1
reject GITHUB_SHA="$(git -c user.name=test -c user.email=test@example.org commit-tree HEAD^{tree} -m unrelated)"
IMAGE_DIGEST=$(awk '/^      digest:/ {print $2}' "$file") bash "$script"
test ! -e "$LOG"

bash "$script"
branch="origin/promote/$GITHUB_REF_NAME"
test "$(git diff --name-only origin/main "$branch")" = "$file"
test "$(git diff --numstat origin/main "$branch" | cut -f1-2)" = $'1\t1'
git show "$branch:$file" | grep -Fx "      digest: $IMAGE_DIGEST"
grep -F -- "--base main --head promote/$GITHUB_REF_NAME" "$LOG"
test "$(git --git-dir="$tmp/origin" rev-parse main)" = "$GITHUB_SHA"

# Retry in a fresh checkout after a failed PR call, then simulate an existing PR.
git switch -q --detach origin/main
git branch -f main origin/main
git switch -q main
EXISTING_PR=https://example.org/pr/1 bash "$script"
test "$(grep -c "^pr create " "$LOG")" -eq 1
bash "$script"
test "$(grep -c "^pr create " "$LOG")" -eq 2
echo "Promotion tests passed"
