#!/usr/bin/env bash
# Rebuilds the set of pull requests. Only ever touches the sandbox named below.
set -euo pipefail
cd "$(dirname "$0")"

REPO=buhtig-hub/orca-pr-sandbox
REVIEWER="${REVIEWER:-}"
stamp=$(date +%m%d-%H%M%S)

[[ "$(git remote get-url origin)" == *"$REPO"* ]] || { echo "origin is not $REPO" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "commit or discard local changes first" >&2; exit 1; }

protect() {
  gh api -X PUT "repos/$REPO/branches/main/protection" --input - >/dev/null <<JSON
{
  "required_status_checks": { "strict": false, "contexts": ["build"] },
  "enforce_admins": true,
  "required_pull_request_reviews": null,
  "required_conversation_resolution": true,
  "restrictions": null
}
JSON
}

branch() { # name base
  git switch -q -C "feature/$1-$stamp" "$2"
}

publish() { # file message
  git add "$1"
  git commit -q -m "$2"
  git push -q -u origin HEAD
}

note() { # name
  mkdir -p notes
  echo "Change for the $1 case, run $stamp." > "notes/$1-$stamp.md"
  publish "notes/$1-$stamp.md" "Add $1 note"
}

open_pr() { # title base extra-args...
  local title=$1 base=$2
  shift 2
  gh pr create -R "$REPO" --base "$base" --head "$(git branch --show-current)" \
    --title "$title" --body "Sandbox case: $title." "$@" | tail -1
}

gh api -X DELETE "repos/$REPO/branches/main/protection" >/dev/null 2>&1 || true
for number in $(gh pr list -R "$REPO" --state open --json number --jq '.[].number'); do
  gh pr close -R "$REPO" "$number" --delete-branch >/dev/null
done
git switch -q main
git pull -q --ff-only
git push -q origin main:develop 2>/dev/null || true
git fetch -q origin

branch merged main
note merged
merged_url=$(open_pr "Already merged change" main)
# Without this GitHub signs the merge commit with the account's primary email, in a public repo.
gh pr merge -R "$REPO" "$merged_url" --squash --delete-branch --author-email "$(git config user.email)" >/dev/null
git switch -q main
git pull -q --ff-only

for name in ready failing slow cancelled; do
  branch "$name" main
  note "$name"
  open_pr "Checks: $name" main
done

branch draft main
note draft
open_pr "Draft: idempotent webhook handler" main --draft

branch no-checks origin/develop
note no-checks
open_pr "No checks reported" develop

branch comments main
sed -i.bak 's/return Boolean(delegate)/return Boolean(delegate) \&\& delegate !== undefined/' src/approval.js
rm src/approval.js.bak
echo "// run $stamp" >> src/approval.js
publish src/approval.js "Tighten delegation"
comments_url=$(open_pr "Delegation rules with open comments" main)
gh api -X POST "repos/$REPO/pulls/${comments_url##*/}/reviews" --input - >/dev/null <<JSON
{
  "event": "COMMENT",
  "comments": [
    { "path": "src/approval.js", "line": 4, "side": "RIGHT", "body": "The author must not delegate to themselves." },
    { "path": "src/approval.js", "line": 1, "side": "RIGHT", "body": "Should the retry limit be configurable?" }
  ]
}
JSON

branch conflict main
sed -i.bak "s/^export const maxAttempts.*/export const maxAttempts = 5 \/\/ branch $stamp/" src/approval.js
rm src/approval.js.bak
publish src/approval.js "Raise the retry limit"
open_pr "Conflicts with main" main
git switch -q main
sed -i.bak "s/^export const maxAttempts.*/export const maxAttempts = 4 \/\/ main $stamp/" src/approval.js
rm src/approval.js.bak
publish src/approval.js "Lower the retry limit on main"

protect

if [[ -n "$REVIEWER" ]]; then
  # The reviewer's token stays in this process; the active gh account is not switched.
  token=$(gh auth token --user "$REVIEWER")
  as_reviewer() { GH_TOKEN=$token gh "$@"; }
  gh api -X PUT "repos/$REPO/collaborators/$REVIEWER" -f permission=push >/dev/null
  invitation=$(as_reviewer api user/repository_invitations --jq ".[] | select(.repository.full_name == \"$REPO\") | .id")
  [[ -z "$invitation" ]] || as_reviewer api -X PATCH "user/repository_invitations/$invitation" >/dev/null

  # Not --search: GitHub indexes a new pull request with a delay.
  open_number() { gh pr list -R "$REPO" --state open --json number,title --jq "[.[] | select(.title | startswith(\"$1\"))][0].number"; }
  as_reviewer pr review -R "$REPO" "$(open_number 'Checks: ready')" --approve >/dev/null
  as_reviewer pr review -R "$REPO" "$(open_number 'Delegation rules')" --request-changes --body "Please cover self-delegation." >/dev/null
  gh pr edit -R "$REPO" "$(open_number 'Checks: slow')" --add-reviewer "$REVIEWER" >/dev/null

  branch theirs main
  note theirs
  git push -q origin HEAD
  as_reviewer pr create -R "$REPO" --base main --head "$(git branch --show-current)" \
    --title "Outbox for domain events" --body "Waiting for your review." --reviewer buhtig-hub | tail -1
  git switch -q main
fi

echo "Done."
