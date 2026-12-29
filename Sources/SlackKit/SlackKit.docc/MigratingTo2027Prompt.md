# Prompt for Migrating to 2027.x

Have a coding agent migrate your app from swift-slack 2026.x to the latest 2027 release.

## Overview

Paste this prompt into a coding agent, such as Claude Code or Codex, in your app's directory, or give the agent its URL:

```text
Fetch this URL with curl and follow the prompt in it to migrate this app:
https://raw.githubusercontent.com/ainame/swift-slack/main/Sources/SlackKit/SlackKit.docc/MigratingTo2027Prompt.md
```

The prompt holds only the steps. The agent reads what changed from <doc:MigratingTo2027> in the package that SwiftPM checks out, so the guide matches the version you migrate to. For a release after 2027.1.0, it also reads the changelog sections of the newer versions.

Review the diff and try the app in a Slack workspace afterwards: a build and tests don't show every change in behavior.

## Prompt

```text
Migrate this app from swift-slack 2026.x to the latest 2027 release. Leave the
changes uncommitted.

1. Run `git status` and stop if there are uncommitted changes. Find the
   swift-slack version and traits in use, and how this project builds and runs
   its tests. If it already uses a 2027 version, stop and tell me: this prompt
   is for 2026.x. If it defines traits of its own, build each configuration
   whenever a step below says to build.
2. If the app uses a version before 2026.10.2, read
   https://raw.githubusercontent.com/ainame/swift-slack/main/CHANGELOG.md
   for the versions newer than that one, up to and including 2026.10.2, and
   apply their breaking changes. Update to 2026.10.2, make a clean build and
   fix the deprecation warnings that come from swift-slack. Run the tests, if
   there are any, and note failures. If swift-slack itself doesn't compile, or
   a Web API method is missing, note it and go on: don't work around it.
3. Require swift-slack `from: "2027.1.0"`, which also accepts later 2027
   releases, and keep the traits. Raise the macOS platform to 15 if it is
   lower. Remove the `SlackModels` product. Replace every `import SlackModels`
   with `import SlackKit`, or with `import SlackClient` in a target that
   doesn't depend on `SlackKit`, and every `SlackModels.` prefix with
   `Components.Schemas.`; a leftover import can still compile until the next
   clean build. Resolve the package, check which version it resolved to, and
   require that version in `from:`.
4. Read MigratingTo2027.md in
   .build/checkouts/swift-slack/Sources/SlackKit/SlackKit.docc/, then the
   pages in that directory that apply to this app. `<doc:Name>` is the file
   Name.md. Xcode keeps checkouts in SourcePackages/checkouts in the project's
   DerivedData. If you can't find them, fetch each file by name, replacing
   VERSION with the resolved version:
   https://raw.githubusercontent.com/ainame/swift-slack/VERSION/Sources/SlackKit/SlackKit.docc/MigratingTo2027.md
   CHANGELOG.md is at the root of the checkout. To fetch it, use VERSION too.
   The guide covers 2027.1.0. If a later version was resolved, also read the
   changelog sections of every version newer than 2027.1.0, up to and
   including the resolved one. The newest version comes first, so they are
   above the 2027.1.0 section. Where they differ from the guide, follow them.
   Skip `[Unreleased]` and the beta sections: later betas changed or reverted
   some of what they describe.
5. Apply the renames from the guide first, because a build may stop at the
   errors of one file. Then build, including the tests, and fix the remaining
   errors as the guide and those changelog sections describe. Look up a type's
   new name in the guide or in the checked-out sources instead of guessing.
   Handle new optionals instead of force unwrapping them. Don't change
   unrelated code.
6. Go through every item in "Check the changes without a compiler error", and
   every change in behavior in those changelog sections, even if the build
   passes, and search the whole repository for what it names, including
   deployment, monitoring and alert settings. Fix code that calls `ack` twice
   or matches an event that is no longer `.unsupported`. For the other items,
   don't change settings or code to bring the 2026.x behavior back: most apps
   are better off with the new defaults, and some settings don't restore it
   completely. If this app seems to rely on the old behavior, leave it and ask
   me, with the options. That includes settings outside the code, such as
   alerts.
7. Make a clean build and run the tests again. Report what you changed, what
   you found for each item in step 6 with the file and line, your questions,
   and what I should try in a Slack workspace. Tell me if building with extra
   traits added pins to Package.resolved.
```
