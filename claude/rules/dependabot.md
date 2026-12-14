---
paths:
  - ".github/dependabot.yml"
  - ".github/dependabot.yaml"
---

# Dependabot Style Guide

## One PR for Everything

Group updates as far as Dependabot allows: every ecosystem's version updates,
majors included, arrive together as one weekly PR.
Separate PRs per ecosystem or directory overlap,
and each goes stale (or conflicts) as soon as another merges.
The cost is that one breaking bump holds up the batch,
and fixing or splitting it out is part of reviewing that week's PR.

Do this with a top-level `multi-ecosystem-groups` entry
that every `updates` entry joins:

```yaml
version: 2

multi-ecosystem-groups:
  dependencies:
    schedule:
      interval: "weekly"
      day: "saturday"
    open-pull-requests-limit: 1

updates:
  - package-ecosystem: "github-actions"
    directories:
      - "/"
      - "/.github/actions/*"
    multi-ecosystem-group: "dependencies"
    patterns: ["*"]
    cooldown:
      default-days: 7
    groups:
      github-actions-security:
        applies-to: security-updates
        patterns: ["*"]

  - package-ecosystem: "uv"
    directory: "/"
    multi-ecosystem-group: "dependencies"
    patterns: ["*"]
    versioning-strategy: increase-if-necessary
    cooldown:
      default-days: 7
      semver-major-days: 30
    groups:
      uv-security:
        applies-to: security-updates
        patterns: ["*"]
```

- **The schedule and `open-pull-requests-limit` go on the group, never on an update.**
  A limit on an update that joins a multi-ecosystem group fails Dependabot's
  own config check, which then keeps running the last config it accepted.
  The `check-jsonschema` schema passes both shapes,
  so only the Dependabot check on the default branch, after merge, shows it.
- **Every update in the group needs `patterns`**; `["*"]` takes everything.
- **Security updates get a per-ecosystem group** (`applies-to: security-updates`).
  They open as advisories appear rather than on the schedule,
  so they can't join the weekly PR, but grouping them per ecosystem
  keeps a burst of advisories to one PR each.
- **List local actions' directories.**
  The `github-actions` ecosystem at `/` reads `.github/workflows/`
  but not composite actions under `.github/actions/`,
  whose pins otherwise never update.

Saturday lands the PR where it sits ready for review over the weekend
without interrupting the work week.

## uv: Raise Floors Only When Needed

Set `versioning-strategy: increase-if-necessary` on `uv` updates.
A lower bound in `pyproject.toml` names the release a feature or fix needs,
and the lockfile pins everything else, so Dependabot moves `uv.lock`
and raises a floor only when the new release falls outside it.

## Cooldown

Always set `cooldown`. It delays version updates by a set number of days so a
PR only opens once a release has aged. This is a supply-chain defense: a
compromised or malicious release is usually caught and pulled within days, so
waiting keeps the bad version from ever being proposed for merge.

```yaml
cooldown:
  default-days: 7
  semver-major-days: 30
  exclude:
    - "counterweight"
    - "without-*"
```

- **Match the package manager's own cooldown.**
  Dependabot updates the lockfile by running the package manager,
  which still applies the repo's own window (uv's `exclude-newer`
  in `pyproject.toml`), so a shorter Dependabot cooldown only proposes
  releases the resolver refuses.
- **Exempt your own packages** with `exclude`, mirroring the package manager's
  exemption (uv's `exclude-newer-package`), so their releases arrive the day
  they ship. `exclude` takes wildcards and wins over `include`.
- **Security updates ignore `cooldown`,** but the package manager's window
  still applies when Dependabot resolves them, so a fix younger than the window
  can fail to resolve until that one package is exempted.

The `semver-*` fields (`semver-major-days`, `semver-minor-days`,
`semver-patch-days`) only apply to ecosystems that version semantically.
`github-actions`, `docker`, `terraform`, and `devcontainers` support only
`default-days`; adding a `semver-*` field there fails config validation with
`The property '#/updates/0/cooldown/semver-major-days' is not supported for
the package ecosystem 'github-actions'`. For those, set just `default-days`.

## References

- [Dependabot options reference](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference)
- [Configuring multi-ecosystem updates](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/configuring-multi-ecosystem-updates)
