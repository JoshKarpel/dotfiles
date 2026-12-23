# Durable Docs

Guidance for the *prose* in durable docs: READMEs, API references, guides,
design and philosophy docs, reports, issue and PR text, and docstrings.
It applies wherever that prose lives, docstrings in source files included,
since a docstring documents an interface for the people who use it.

## Tense and Voice

Reference docs (READMEs, API references, guides)
describe the present state of the code as if it always was.
Don't narrate the process that produced it: no "recently",
"now refactored to", "carried over from the last checkpoint",
or "deferred for now", and in code comments no `# Now handles the empty case`,
`# Switched to the async client`, or `# As requested`.
That scaffolding addresses whoever reads today's diff, and rots
as the code moves on: history belongs in commit messages and PR descriptions,
and the current task and the PR go nowhere in the file.
Write section and issue titles in the imperative ("Add X", "Fix Y"),
not as status reports.

Explicitly historical or discussion-oriented docs are the opposite case:
a changelog, a design retrospective,
or a migration note exists to record what changed, when, and why,
so narrating history there is the point.
Judge by the document's job, not a blanket ban on the past tense.
When narrating that history,
frame it around systems rather than people (see the blameless rule).

A decision record (an ADR) isn't one of them.
It states the decision in force, why it was made,
and the options it was chosen over, with what each would have cost.
When the decision changes, rewrite the record as if it had always said so,
and keep the replaced choice among the rejected options, with why it went.
A record kept as "superseded" still turns up in a search and reads as true;
git holds the old text.

## Give Each Document One Question

A document answers one question, and a fact goes in the document
whose question it answers:
how it works now, why it's that way, what's planned, or what was measured.
Mixing them leaves a reader unable to tell what's built from what's intended,
and the parts go stale at different rates.

- **A reference page stands on its own.**
  Readers arrive at any page for one answer, and leave.
  Link another page where the text mentions its subject,
  but don't refer to what the reader did there,
  and don't close with where to go next.
- **Describe unbuilt features in one place.**
  Another page links there only when the plan would change
  what its reader decides.
- **Describe a setting in a fixed order:**
  what it is, what it takes, what happens if it's omitted,
  then anything surprising.

## Updating Existing Text

Replace obsolete text with accurate text rather
than keeping it and adding a correction,
so the final document reads as if it were written correctly from the beginning.

The failure mode is
[accretive editing](https://justindfuller.com/programming/accretive-editing):
after the `foo` backend is replaced with `bar`, "authenticates
with `foo`" becomes "authenticates with `bar` but no longer supports `foo`",
when it should become "authenticates with `bar`".
The test is whether a reader
who never saw the old version would notice anything missing.
If a sentence only makes sense as a diff against text the reader can't see,
delete the obsolete half.

The same holds for a report written in passes (draft, go get more data, revise):
it presents the current state of your knowledge,
not the archaeology of how you assembled it.
"Initially the data suggested X,
but after more samples we found Y" should be "the data shows Y",
and "after further investigation" or "upon revisiting" narrates a journey
whose reader wants the destination.
Where the process itself is the point (a methodology section, a research log,
a retrospective), narrating it is correct.

When the change itself is worth communicating, it belongs in a changelog,
a release announcement, or a prominent callout,
not scattered through the prose as parentheticals and corrections.

## Settle Decisions in the Text

A comment thread or PR review that settles a question hasn't recorded it:
the thread vanishes once resolved.
Write the decision and its rationale into the document or code it was about,
then resolve the thread.
Once a question is decided,
rewrite the exploratory language around it ("we could investigate",
"one option is") into a statement of what was chosen.

## Volatile Metrics

Don't bake counts that change into durable docs: a test or file count,
a coverage percentage, or the size of a list the document is still growing.
State the property instead ("tests pass", "a set of open questions").

## Don't Enumerate the Discoverable

Don't restate what a reader could recover from the source:
the recipes `just --list` prints, the scripts in `package.json`,
the entries in a config file, the contents of a `bin/` directory.
Link the command or the file instead.
A hand-maintained copy drifts the moment someone adds an entry,
and nothing fails when it does.
Worse is a **paragraph of behavior per item** (what each hook matches,
what each flag does): an untestable prose reimplementation,
rotting silently while the code stays correct.

The test is whether one command
or one named file would tell the reader the same thing.
What survives it is what no single source states:

- Constraints invisible from any one file (a hook can't call the shell functions
  the repo defines, because it runs in a non-interactive subprocess).
- Rationale for a design that otherwise looks arbitrary (why one check runs
  in sequence rather than as a parallel group).
- Interactions between artifacts, where neither alone tells the story
  (a deny list stays thin _because_ another component does the reasoning).
- A pointer to an exemplar worth copying, rather than a description of it.

Where the toolchain can generate the list at build time (a docs-site plugin
or hook, an autodoc extension, a preprocessor),
derive it from the source and render it.
