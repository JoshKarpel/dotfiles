# Agent Harness Parity

Artifact: https://claude.ai/code/artifact/d4431357-c7c1-4e11-a65c-5e363f1b72e8

This plan covers what it takes for Codex and pi to run with the same instructions,
rules, skills, hooks, and guardrails that `claude/` gives Claude Code,
including the commit-and-land workflow built on `git land`.
It analyzes all three harnesses, but implements Codex only.
pi is analyzed so the Codex design doesn't close doors on it;
building pi's side waits on the risks in [pi](#pi).
The goal for Codex is as close to full parity as the harness allows,
with each remaining gap named.

Versions: Claude Code 2.1.358, Codex CLI 0.166.0, and pi 1.5.0.
Codex claims marked _ran_ come from driving the installed binary
against a mock model server with a throwaway `HOME`.
Those marked _source_ come from reading
[Codex at that tag](https://github.com/openai/codex/tree/6ff1e1ca3b30fc8b914720681fcf5fe62e95f856).
pi claims come from the docs shipped with its binary, and none of them were run.

## The question

Can one source tree, `claude/`, drive three harnesses with different configuration
models, without becoming three hand-maintained copies that drift apart?
If so, what does each piece of Claude config turn into on the other two,
and what can't be carried over?

For Codex the answer is yes, and the hardest part is shown to work.
The unmodified `claude-stop` took a Codex session through the finishing pass,
the commit, and the report, behind a throwaway shim of about thirty lines (_ran_).

## What each harness offers

| Capability | Claude Code | Codex | pi |
|---|---|---|---|
| Global instructions | `~/.claude/CLAUDE.md` | `~/.codex/AGENTS.md`, or `AGENTS.override.md` instead of it | `~/.pi/agent/` holds one file: `AGENTS.override.md`, `AGENTS.md`, or `CLAUDE.md` |
| Repo instructions | `CLAUDE.md` | `AGENTS.md`; `CLAUDE.md` through `project_doc_fallback_filenames` | `AGENTS.md` or `CLAUDE.md`, per directory |
| Rules, global and per repo | `~/.claude/rules/`, `.claude/rules/` | None | None (an example extension lists a repo's rules) |
| Skills | `~/.claude/skills` | `~/.agents/skills`, `~/.codex/skills` | `~/.agents/skills`, `~/.pi/agent/skills` |
| Hooks | Subprocess, JSON on stdin, exit 2 blocks | Subprocess, nearly the same payload, exit 2 blocks, trust by hash | None. In-process TypeScript extensions |
| Permissions | `allow`, `ask`, and `deny` patterns, auto mode | Sandbox, approval policy, `PermissionRequest` hook | None. Every tool call runs |
| Command wrapper | `CLAUDE_CODE_SHELL_PREFIX` | A `PreToolUse` hook can rewrite the command | `shellPath` names the shell that runs each command |
| Waking on background work | The harness re-invokes the session | None found | Not looked at |
| Status line | Command | A choice of built-in items | Extension |

## Design

### One source, three kinds of projection

`claude/` is the source of truth ([decision 1](#decisions)).
Each other harness gets a projection of it,
and every piece of config falls into one of three kinds:

- **Link**, where the format is the same: skills.
- **Generate**, where the knowledge is the same but the notation differs:
  the instruction bundle, `hooks.json`, and the parts of `config.toml` we own.
  Generated files converge, so a run that changes nothing writes nothing.
- **Adapt**, where the behavior is the same but the runtime protocol differs:
  a shim that runs a Claude-dialect hook and translates its input and output.

```mermaid
flowchart LR
  subgraph src["claude/ (source)"]
    CM["CLAUDE.md"]
    RU["rules/*.md"]
    SK["skills/"]
    ST["settings.json<br/>hooks + permissions"]
  end
  BIN["bin/claude-* hooks<br/>(Claude dialect)"]
  subgraph codex["~/.codex"]
    AO["AGENTS.override.md"]
    HJ["hooks.json"]
    CT["config.toml<br/>(owned keys only)"]
  end
  AS["~/.agents/skills"]
  subgraph pi["~/.pi/agent (analysis only)"]
    PA["AGENTS.md"]
    PX["extensions/agent-hooks.ts"]
  end
  CM -->|generate bundle| AO
  RU -->|path-less into bundle| AO
  SK -->|link| AS
  ST -->|generate| HJ
  ST -->|read at run time| APC["agent-permission-check"]
  HJ -->|agent-hook codex| BIN
  HJ --> APC
  AO -.->|same bundle| PA
  AS -.-> pi
  PX -.->|spawn, Claude payload| BIN
```

### Hooks stay in one dialect

Every hook in `bin/` speaks Claude's protocol, and that stays the only protocol they
speak.
A single shim, `agent-hook codex <script>`, absorbs the differences.
Teaching each script a second dialect would spread one translation
across every hook.

The shim is needed rather than a convenience.
Codex rejects a hook's whole output if it contains a field Codex doesn't know
([source](https://github.com/openai/codex/blob/6ff1e1ca3b30fc8b914720681fcf5fe62e95f856/codex-rs/hooks/src/schema.rs#L452-L466)).
Without the shim, the JSON `claude-stop` prints today marks the hook failed,
and the turn ends with nothing checked, committed, or reported (_ran_).

| Where | Claude's dialect | Codex's dialect | Evidence |
|---|---|---|---|
| Turn payload | `prompt_id` | `turn_id`, the same value on every stop within a turn, continuations included | ran |
| `Stop`, block | `hookSpecificOutput.additionalContext` | `decision: "block"` with the text as `reason` | ran |
| `Stop`, allow | Empty stdout | Empty stdout works, though the [hooks page](https://learn.chatgpt.com/docs/hooks) says JSON is required | ran |
| `Stop` payload | `background_tasks`, `session_crons` | Neither | ran |
| `PreToolUse`, allow | `permissionDecision: "allow"` | Marks the hook failed and runs the command anyway, unless it comes with `updatedInput` | ran |
| `PostToolUse`, redact | `updatedToolOutput` | `decision: "block"` with the replacement as `reason`: the model sees only the masked text | ran |
| `PreToolUse`, edits | `tool_input.file_path` per file | `apply_patch`, with one patch over several files in `tool_input.command` | ran |
| Hook text | No limit we have met | About 2,500 tokens, then a preview and a file path. `additionalContextLimit: 0` lifts it for context, but nothing lifts it for a `Stop` reason | source |

So the shim copies `turn_id` to `prompt_id` on the way in,
splits an `apply_patch` call into one `Edit` or `Write` payload per file,
and rewrites the output on the way out.

It also exports `AGENT_HARNESS=codex`.
A few hooks are right about _when_ to speak but wrong about _what_ to say on Codex,
and those read the variable:

- `claude-git-status` and `claude-stop-land` describe waiting on checks in the
  background, which Codex can't do ([Landing](#landing-from-codex)).
- `claude-stop-plan-artifact` asks for an Artifact publish.
  Codex has no Artifact tool, so there the check exits silently.
- `claude-sleep-poll-check` explains Claude's background tasks.

Codex trusts each hook by a hash of its definition,
and skips an untrusted one until it's approved through `/hooks`.
Definitions of the form `agent-hook codex claude-uv-check` change only when
the set of hooks changes, not when a script's body does.
The generator doesn't write the trust hashes itself, since that review is Codex's guard.
It prints a reminder to run `/hooks` when the definitions changed.

### Which harnesses each piece reaches

Not everything in `claude/` applies off Claude.
A hook declares the harnesses it supports with a marker comment line,
following the `# CLAUDE_HOOK_SELFTEST` convention:

```bash
# AGENT_HARNESSES: claude codex
```

The generator reads `settings.json` for _when_ a hook fires and the marker for _where_,
so there's no separate list to drift.
A skill carries the same fact in Agent Skills `metadata` (`harnesses: claude`),
and the linker skips it for `~/.agents/skills`.
A hook without the marker is Claude only, so a new hook never reaches Codex by accident.

## Landing from Codex

On Claude, work reaches GitHub through one sequence:
the stop checks ask for a commit, then for `git land`, then for the report.
[Letting Claude commit and push](letting-claude-commit-and-push.md) has the reasoning.
The scripts are plain git and `gh`, so Codex can run them,
but its sandbox stops nearly every step by default.

With `workspace-write`, `.git` is read-only, a linked worktree's git directory included.
The network is off, and nothing outside the workspace and `/tmp` is writable.
Each blocked step has a way through:

| Step | In the sandbox | How it gets through | Evidence |
|---|---|---|---|
| Pre-commit in `claude-stop-precommit` | Not affected | Hooks run outside the sandbox | ran |
| `git commit` | Fails: `.git` is read-only | The model requests escalation, and the `PermissionRequest` hook approves it from `allow` | ran |
| Write the PR draft | Fails: `~/.local/state/git-land` is read-only | Add the directory to `writable_roots` | failure ran |
| `git land` | Would fail: no network, and uv can't write its cache | Escalation, approved from `allow` | same path as the commit |
| `git land --workflows` | Same | Escalation. It's under `ask`, so the hook stays silent and Codex asks Josh | ran |
| `git push`, `gh pr create` | Never reached | `deny`, on `PreToolUse` | planned |
| `claude-wait-checks` | Would fail: no network | Escalation, then the model polls it within the turn | planned |

The sandbox is what makes `ask` work.
`PermissionRequest` fires only when Codex would ask for approval,
and with the sandbox off it never needs to.
`git land --workflows` would then run without anyone approving it.
Because the network is off, everything that publishes has to request escalation,
and that request is where `allow` and `ask` apply.

Three limits follow:

- **`codex exec` can't land.**
  It forces `approval: never` whatever the config says (_ran_),
  so an escalation is refused rather than asked about.
  Unattended Codex runs need a different answer, which is out of scope here.
- **Automatic review can't stand in for Josh.**
  With `approvals_reviewer = "auto_review"`,
  a request the hook stays silent on goes to a model (_source_).
  The setting stays `user`.
  If it's ever changed, the hook has to refuse `ask` matches instead of staying silent.
- **Waiting on checks holds the turn open.**
  On Claude, `claude-wait-checks` runs in the background and its exit wakes the session.
  I found nothing in Codex's source that starts a turn when a background terminal exits.
  On Codex the instruction is to run it in the foreground and poll it to its deadline.
  `codex queue --resume` can wake a thread,
  but it relies on the shared daemon, which [this plan turns off](#the-shared-daemon).

## Codex parity map

Parity is **full** where Codex behaves the same,
**partial** where the behavior is close with a named difference,
and **gap** where Codex has no mechanism.

### Instructions and rules

| Claude | Codex | Parity |
|---|---|---|
| `~/.claude/CLAUDE.md` and path-less rules | Bundle at `~/.codex/AGENTS.override.md`, followed by exe.dev's `AGENTS.md`, which the override would otherwise hide. The bundle is about 111 KB and arrives whole (_ran_) | Full |
| Global path-scoped rules | A hook adds a rule the first time a matching path appears in a `Bash` or `apply_patch` call, once per `session_id` ([decision 2](#decisions)) | Partial |
| A repo's `.claude/rules/` | The same hook, with the repo's directory as a second root. Path-less ones load at `SessionStart` | Partial |
| Repo `CLAUDE.md` | `project_doc_fallback_filenames = ["CLAUDE.md"]`, with `project_doc_max_bytes` raised past its 32 KiB default for the larger ones | Full |
| Subdirectory `CLAUDE.md`, lazy | Codex reads every file from the repo root down to the working directory, at the start | Partial |

A repo's own rules matter more than they look.
This repo's hook, self-test, `bin/`, and work-session guidance is in `.claude/rules/`,
so a Codex session that reads only `CLAUDE.md` misses the conventions
for the files it's most likely to edit here.

Lazy loading is weaker on Codex than on Claude in one way.
Claude loads a rule when the Read tool opens a matching file, before any edit.
Codex has no Read tool: it reads through the shell,
where finding the path is a guess from the command's text.
A path in an `apply_patch` call is exact, but by then the edit is written.
When a patch touches a file whose rule hasn't loaded,
the hook therefore blocks that first patch with the rule as the reason,
and the model writes it again knowing the rule.

The bundle is Claude-flavored in places: it names `~/.claude/rules/`,
the Read and Edit tools, and permission prompts Codex doesn't have.
That's acceptable at first.
If a line turns out to mislead Codex, the fix is a harness marker on the text,
not a second copy of the file.

### Skills

| Claude | Codex | Parity |
|---|---|---|
| `~/.claude/skills/*` | Linked into `~/.agents/skills/` ([decision 3](#decisions)), and listed in the prompt (_ran_) | Full |
| Skills about Claude Code itself | Marked `harnesses: claude` and not linked: `harvest-sessions`, `hook-creator`, `plan-page`, `review-claude-config`, and `skill-creator` | Gap, by choice |
| `/skill-name` | `$skill-name` | Full |

`skill-creator` also collides with the skill of that name Codex ships:
linking it puts both in the prompt (_ran_).

### Hooks

| Claude registration | Codex | Parity |
|---|---|---|
| `SessionStart`: just-list, pre-commit-reminder, python-version, gh-status, git-status | Same event. The `source` values are Claude's plus `fork`, and plain stdout becomes context. Set `additionalContextLimit: 0` | Full |
| `PreToolUse Bash` guards: uv, tmpdir, git-dash-c, aws-option-order, http-server-bind, rm-scope, git-commit | Same, through the shim. An unmodified exit-2 guard blocks and its message reaches the model (_ran_) | Full |
| gh-api-check | Refusals on `PreToolUse`, approvals on `PermissionRequest`, since `gh` needs the network | Full |
| awk-check, git-other-repo-check | Not registered: they only approve reads, and the sandbox runs those without asking | Not applicable |
| shell-comment-check, avoid-approval-prompts | Not registered: they work around Claude's permission matcher | Not applicable |
| sleep-poll-check | Same, with its message chosen by `AGENT_HARNESS` | Full |
| `UserPromptSubmit`: prompt-snapshot | Same, given `prompt_id` by the shim (_ran_) | Full |
| `Stop`: `claude-stop` (question gate, pre-commit, finishing pass, plan page, commit, land, and report) | Same, through the shim. The finishing pass, commit, and report ran in order (_ran_) | Partial, below |
| tab-status | `UserPromptSubmit`, `PostToolUse`, `Stop`, and `SessionEnd` as on Claude. Waiting comes from `PermissionRequest` and from `PreToolUse` on `request_user_input`. `Interrupt` can reset the tab after Esc | Full |
| `Notification`: claude-sound | `PermissionRequest` for approvals. The stop sound comes from `claude-stop` | Full |
| `PostToolUse`: redact-secrets | Through the shim. The masked text replaces the whole result, and the UI shows it as a hook block (_ran_) | Partial |
| plan-page-check, plan-page-published | The edit half works on split patches. The publish half has no Artifact tool to watch | Partial |

`claude-stop` falls short of parity in two ways:

- The payload doesn't list background work.
  A pause therefore reads as a finish,
  and the checks can run while a subagent is still editing.
- The question gate calls `claude -p`, so it needs Claude Code logged in on the machine.
  When the call fails, the reply counts as not a question and the checks run,
  as they do on Claude.

### Permissions

One hook, `agent-permission-check`, reads `permissions` from `settings.json`,
so the lists stay declared once.

| Claude | Codex | Parity |
|---|---|---|
| `deny` on `Bash` | `PreToolUse`, matched against every segment of a compound command | Full |
| `deny` on `Edit` (`.env`, `uv.lock`) | The same hook on `apply_patch`, with paths from the patch | Full |
| `deny` on `Read` | The `Bash(*.env*)` and `Bash(*.aws/credentials*)` entries cover shell reads, and Codex reads files through the shell | Full |
| `allow` | `PermissionRequest`, approving only when every segment matches. It matters for what leaves the sandbox: git writes, `gh`, `aws`, `kubectl`, and `uv sync` | Full |
| `ask` | The same hook stays silent, so Codex asks Josh. A match that never leaves the sandbox runs without asking | Partial |
| `defaultMode: auto` | None used. `approvals_reviewer` stays `user`, so an unlisted escalation asks Josh | Gap, by choice |
| No sandbox | `workspace-write`, with `~/.cache/uv` and `~/.local/state/git-land` as extra `writable_roots` ([decision 4](#decisions)) | Different by design |

The hook has to follow Claude's matching rules,
which `claude/rules/claude-permissions.md` describes:
deny, then ask, then allow; wrappers such as `timeout` are stripped;
and a leading environment assignment hides a command from `allow` but not from `deny`.
Its self-test takes its cases from that rule.

An approval is worth more on Codex than it looks, because it runs the command
with no sandbox.
That's the exposure those entries already have on Claude,
so the lists don't need a second review, but the matcher has to be strict:
a compound command with one unmatched segment gets no approval.

### Everything else

| Claude | Codex | Parity |
|---|---|---|
| `claude-shell` memory cap | A `PreToolUse` hook can rewrite each command to run under `claude-shell`, which puts it in `claude-work.slice` (_ran_, sandbox off). Inside the sandbox `systemd-run` can't reach the user bus and the command fails (_ran_) | Gap for sandboxed commands |
| `statusLine` command | `tui.status_line` picks from built-in items, so no CI or land state | Gap |
| Output styles, `harry` alias | `codex -c developer_instructions=...` per run | Full |
| Telemetry off | `analytics.enabled = false` and `feedback.enabled = false`. I found no `DO_NOT_TRACK` in the source, so the export in `commonrc-pre` doesn't cover Codex | Full |
| `effortLevel`, `model` | `model_reasoning_effort`, `model` (Codex's own models) | Not shared |
| `autoMemoryEnabled: false` | The `memories` feature is off by default | Full |

The memory cap is the gap with a consequence:
an uncapped runaway command can make the whole VM unreachable.
Running all of Codex in a capped scope of its own covers it at a cost,
since the kernel may then kill Codex rather than the command.
Phase 7 tries that against a wrapper that caps each command without systemd.

### The shared daemon

Codex's terminal UI now starts one background server
and runs every session inside it, by default (_source_).
Hooks take their environment from the process hosting the session
([source](https://github.com/openai/codex/blob/6ff1e1ca3b30fc8b914720681fcf5fe62e95f856/codex-rs/hooks/src/registry.rs#L83)),
so they would see the variables of whichever pane started the server first.
`claude-tab-status` finds its tab from the zellij variables,
so every session would mark that one tab.
`link-codex` therefore sets `features.daemon_auto_start = false`.

## pi

pi could get three things without an extension:

- Skills, since it reads `~/.agents/skills`.
- Global instructions, from the same bundle at `~/.pi/agent/AGENTS.md`.
- The memory cap, through `shellPath`.
  pi runs `<shellPath> -c <command>`, so a small script that hands
  the command to `claude-shell` would put it in the slice. pi has no sandbox in the way.

Everything past those goes through extensions, and that's where the risk is.

### Why extensions are the hard part

Claude and Codex run a hook as a subprocess behind a small protocol:
JSON in, exit code and JSON out.
pi has no such boundary.
An extension is TypeScript loaded into the pi process
that subscribes to lifecycle events and returns typed results.
That difference has consequences:

1. A second implementation of the hook protocol.
   For pi to run `bin/` hooks, an extension has to reproduce Claude's semantics:
   matchers, groups launched together, exit 2 versus JSON decisions, and timeouts.
   That's code that can drift from Claude's, in a language nothing else here uses.
2. The contract is a moving TypeScript API.
   pi released five minor versions between 2026-10-01 and 2026-11-02,
   and 1.5.0 has a breaking change to how tool arguments are validated.
3. Failures close everything.
   A `tool_call` handler that throws blocks the tool.
   One bug in the adapter would block every `bash` call.
4. Nothing to fall through to.
   pi never prompts, so a hook that stays silent means the command runs.
   `allow` and `ask` mean nothing, and `git land --workflows` has nobody to approve it.
   The deny list becomes the whole policy, and `ask` entries would have to join it.
5. Parallel tool calls.
   One assistant message can start several tool calls at once,
   so a hook can't assume it sees calls in order.
6. It runs beside exe.dev's own extension,
   and load order decides which handler sees an event first.

Extensions can also reach behavior Codex's hooks can't.
`tool_result` can redact a result in place and add a rule to a `read` result,
and `agent_before_settle` can request a continuation,
so `claude-stop`'s block-and-retry has an equivalent.
pi's ceiling on parity is higher than Codex's, and getting there costs more.

### The shape it would take

If pi is built later, the TypeScript stays as thin as possible,
with every decision still in `bin/`:

- One extension, `agent-hooks.ts`, reads a generated hook table
  (the same generator, with a pi target)
  and spawns each script with a Claude-shaped payload.
  `bash` becomes `Bash`, and `edit` and `write` become `Edit` and `Write`.
- It handles the results: exit 2 or `deny` becomes a block,
  `SessionStart` stdout becomes a message,
  a `Stop` block becomes an `agent_before_settle` continuation,
  and `updatedToolOutput` becomes a `tool_result` replacement.
- A self-test driven through pi's RPC mode, typechecked against the installed version,
  so an upgrade that breaks the API fails a check instead of a session.

## Implementation phases (Codex)

Each phase leaves Codex working and is checked before the next starts.
Two probes cover most of it.
`codex debug prompt-input` renders the prompt without a model call,
and a mock Responses API server drives real hooks and approvals without an account.
Approvals need `codex app-server` rather than `codex exec`,
which never asks for one.

1. **Instructions, skills, and settings.**
   Add `bin/link-codex`, called from `install.sh` beside `link-claude`
   and guarded on `codex` being installed.
   It generates the bundle, links the skills that aren't marked `harnesses: claude`,
   and sets the `config.toml` keys this plan names.
   The TOML-aware helper on `origin/codex` (`link-codex-config`) edits only the keys
   it owns, and is worth carrying over.
   `link-codex` also removes what earlier experiments on that branch left behind:
   a `hooks.json` calling `agent-session-start`, and links in `~/.codex/skills`.
   Check: `prompt-input` shows the rules, exe.dev's text, the skills,
   and a repo's `CLAUDE.md`.
2. **The shim and the guards.**
   `agent-hook`, the `AGENT_HARNESSES` marker, and `hooks.json` generated from
   `settings.json`, starting with `SessionStart` and the `PreToolUse` guards.
   The mock server becomes the shim's self-test, so a Codex upgrade that changes the
   protocol fails a check.
   Check: an exit-2 block, a split patch, and the trust prompt.
3. **Permissions.**
   `agent-permission-check`, for `deny` on `PreToolUse`
   and `allow` and `ask` on `PermissionRequest`.
   This comes before the stop sequence, because until `allow` works
   every commit asks Josh.
   Check: a denied push, an approved escalated commit from a linked worktree,
   `git land --workflows` reaching Josh, and a compound command with one unlisted segment.
4. **The stop sequence and landing.**
   `claude-prompt-snapshot` and `claude-stop` through the shim, with the
   `AGENT_HARNESS` wording for waiting on checks and the plan page skipped.
   Check: one real branch taken from an edit to a draft PR with green checks.
5. **Tab status, sounds, and redaction.**
   Check: two Codex sessions in two tabs each mark their own.
6. **Path-scoped rules**, global and per repo.
   Check: a patch to a file under `bin/` is held once for its rules, then goes through.
7. **The memory cap for sandboxed commands.**

Phases 1 to 3 can be built and checked against the mock server.
Phase 4's check needs a Codex login, which is Josh's to do (`codex login`).

## Decisions

1. **`claude/` stays the shared source.**
   The hook protocol, the rule format, and the skills are Claude's to begin with,
   so nothing gets renamed.
   The cost is a directory named `claude` feeding three harnesses.
   Moving the shared parts to `agents/` would match the name to the job,
   but it touches every script, skill, and doc that names the path
   and changes nothing about how the config works.
2. **Path-scoped rules load lazily.**
   A rule arrives when a matching path first comes up, as on Claude.
   The cost is per-session state and a best-effort path extractor for shell commands.
   The alternative was loading, at session start, every rule that matches a file in
   `git ls-files`.
   That needs no state, but a Python repo would carry `python`, `pyproject`,
   `pre-commit`, `github-actions`, and more from the first turn.
3. **Skills go in `~/.agents/skills`.**
   It's the Agent Skills standard location, and pi reads it too.
   The cost is that a Codex step changes what pi sees.
   `~/.codex/skills` would have kept the change to Codex.
4. **Codex keeps its sandbox.**
   The reason is approvals rather than isolation:
   with the network off, everything that publishes has to request escalation,
   which is the only point where `ask` can stop a command.
   The cost is real.
   Every commit, land, `gh` call, and dependency download is an escalated command,
   the model spends a failed call whenever it forgets to ask,
   and sandboxed commands can't join the memory cap's slice.
   With the sandbox off, those costs go away,
   `ask` entries have to become refusals,
   and Josh runs `git land --workflows` himself.
5. **The projection is built here.**
   It's a few scripts in `bin/`, with the hooks unchanged.
   The cost is tracking Codex's hook protocol ourselves,
   which the shim's self-test turns into a failing check.
   [Prior art](#prior-art) covers the tools it was chosen over.

## Open question

**Which installer owns Codex and pi?**
Both come from the exe.dev image today, outside mise:
Codex in `/usr/local`, owned by root, and pi in `~/.local/pi`.
Their versions change when a VM is rebuilt rather than when `install.sh` runs,
so two boxes can disagree about the protocol the shim targets.
On this box `codex doctor` already offers a newer release.

- **mise**, which has both in its registry: one version per lockfile, a cooldown,
  and the same version on a laptop.
  It shadows the image's copy rather than replacing it,
  and `check_for_update_on_startup` goes off.
- **The image**: nothing to maintain,
  but the shim has to work with whatever version a box has.

mise is my recommendation for Codex, because the shim depends on its version.
pi can wait until there's something here that depends on it.

## Prior art

Several tools already generate per-harness config from one source.
The question for each is whether it handles the hard parts
(hooks, permissions, path-scoped rules, and user-level config),
or only instructions and skills.

| Tool | What it syncs | Model |
|---|---|---|
| [rulesync](https://github.com/dyoshikawa/rulesync) | Rules, ignore, MCP, commands, subagents, skills, hooks, and permissions; project and global | Generate from `.rulesync/` |
| [ruler](https://github.com/intellectronica/ruler) | Instructions, MCP, skills, and subagents; global mode | Generate from `.ruler/` |
| [amtiYo/agents](https://github.com/amtiYo/agents) | Instructions, skills, and MCP | Generate from `.agents/` |
| [ai-config-sync-manager](https://github.com/slash9494/ai-config-sync-manager) | Instructions, skills, agents, MCP, hooks, and permissions, for Claude Code and Codex | Bidirectional sync |
| [ktjn/agent-sync](https://github.com/ktjn/agent-sync) | Global instructions and skills | Symlinks from one master |

Only rulesync claims the hard parts for all three harnesses.
ruler, amtiYo/agents, and ktjn/agent-sync stop at instructions and skills,
which are the easy third of this plan.
ai-config-sync-manager gives each harness's files equal standing as a source,
and conflicts follow from that.

In rulesync's v41.0.0 source, the hard parts work like this:

- **Codex hooks.** It writes the registrations and passes a hook's output through
  unchanged, so our `Stop`, redaction, and approval output would all be rejected.
- **pi hooks.** It generates an extension that runs each command with _no_ stdin payload
  and ignores JSON output.
  Every hook here reads its command from stdin, so none would see what it checks.
- **pi stop.** It continues on exit 2 at most once per run.
  That's the part worth copying if pi is built.
- **pi permissions.** Only the set of tools enabled at startup.
- **Path-scoped rules on Codex.** Folded into the root `AGENTS.md` and always loaded,
  unless a rule opts into a nested `AGENTS.md`.

Adopting it would mean moving the source into `.rulesync/`
and generating `~/.claude` from it too,
and it would still need the shim.

## Gaps that remain

- `claude-stop` can't tell a pause from a finish on Codex,
  and can run its checks while a subagent is working.
- Waiting on a PR's checks holds the turn open instead of waking the session.
- `codex exec` can't commit or land.
- Sandboxed commands run outside the memory cap until phase 7.
- No CI or land state in the status line.
- No plan pages, since Codex has no Artifact tool.
- An `ask` entry has no effect on a command that never leaves the sandbox.
- A path-scoped rule can be missed when a file is only read through the shell.
