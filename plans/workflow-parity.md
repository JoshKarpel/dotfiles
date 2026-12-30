# Workflow Parity for Codex and pi

Artifact: https://claude.ai/code/artifact/d4431357-c7c1-4e11-a65c-5e363f1b72e8

This plan makes a session in Codex or pi work the way a Claude Code session does here:
it starts with the same instructions, checks its own work, commits it,
lands it with `git land`, and reports.
It covers that workflow and nothing else.
Everything about Claude Code that the workflow doesn't use is out of scope,
and the [optional extras](#optional-extras) list the pieces most likely to be missed.

Versions: Claude Code 2.1.358, Codex CLI 0.166.0, and pi 1.5.0.
Claims marked _ran_ come from driving the installed binary against a mock model server,
in a throwaway home directory and a linked git worktree.
Those marked _source_ or _docs_ come from reading
[Codex at that tag](https://github.com/openai/codex/tree/6ff1e1ca3b30fc8b914720681fcf5fe62e95f856)
or [pi's docs](https://github.com/earendil-works/pi/tree/f9a26365568127461c47a07a37dcb42c140a3ac5/packages/coding-agent/docs)
at its tag.
No probe used a real model, a real GitHub push, or a real `git land`.

## The question

The three harnesses differ in almost every feature they have.
Can one workflow run on all of them without a meta-harness to maintain in between?

Yes, because the workflow isn't in the harness.
It's in scripts that take a turn's ID and its last message,
and print either nothing or what the model should do next.
Each harness needs one small adapter that calls those scripts at the right moments.
With throwaway adapters, the unmodified scripts took both Codex and pi from an edit
through the finishing pass, the commit, and the report (_ran_).

## The workflow

```mermaid
flowchart LR
  S["Session starts<br/>claude-git-status"] --> P["Prompt<br/>claude-prompt-snapshot"]
  P --> W["Model works<br/>guards on each command"]
  W --> Q["Turn tries to stop<br/>claude-stop"]
  Q -->|"next step: finishing pass,<br/>commit, land, or report"| W
  Q -->|nothing left| D["Done"]
  W -.->|after git land| C["claude-wait-checks"]
  C -.->|result| W
```

An adapter has six jobs:

| Job | Script | Codex | pi |
|---|---|---|---|
| Start a session knowing how the branch lands | `claude-git-status` | `SessionStart` hook | `before_agent_start` (_ran_) |
| Record the tree when a prompt arrives | `claude-prompt-snapshot` | `UserPromptSubmit` hook, through the shim (_ran_) | `before_agent_start` (_ran_) |
| Ask for the next step when a turn stops | `claude-stop` | `Stop` hook, through the shim (_ran_) | `agent_before_settle` (_ran_) |
| Refuse a command | The `PreToolUse` guards | `PreToolUse` hook (_ran_) | `tool_call` (_ran_) |
| Ask Josh about `git land --workflows` | None | A `prompt` rule (_ran_) | `ctx.ui.confirm` (_ran_) |
| Wait for a PR's checks | `claude-wait-checks` | In the foreground | In the background, waking the session (_ran_ with a stand-in command) |

## Shared by both

### Instructions

`bin/link-agents`, called from `install.sh` beside `link-claude`,
joins `claude/CLAUDE.md` and the path-less rules into one file.
It writes that file to `~/.codex/AGENTS.override.md` and `~/.pi/agent/AGENTS.md`,
for whichever of the two is installed.
The bundle is about 111 KB, and both harnesses load it whole (_ran_).

- Codex reads the override _instead of_ `~/.codex/AGENTS.md`,
  which is exe.dev's file on a VM, so the Codex bundle ends with that file's text.
- pi reads a repo's `CLAUDE.md` by itself (_ran_).
  Codex needs `project_doc_fallback_filenames = ["CLAUDE.md"]` (_ran_),
  and `project_doc_max_bytes` above its 32 KiB default for the larger ones.
- Neither harness loads path-scoped rules.
  The bundle ends with an index of them, one line each with the rule's path and globs,
  and an instruction to read a matching rule before editing a file,
  and to look in the repo's `.claude/rules/` too.
  How reliably a model follows that is untested.

The bundle costs both harnesses the same context it costs Claude,
so [trimming the always-on guidance](trim-always-on-guidance.md) helps all three.

### Skills

`link-agents` links each skill into `~/.agents/skills`, which both harnesses read (_ran_).
It skips a short list of skills about Claude Code itself:
`harvest-sessions`, `hook-creator`, `plan-page`, `review-claude-config`,
and `skill-creator`.

### Publishing guard

Claude's `deny` list is what stops `git push`, `gh pr create`, and the like,
and neither harness reads it.
A new guard script, `claude-publish-check`, refuses them with exit 2 on both.
It covers the entries of that list that publish:
`git push`, `git yeet`, `gh release create`,
and `gh pr` with `create`, `edit`, `merge`, or `review`.

Codex could forbid these in its own rules file, but a prefix rule is too literal.
A rule forbidding `git push` let `X=1 git push` and `git -C . push` through (_ran_).
The guard is against honest mistakes, like the ones Claude has,
and not against a model set on publishing.

### Wording

Two scripts say something that is only true on Claude,
so they read an `AGENT_HARNESS` variable that each adapter sets:

- `claude-git-status` describes `claude-wait-checks` as a background task.
  Codex gets the foreground version, and pi is told the adapter does the waiting.
- `claude-stop-plan-artifact` asks for an Artifact publish.
  It exits silently off Claude.

## pi's adapter

One TypeScript extension, `pi/extensions/workflow.ts`,
linked into `~/.pi/agent/extensions/`.
It's native pi code that knows this one workflow,
and doesn't emulate Claude's hook system.
The prototype was about 50 lines.

- **At the start of a prompt**, it makes up a turn ID and runs `claude-prompt-snapshot`.
  On the first prompt, and the first one after a compaction,
  it also adds the output of `claude-git-status`.
- **Before each `bash` call**, it runs the guards,
  and blocks on exit 2 or a `deny` decision, passing the guard's message to the model.
  It asks Josh about `git land --workflows` with a dialog,
  and refuses it when there's no UI to ask in, as under `pi -p`.
- **Before the session settles**, it runs `claude-stop`.
  If the script asks for something, the extension adds the text and continues.
  pi would let this loop forever, so the extension passes `stop_hook_active`,
  and stops continuing after a fixed number of rounds.
- **After a successful `git land`**, it starts `claude-wait-checks` itself.
  When the command exits, the extension sends its output as a message,
  which wakes the idle session.
  This needs a session that's still open, so it doesn't work under `pi -p`.

A `tool_call` handler that throws blocks the tool (_docs_),
so a bug in the extension can block every `bash` call.
`pi --no-extensions` starts a session without it.

pi has no sandbox and never asks before running a command.
A command no guard refuses runs without review,
where Claude's auto mode would have checked it.

## Codex's adapter

Three small files under `codex/`, plus a few keys in `config.toml`.

### Hooks and the shim

`codex/hooks.json`, linked to `~/.codex/hooks.json`,
registers the scripts from the table above.
It's written by hand, since it holds a handful of entries that rarely change.

`Stop` needs translating.
Codex rejects a hook's whole output if it contains a field Codex doesn't know
([source](https://github.com/openai/codex/blob/6ff1e1ca3b30fc8b914720681fcf5fe62e95f856/codex-rs/hooks/src/schema.rs#L452-L466)),
so the JSON `claude-stop` prints marks the hook failed,
and the turn ends with nothing checked or committed (_ran_).
A shim, `bin/codex-hook <script>`, does three things:

- It copies Codex's `turn_id` to `prompt_id`.
  The ID stays the same across every stop within a turn (_ran_).
- It turns `additionalContext` on `Stop` into `decision: "block"` with a `reason` (_ran_).
- It drops an `allow` decision on `PreToolUse`, which Codex reports as a failed hook (_ran_).
  `claude-gh-api-check` needs this: it approves reads and refuses writes,
  and a write through `gh api` can open or merge a PR.

The guards that exit 2 need no shim.
`claude-awk-check` and `claude-git-other-repo-check` are left out,
since all they do is approve reads that Claude would have asked about.

Codex skips a hook until Josh trusts it through `/hooks`,
and asks again when its registration changes, though not when the script does.

### Rules

[Codex's own rules](https://github.com/openai/codex/blob/6ff1e1ca3b30fc8b914720681fcf5fe62e95f856/codex-rs/execpolicy/README.md)
decide what runs outside its sandbox.
`codex/rules/workflow.rules`, linked into `~/.codex/rules/`, holds the workflow's commands:

```starlark
prefix_rule(pattern=["git", ["add", "commit", "land"]], decision="allow")
prefix_rule(pattern=["git", "land", "--workflows"], decision="prompt")
prefix_rule(pattern=["claude-wait-checks"], decision="allow")
```

An `allow` rule runs the command outside the sandbox without asking,
and the strictest matching rule wins.
With rules like these, `git commit` wrote to a linked worktree's git directory,
a stand-in for `git land` ran, and `git land --workflows` was put to the user (_ran_).

This works under `codex exec` too, which can't ask anyone anything:
it committed and ran the stand-in `git land`,
and refused `git land --workflows` (_ran_).
So an unattended Codex run can finish the workflow.

### Settings

`link-agents` sets these keys in `~/.codex/config.toml` and leaves the rest alone,
since Codex writes to that file itself:

- The two `project_doc_*` keys above.
- `features.daemon_auto_start = false`.
  Codex otherwise runs every session in one background server (_source_),
  and hooks take their environment
  [from that process](https://github.com/openai/codex/blob/6ff1e1ca3b30fc8b914720681fcf5fe62e95f856/codex-rs/hooks/src/registry.rs#L83)
  rather than from the pane the session is in.
- `analytics.enabled` and `feedback.enabled`, both `false`.
- `~/.local/state/git-land` as an extra writable root, where the PR draft is written.
  It's read-only in the sandbox otherwise (_ran_).

## What stays different

| | Claude Code | Codex | pi |
|---|---|---|---|
| Waiting on a PR's checks | Wakes the session | Holds the turn open. I found nothing in the source that starts a turn when a background command exits | Wakes the session |
| A stop while a subagent is still editing | The checks wait | `claude-stop` isn't told about the subagent, so the checks can run early | Nothing to wait for unless a subagent extension is added |
| An unlisted command | Auto mode reviews it | The sandbox contains it, or it runs ([open question 1](#open-questions)) | It runs |
| Rules for a file type | Load when the file is read | The model reads them from the index | The same as Codex |

One gap is shared.
`claude-stop` calls `claude -p` to tell whether a reply ends on a question.
Where Claude Code isn't logged in, that call fails,
the reply counts as a statement, and the checks run over the question.

## Keeping it working

Each adapter depends on an interface its vendor can change.
Codex calls its rules commands a preview,
and pi 1.5.0 has a breaking change to how tool arguments are validated.
So each adapter has a self-test that replays the stop sequence
against a mock model server, using the installed binary.
It asserts what the workflow is for: a commit exists, `git push` was refused,
and `git land --workflows` was asked about.
An upgrade that breaks an adapter then fails a check
rather than silently skipping the commit.

The adapters are two separate things on purpose.
If one harness turns out not to be worth it, its directory and self-test are deleted
and nothing else changes.

## Phases

Each phase is useful by itself, and stopping after any of them leaves nothing half-built.

1. **Shared content.**
   `link-agents`, the bundle with its rule index, and the skill links.
   Check: each harness's first request contains the last rule, the repo's `CLAUDE.md`,
   and the skill list.
2. **pi's adapter.**
   `workflow.ts`, `claude-publish-check`, the `AGENT_HARNESS` wording, and the self-test.
   Check: one real branch goes from an edit to a draft PR,
   and the session wakes when its checks finish.
3. **Codex's adapter.**
   The shim, `hooks.json`, `workflow.rules`, the settings, and the self-test.
   Check: the same real branch test, once in the terminal UI and once with `codex exec`.
   It needs a Codex login (`codex login`), which is Josh's to do.

## Decisions

1. **The goal is workflow parity, not harness parity.**
   Matching every Claude feature on Codex took a generated hook table,
   a permission matcher, and an emulation of lazy rule loading,
   and still left gaps such as the status line.
   All of it would need maintaining against three moving products.
   Sharing only the instructions and skills costs the least,
   but the session then doesn't check, commit, or land its work,
   which is the part worth having.
2. **`claude/` and the `claude-*` scripts stay the source.**
   The cost is a directory and scripts named for one harness serving three.
   Renaming them touches every reference and changes no behavior.
3. **Each adapter is native to its harness.**
   pi gets TypeScript and Codex gets hooks and rules in its own formats.
   The cost is that the short list of guards is written down in three places.
   A shared hook table with an interpreter per harness would list them once,
   and would be the meta-harness this plan avoids.
4. **pi comes before Codex.**
   pi's adapter is one file, wakes on finished checks as Claude does,
   and has no sandbox to work around.
   The cost is that pi's extension API is the less settled of the two.
5. **Skills go in `~/.agents/skills`,** the directory both harnesses read.
   A directory per harness would let their skills differ, which nothing needs yet.
6. **Built here rather than with [rulesync](https://github.com/dyoshikawa/rulesync).**
   Of the config-syncing tools I looked at,
   it's the only one that claims hooks for all three harnesses.
   In its v41.0.0 source, the pi hooks run each command with no input
   and the Codex hooks pass output through unchanged,
   so neither would run `claude-stop`.

## Open questions

1. **Should Codex keep its sandbox?**
   Approvals don't depend on it: with the sandbox off,
   `git land --workflows` was still asked about (_ran_).

   - **On** contains commands nobody listed.
     It's also a second line behind the publishing guard, since the network is off.
     The cost is friction.
     A commit runs outside the sandbox only when every part of the command
     matches a rule, so `cd x && git commit`, a heredoc message, and `$(...)`
     all failed on a read-only `.git` (_ran_).
     Downloading a dependency and most `gh` calls need an approval or a rule.
   - **Off** makes those work, and matches pi and Claude Code, which have no sandbox here.
     The cost is that an unlisted command runs with no review at all,
     where Claude's auto mode would check it.

   I recommend off for interactive sessions on a dev box, and on for `codex exec`.
   The phases don't depend on the answer.
2. **Which installer owns the two binaries?**
   Both come from the exe.dev image today, so their versions change when a VM is rebuilt,
   and two boxes can disagree about the interface an adapter targets.
   mise has both in its registry.
   Using it means one locked version everywhere and an upgrade that runs the self-tests,
   at the cost of shadowing the image's copies.
   I recommend mise, from phase 2.

## Optional extras

None of these is needed for the workflow.
Each can be added later without changing it:

- Tab status and sounds.
- Redacting secrets from tool output.
  A prototype worked on Codex by replacing the whole result (_ran_).
- Loading path-scoped rules when a matching file comes up, if the index isn't enough.
- The memory cap on commands.
  pi's `shellPath` setting could run commands through `claude-shell` (_docs_).
  On Codex a hook can wrap each command, but only with the sandbox off (_ran_).
  Without the cap, a runaway command can take the whole VM down.
- Status line contents, output styles, and plan pages.
