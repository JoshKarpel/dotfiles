---
name: bump-deps
description: >
  Bring a repo's dependencies up to date in one change on the current branch:
  every ecosystem (uv, Cargo, npm, mise, GitHub Actions, container images),
  majors included, within the repo's cooldowns; security fixes, with narrow
  cooldown exemptions; superseding pending Dependabot PRs, broken ones
  especially; and reviewing the Dependabot config against current preferences.
  MUST be invoked when asked to bump, upgrade, or update dependencies, to fold,
  replace, or supersede Dependabot PRs, to fix a failing Dependabot PR, to take
  a security update or act on a Dependabot alert, or to catch a repo up on its
  toolchain.
---

# Bump Dependencies

One change moves every dependency the repo has,
to its newest release that has cleared the repo's cooldown,
majors included.
It goes on the branch the session is on.

## Survey First

Find what the bump has to absorb before touching anything:

- **Pending Dependabot PRs.**
  `gh pr list --author app/dependabot --json number,title,statusCheckRollup`.
  A failing one shows a breakage this bump will hit too,
  so read its failure (the `debug-gha` skill) and plan the fix
  rather than meeting it in CI.
- **Open security alerts.**
  `gh api 'repos/{owner}/{repo}/dependabot/alerts?state=open' --jq '.[] | [.dependency.package.ecosystem, .dependency.package.name, .security_vulnerability.first_patched_version.identifier, .security_advisory.severity] | @tsv'`.
  Each first patched version is a floor this bump must reach,
  cooldown or not.
- **The repo's own auditors** (`cargo deny`, `npm audit`), if it runs any.
  Their advisory databases differ from GitHub's,
  so CI can fail on an advisory no alert mentions.
- **Whether Dependabot accepted the current config.**
  Dependabot validates `.github/dependabot.yml` only after it reaches
  the default branch, and on a failure keeps running the last config it accepted,
  silently.
  Find the last default-branch commit that touched the file
  (`git log -1 --format=%H origin/<default> -- .github/dependabot.yml`)
  and read its check:
  `gh api 'repos/{owner}/{repo}/commits/<sha>/check-runs' --jq '.check_runs[] | select(.app.slug == "dependabot") | [.name, .conclusion] | @tsv'`.

## Review the Dependabot Config

Every run brings `.github/dependabot.yml` up to current preferences,
in the same change.
Read `~/.claude/rules/dependabot.md`, then the config, and fix any drift:
grouping, cooldowns that match each package manager's own window,
exemptions for my own packages mirrored from the package manager's,
and an entry (with every directory) for each ecosystem the repo now has.
A repo with no config gets one.
A config that failed its check (above) is the first thing to fix.

## Bump Each Ecosystem

Read each manifest before changing it (`pyproject.toml`, `Cargo.toml`
and `.cargo/config.toml`, `package.json` and `.npmrc`, `mise.toml`,
the workflows), which loads the rule carrying that ecosystem's cooldown setting
and exemption syntax.

- **Majors are in scope,
  and the routine update commands don't reach them.**
  `cargo update` stays inside each `^` requirement
  (`--breaking` is nightly-only), and `npm update` inside each range,
  so a major means editing the requirement (`cargo add <crate>@<version>`,
  `npm install <package>@<version>`).
  uv's floors-only requirements already admit majors, so `uv lock --upgrade` takes them.
  A major that needs code changes gets them here;
  one that can't move yet (an upstream it depends on hasn't, say)
  is named in the PR as deliberately left.
- **Pins are bumped by hand:**
  mise tools, action SHAs, image digests, toolchain versions.
  A toolchain version is usually written in several places (`mise.toml`,
  a Dockerfile, a justfile, a pre-commit hook),
  so grep for the old version string to find every copy.
- **A release inside the cooldown stays out**, apart from security fixes
  (below).
  A resolver failure naming a crate whose every release in range is too young
  or yanked is the cooldown working; take the release in a later bump.

## Versions That Must Move Together

When two packages bundle or download the same binary,
compare what each bundles, not their version numbers.
Playwright is the standing case: the Python and npm packages version separately,
and a Python release can bundle the driver from an earlier npm release.
They share one Chromium only when both `browsers.json` files name
the same revision: `playwright/driver/package/browsers.json` in the virtualenv's
`site-packages`, and `node_modules/playwright-core/browsers.json`.

## Security Fixes Inside the Cooldown

Take the first patched version even when it's younger than the window,
exempting only that package:

- **uv:** `exclude-newer-package = { <package> = false }` in `pyproject.toml`.
  Not `uv lock --exclude-newer-package` on the command line:
  `uv.lock` records the override,
  so the next plain `uv lock` reverts the package
  and `uv lock --check` fails until it does.
  Remove the exemption in a later bump, once the release has aged.
- **Cargo:**
  `CARGO_RESOLVER_INCOMPATIBLE_PUBLISH_AGE=allow cargo update -p <crate>`,
  naming each crate.
  The lockfile keeps it afterwards, so there's nothing to remove.
- **npm:** `min-release-age-exclude[]=<package>` in `.npmrc`,
  removed in a later bump.

A Dependabot security update skips Dependabot's cooldown
but not the package manager's,
so the same exemption is what unblocks a security PR that failed to resolve.

## Land

Run the repo's full checks locally, then land through `git land`
and wait with `claude-wait-checks`.
The PR description says, per ecosystem, what moved;
each major and the code it needed;
what was deliberately left, and why;
each cooldown exemption and the advisory behind it;
and which Dependabot PRs this supersedes (`Supersedes #2, #9`).
Closing those PRs is mine.
