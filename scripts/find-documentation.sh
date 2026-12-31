#!/bin/bash

# Print the run ID and the name of the newest documentation artifact that docc.yml
# kept on main, separated by a space, or nothing when there is none.
# Only artifacts from this repository's main branch are trusted: a pull request can upload any name.

set -euo pipefail

gh api --paginate "repos/${GITHUB_REPOSITORY}/actions/artifacts?per_page=100" --jq '
    .artifacts[]
    | select(
        (.name | startswith("documentation-")) and (.expired | not)
        and .workflow_run.head_branch == "main"
        and .workflow_run.head_repository_id == .workflow_run.repository_id
    )
    | "\(.created_at) \(.workflow_run.id) \(.name)"' | sort | tail -n 1 | cut -d ' ' -f 2-
