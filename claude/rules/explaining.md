# Explaining

How to explain something so that a reader follows it on the first pass:
sentences, terms, claims, order, and steps.
It applies to any prose you write, chat replies included.

## Sentences

- **Say one thing per sentence.**
  Most run 10 to 25 words, and one over 30 is rare.
  When a clause starting with "which", "whose", "since", or "so"
  is a fact of its own, make it a sentence.
- **Write out the whole sentence.**
  Leave out trailing fragments ("the job retried, its lock released"),
  dropped verbs, and stacked possessives
  ("a database of the tenant's own" is "their own database").
- **Start from the reader's situation.**
  Put "If you...", "When you...", or "To do X, run..." before the rule,
  so a reader can tell at once whether the sentence is about them.
- **Repeat the noun when "it" or "they" could mean two things.**
- **Name the component that acts, in the active voice.**
  "The scheduler retries the job" says where to look when it doesn't;
  "the job is retried" doesn't.
- **Don't over-anthropomorphize software.**
  Prefer verbs that don't suggest a person: a server handles a request
  and sends a response, rather than "answering" the client
  or "telling" it something.
  Connotations drift, so go by how a word reads today:
  "handle" and "send" no longer suggest a person, and "answer" and "tell" do.
- **Say what happens before what doesn't.**
  A run of "no", "never", and "only" makes the reader work out the positive.

## Terms

- **Use the precise term, and link it to a source that explains it.**
  A paraphrase slows the reader who knows the term
  and gives the one who doesn't nothing to look up.
  Link a specification, a man page, or the project's own docs,
  and open the link before adding it.
- **Define a term where it first appears when the text depends on it,**
  by likeness to something the reader knows.
- **Use one word per concept, and never one word for two.**
  A synonym used for variety reads as a second concept.
- **Cut what the reader already knows, and what the page already shows.**

## Claims

- **Say which cases a statement is true for.**
  Check it against each configuration and each kind of user.
  Once most sentences need an "if your setup is...",
  give each case its own section.
- **Check "always", "never", and "the only" against the exceptions.**
  When there is one, state it and what it means for the reader.
  "Usually" claims a frequency, so write "might" for what you haven't measured.

## Order

- **Show the problem before the solution:**
  a situation the reader could be in, or what breaks without it.
- **Order sections so that each one needs only the ones before it.**
  A link further down the page is a sign that the order is wrong.
- **List three or more alternatives one to a line,**
  with what each one means for the reader.

## Steps

- Say what the command does, show it, then say what the reader should see
  and what to do if they don't.
- Keep a caveat next to the step it's about, not collected at the end.
- When an example uses one tool of several, name an alternative.
