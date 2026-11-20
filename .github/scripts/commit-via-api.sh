#!/usr/bin/env bash
# Commits files to the branch the workflow runs on through GitHub's GraphQL API, which signs the commit:
# the branch's rules require signed commits, and a commit git makes in a workflow is unsigned.
# Usage: commit-via-api.sh "<subject>" <path>...
# Needs GH_TOKEN (a token that may write the repository's contents), GITHUB_REPOSITORY and GITHUB_REF_NAME;
# leaves the checkout at the new commit.
set -euo pipefail

subject=$1
shift
head=$(git rev-parse HEAD)
additions=$(for path in "$@"; do
  jq -n --arg path "$path" --arg contents "$(base64 -w0 "$path")" '{path: $path, contents: $contents}'
done | jq -s .)

oid=$(jq -n \
  --arg repository "$GITHUB_REPOSITORY" \
  --arg branch "$GITHUB_REF_NAME" \
  --arg head "$head" \
  --arg subject "$subject" \
  --argjson additions "$additions" \
  '{
    query: "mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }",
    variables: {input: {
      branch: {repositoryNameWithOwner: $repository, branchName: $branch},
      message: {headline: $subject},
      expectedHeadOid: $head,
      fileChanges: {additions: $additions}
    }}
  }' | gh api graphql --input - --jq .data.createCommitOnBranch.commit.oid)

git fetch --quiet origin "$GITHUB_REF_NAME"
git reset --quiet --hard "$oid"
echo "Committed $oid: $subject"
