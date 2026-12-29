---
paths:
  - "**/.claude/settings*.json"
  - "claude/settings*.json"
---

# Claude Code Permission Rules

How `permissions` rules in a Claude Code settings file match,
and how to judge whether a command is safe to allow.
The [permissions doc](https://code.claude.com/docs/en/permissions) is
the reference; check a rule's shape against it rather than recalling it.

## How a Bash Rule Matches

- **Put the `*` after the subcommand.**
  Everything before the first `*` is matched as written,
  so `Bash(aws ec2 describe-*)` limits the command to that verb.
  A `*` mid-pattern matches anything in its place:
  `Bash(aws * describe-*)` allows `aws s3 rm s3://b/ describe-x`.
- **The space before a trailing `*` is part of the rule.**
  `Bash(ls *)` matches `ls` and `ls -la` but not `lsof`;
  `Bash(ls*)` matches `lsof` too.
  Drop the space only to cover longer names on purpose
  (`aws configure list*` for `list-profiles`).
- **Runners execute whatever follows them, and aren't stripped.**
  `uv run`, `mise exec`, `npx`, `direnv exec`, and `docker exec`
  run their arguments as a command,
  so `Bash(uv run *)` allows every command,
  and `uv run git push` gets past a `Bash(git push*)` deny.
  Name the inner command: `Bash(uv run pytest *)`.
  The wrappers that _are_ stripped before matching are
  `timeout`, `time`, `nice`, `nohup`, `stdbuf`, `command`, and `builtin`.
- **A leading environment assignment hides a command from allow rules only.**
  An allow rule matches past a few known-safe variables,
  while a deny or ask rule matches past any assignment.
- **A deny rule matches the command text, not the program.**
  `/usr/bin/curl`, `sh -c '…'`, and `git -C . push` all get past
  a deny written for the usual spelling,
  so a deny guards against the usual invocation and nothing more.
  A Read deny also covers the file commands Claude Code recognizes (`cat`, `head`),
  but not a reader that doesn't name the file (`grep -r` from the parent directory)
  or a script that opens it.
  Enforcement that has to hold belongs in the sandbox or a `PreToolUse` hook.
- **Precedence is deny, then ask, then allow.**
  An ask rule carves a prompt out of a broad allow:
  `Bash(aws ec2 describe-*)` allowed,
  with `Bash(aws ec2 describe-instance-attribute *)` asking,
  since that one returns instance user data.

## Judging Whether a Command Is Safe to Allow

In auto mode an allow rule skips the classifier,
so the bar is whether the command is safe with no review at all,
including when a prompt injection is steering.

- **A read can return a credential or a secret into the transcript.**
  Verb prefixes like `get-*` and `list-*` reach operations such as
  `sts get-session-token`, `ecr get-login-password`,
  `secretsmanager get-secret-value`, and `s3 presign`,
  and `lambda list-functions` returns each function's environment variables.
  Expand a prefix against the tool's own list of operations
  (botocore's service models for the AWS CLI) before allowing it.
  The `claude-redact-secrets` hook doesn't make such a read safe to allow:
  a command that exits non-zero (`…; false`) skips it,
  and one that extracts a bare value (`-o jsonpath=`) gives it no field to recognize.
- **Check the flags that turn a reader into a runner or a writer.**
  `tar -t` runs commands through `--checkpoint-action=exec=`,
  and `aws … --endpoint-url` sends signed requests to any host.
  `kubectl --server` (or `-s`, also bundled as `-As`) sends the kubeconfig's bearer token to any host,
  and `--proxy-url` with `--insecure-skip-tls-verify` hands it to the proxy,
  `--kubeconfig` and `--kuberc` name a file whose exec plugin runs any command,
  `--profile-output` overwrites any file,
  `kubectl get -f` reads a Secret from the cluster without the command naming one,
  and `kubectl config view --flatten` prints the credentials plain `view` redacts.
  `argocd --server` keeps the current context's token for the new host,
  `--config` takes the host from a file while `ARGOCD_AUTH_TOKEN` still supplies the token,
  and `argocd app diff --local` renders on this machine with kustomize build options
  the server's settings supply, which can enable exec plugins.
  Deny a flag like that, or narrow the allow so it can't appear.
  Ask instead where the pattern also matches legitimate commands:
  `Bash(kubectl * -s*)` matches `kubectl exec pod -- curl -s …` too,
  and a deny there can't be approved.
- **Check the sibling subcommands under the prefix.**
  `pre-commit *` includes `try-repo`, which runs hooks from any repository,
  and `autoupdate`, which takes the newest tags with no cooldown.
  `terraform plan` runs `external` data sources,
  and `terraform output -json` prints sensitive values.

## Testing a Rule

A session loads settings from its own settings files,
so an edit to a copy it doesn't read (a worktree of the dotfiles
that `~/.claude/settings.json` doesn't link to) never reaches it,
and a rule that doesn't fire there proves nothing.
Don't probe with `claude -p --settings <file>`:
the auto-mode classifier denies spawning a session with custom permissions.
Check the rule's shape against the doc,
then confirm the behavior from a fresh session once the edit reaches the loaded file.
