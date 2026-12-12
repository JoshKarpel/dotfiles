# Bash or Python for a `bin/` Script

A script in `bin/` is either bash or a Python script run by `uv`
(the PEP 723 shebang the root `CLAUDE.md` describes).
Choose by what the script does with data, not by how short it starts out.

## Bash Is for Glue

Bash fits a script that runs commands and passes their results along
without examining them closely: a wrapper that forwards its arguments,
a hook that checks one condition and exits,
a sequence of git commands whose outputs are exit codes or single lines.
Startup cost rarely decides it:
on a dev VM, `bash -c :` starts in a few milliseconds
and a `uv run --script` in roughly thirty to forty,
which a hook on every Bash call (`claude-rm-scope-check`) or a status line refresh
absorbs.
It decides only where a script multiplies that cost by wrapping everything else,
as `claude-shell` does by running every Bash command and every hook,
which keeps it bash.

## Python Is for Logic

Write Python from the start, or move to it, once a script does any of these:

- **Reads structured data in more than one place.**
  One `jq` lookup is glue;
  several `jq` calls over the same document re-parse it each time
  and pass the result through strings.
  Python parses it once, into a dataclass.
- **Edits text that holds newlines or carriage returns.**
  `$(...)` strips trailing newlines, a here-string adds one, and `awk`
  splits on records: each step changes the text a little,
  and the script's behaviour comes to rest on those changes.
  A PR body, a draft, or a log is a Python string.
- **Pipes a large value into a reader that exits early.**
  `grep -q`, `head`, and an `awk` with `exit` stop reading at their answer,
  the writer feeding them dies of SIGPIPE,
  and under `pipefail` a found match reads as a failure.
  It shows up only once the input outgrows the pipe's buffer,
  so tests on small fixtures pass.
- **Needs fakes to test.**
  A script that drives a CLI over time is tested by passing it a fake runner
  and a fake clock (`claude-wait-checks`), which bash can't do without stubs on
  `PATH` and real waiting.
- **Must run under macOS's bash 3.2,** which lacks associative arrays,
  `mapfile`, and `${var,,}`.
  A script that has to avoid them is easier to write in Python.

Any one of these on a growing script is the signal to move it,
and earlier is cheaper, since a port costs about as much as the script is long.

## Moving a Script to Python

- **Keep its interface byte for byte.**
  Other scripts parse output like `git land --state`'s `key=value` lines,
  so a port keeps its arguments, exit codes, and parsed output unchanged.
  `argparse` accepts any unambiguous abbreviation of a flag unless the parser
  sets `allow_abbrev=False`, which widens what a bash `case` accepted
  and lets a shortened flag past a permission rule matching the full spelling.
  Grep `bin/` for the script's name before starting.
- **Carry the self-tests over first, case for case.**
  They are the contract the port is checked against:
  port each case with its name and assertion, then make the port pass them,
  rather than writing a fresh suite that tests what the new code happens to do.
- **Split a pure core from the shell.**
  Parsing and text transforms become functions tested directly,
  and the end-to-end cases stay for the wiring.
- **Prove the ported tests can fail,** by breaking one mechanism
  and watching the cases that name it fail.

`claude-wait-checks` and `git-land` are the exemplars of a ported script.
