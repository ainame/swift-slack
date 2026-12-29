---
name: release-new-version
description: "Prepare and publish a new swift-slack repository release when the user asks to bump a version, adopt or apply CalVer, update release files, update the changelog, create or move a git tag, push release refs, or create or edit a GitHub release. Use for two-phase release work: prepare release metadata through a PR, then publish tags and GitHub releases only from the latest synced `main`, using `YYYY.M.PATCH` tags without a `v` prefix."
---

# Release New Version

## Overview

Use this skill to perform the full release flow safely: choose the CalVer version, update release-facing files, update `CHANGELOG.md`, commit release metadata through a PR, then publish the tag and GitHub release only after the PR is merged into `main`.

Treat `main` as the only valid source for release tags. Prepare release metadata on a branch and PR when files need to change. After the PR is merged, switch to `main`, sync it with `origin/main`, and publish the tag/release from that merged commit. Do not run commands that create tags or GitHub releases from the release-preparation branch.

## Versioning

- Use calendar versioning in the form `YYYY.M.PATCH`, for example `2026.7.0`.
- Use the calendar date in the release timezone/current environment to choose `YYYY` and `M`.
- Do not zero-pad the month. `2026.7.0` is valid; `2026.07.0` is not.
- Treat `PATCH` as the release counter within the month, not as a SemVer compatibility signal.
- Use `PATCH = 0` for the first release in a month. Increment it for additional releases in the same month.
- Reset `PATCH` to `0` when the month changes.
- Never prepend `v` to tags.
- Call out breaking changes explicitly in `CHANGELOG.md`; the version number does not encode source compatibility.

## Inputs

- Release version, for example `2026.7.0`; if omitted, infer the next `YYYY.M.PATCH` from the current date and existing tags
- Repository checkout with git and `gh` configured
- Release notes source, usually `CHANGELOG.md`

## Workflow

Use two phases. Stop after Phase A unless the release metadata PR has already been merged or the user explicitly asks to publish an already-merged release.

### Phase A: Prepare release metadata PR

1. Verify repository state and choose a release branch.
   - Run `git status --short --branch`.
   - Start from the refreshed remote base for the target release line, normally `origin/main` or the active release branch for a beta.
   - Create or switch to a release preparation branch such as `codex/release-2026-7-0` unless the user explicitly asks only for local edits.
2. Inspect release context.
   - Read the current `CHANGELOG.md`.
   - Verify the previous published tag on the target release line against GitHub releases and Git history. For a beta, use the preceding published beta when available, even if GitHub marked it stable. For a final release, use the previous final release, not the last beta. Inspect `git log <previous-tag>..HEAD` and `git diff <previous-tag> HEAD` on the release candidate.
   - Inspect merged PRs since the previous tag with their numbers and URLs, for example with `gh pr list --state merged --search "merged:>=<date>" --json number,title,url,mergedAt`.
   - Check whether the target tag already exists locally or remotely.
   - Check whether a GitHub release for that tag already exists.
3. Refine the complete `[Unreleased]` section before dating it.
   - Use the [update-changelog skill](../update-changelog/SKILL.md) across all included PRs. Combine related entries into the final user-visible outcome, retain contributing PR references, and drop superseded or reverted changes. Leave published sections intact.
   - For a final release that follows betas, consolidate the beta sections and any later `[Unreleased]` entries into the complete net change since the previous final release. Drop what later betas reverted, and give migration steps from the previous final release. Then check that every lasting change in the beta sections is covered. `AGENTS.md` explains why.
   - Check every migration claim against the previous tag’s public swift-slack API and behavior. Inspect generated declarations and handwritten code for missed breaks such as new protocol requirements or changed enum associated values.
   - If an API was introduced and revised entirely between releases, describe its final form once under Added. Omit migration steps for intermediate signatures. Still flag any impact on previously shipped interfaces, such as new requirements for existing conformers.
   - Use `**BREAKING**:` with concrete migration steps for incompatibilities affecting released clients. When new enum cases only affect exhaustive switches, use an inline `**Swift migration**` note under Added.
   - For example, #309 changed the swift-slack assistant search arguments shipped in beta 5, so callers needed migration instructions. The six admin methods introduced in #306 and revised in #309 first shipped in beta 6, so their argument types belonged under Added.
4. Update release-facing files.
   - Convert the unreleased section into a dated release section, or add a new release section if the changelog format differs.
   - Keep the version string exact and never prepend `v`.
   - Recheck the notes against the final release candidate if more PRs merge during preparation.
   - Include the PR number in every `CHANGELOG.md` release-note bullet using GitHub-native references such as `- #123`.
   - If one changelog bullet summarizes multiple PRs, include a `#123`-style reference for each PR covered by that bullet.
   - Prefer bare `#123` references over full Markdown links for same-repository PRs.
   - Update the package dependency examples in `README.md` and in the DocC articles under `Sources/*/*.docc` to the new release version. Find them with `git grep -n 'from: "20' -- README.md 'Sources/*.docc/*'`; an article left on an older version may lack the APIs it documents.
   - Keep `AGENTS.md` and this skill aligned with the CalVer policy if the policy changes.
   - Keep `scripts/release.rb` validating `YYYY.M.PATCH` and suggesting the next monthly release counter.
5. Verify only when needed.
   - If the release changes code, generated artifacts, dependencies, or anything beyond release metadata, run `swift build` and then `swift test`.
   - Keep that order so build failures surface before the slower test pass.
   - If the change is changelog-only or release-metadata-only, verification can be skipped and that should be stated explicitly.
6. Commit the release metadata on the release preparation branch.
   - Create a dedicated commit such as `Prepare <version> release`.
   - Push the branch and open a PR. Do not push directly to `main`.

### Phase B: Publish after merge

7. Confirm the release metadata PR is merged.
   - Do not publish if the release metadata is only on the preparation branch.
   - If the user has not confirmed merge status, verify it with `git fetch origin` and the PR status before continuing.
8. Publish from `main`.
   - Switch to `main`.
   - Fetch and fast-forward to `origin/main`.
   - Confirm the release metadata commit is present on `main`.
   - Do not create or push a new commit directly on `main`.
9. Create or correct the tag.
   - Create an annotated tag named exactly `<version>`.
   - Never use a `v` prefix.
   - If the tag already exists on the wrong commit, move it only after the correct `main` commit exists, then force-push the tag update.
10. Publish or correct the GitHub release.
   - If no release exists, create it from the tag with notes sourced from the new changelog section.
   - If a release already exists, edit it so the notes and tag reference stay aligned with the corrected tag.
   - Inspect `scripts/release.rb` before using it. Use explicit `git` and `gh release` commands instead if the script's generated notes do not match the changelog-sourced release notes for this release.
11. Re-check final state.
   - Confirm `HEAD`, `origin/main`, and `<version>^{}` resolve to the same commit.
   - Confirm the GitHub release URL and whether it is a draft or prerelease.
12. Point `main`'s README at a published prerelease.
   - While a prerelease line such as `2027.1.0-beta.N` is released from a release branch, `main`'s README has a callout that recommends the latest prerelease and links its release page, migration guide and `CHANGELOG.md` at that tag.
   - After publishing a new prerelease, open a PR against `main` that moves every link in the callout to the new tag and updates its requirement notes, such as the minimum Swift or macOS version.
   - Check that each linked path exists in the new tag with `git cat-file -e <version>:<path>`, because files move between prereleases. From the first prerelease after 2027.1.0-beta.5, the migration guide is `Sources/SlackKit/SlackKit.docc/MigratingTo2027.md`, not `MIGRATING_TO_JAVA_DERIVED_MODELS.md`.

## Guardrails

- Do not publish release tags from feature branches, topic branches, or detached HEAD states.
- Do not push release metadata directly to `main`; use a branch and PR.
- Do not run `ruby scripts/release.rb <version> --yes` on the release-preparation branch because it creates and pushes the tag and GitHub release.
- Do not use `scripts/release.rb` blindly; inspect it first because its release-note behavior may differ from the changelog-sourced notes required for the current release.
- Do not tag before the changelog update is committed.
- Do not use SemVer-style versions such as `0.12.0` for new releases.
- Do not assume an existing release tag is correct; inspect it.
- Prefer editing an existing GitHub release instead of creating duplicates.
- If branch protection messages appear during push, report them, but continue only if the push actually succeeds.

## Useful Commands

Preparation commands:

- `git status --short --branch`
- `git checkout -b codex/release-<version-with-dashes>`
- `git rev-parse HEAD && git rev-parse origin/main`
- `git log --oneline <previous-tag>..main`
- `swift build`
- `swift test`
- `git tag --list`
- `gh release view <version> --json url,targetCommitish,tagName,name,isDraft,isPrerelease`

Publication commands, only after the release metadata PR is merged and `main` is fast-forwarded:

- `ruby scripts/release.rb <version> --yes` only after inspecting that the script behavior matches the intended release
- `git tag -a <version> -m "<version>"`
- `git tag -fa <version> -m "<version>"`
- `git push origin <version>`
- `git push --force origin <version>`
- `gh release create <version> --title "<version>" --notes-file <path>`
- `gh release edit <version> --title "<version>" --notes-file <path>`

## Output

Report:
- The release commit SHA on `main`
- Whether verification was run
- Whether the tag was newly created or moved
- The GitHub release URL
- For a prerelease, the PR that updates `main`'s README callout
