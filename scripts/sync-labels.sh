#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: scripts/sync-labels.sh [--dry-run] [repo...]" >&2
  echo "Applies scripts/labels.json to the repos (default: every repo in the org) and deletes labels that aren't in it, unless an issue or PR uses them." >&2
}

org=kubernetes-learning-platform
labels_file="$(dirname "$0")/labels.json"
dry_run=false
repos=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=true ;;
    -h | --help) usage; exit 0 ;;
    *) repos+=("$arg") ;;
  esac
done
if [[ ${#repos[@]} -eq 0 ]]; then
  while IFS= read -r name; do
    repos+=("$name")
  done < <(gh repo list "$org" --no-archived --limit 100 --json name,hasIssuesEnabled --jq '.[] | select(.hasIssuesEnabled) | .name' | sort)
fi

run() {
  if [[ "$dry_run" == false ]]; then
    "$@"
  fi
}

say() {
  if [[ "$dry_run" == true ]]; then
    echo "(dry run) $*"
  else
    echo "$*"
  fi
}

for repo in "${repos[@]}"; do
  echo "== $org/$repo"
  while IFS=$'\t' read -r name color description; do
    run gh label create "$name" --repo "$org/$repo" --color "$color" --description "$description" --force >/dev/null
    say "set: $name"
  done < <(jq -r '.[] | [.name, .color, .description] | @tsv' "$labels_file")

  while IFS= read -r name; do
    if jq -e --arg name "$name" 'any(.[]; .name == $name)' "$labels_file" >/dev/null; then
      continue
    fi
    used="$(gh issue list --repo "$org/$repo" --label "$name" --state all --limit 1 --json number --jq 'length')"
    used_prs="$(gh pr list --repo "$org/$repo" --label "$name" --state all --limit 1 --json number --jq 'length')"
    if [[ "$used" != 0 || "$used_prs" != 0 ]]; then
      say "kept: $name, still used"
      continue
    fi
    run gh label delete "$name" --repo "$org/$repo" --yes >/dev/null
    say "deleted: $name"
  done < <(gh label list --repo "$org/$repo" --limit 200 --json name --jq '.[].name')
done
