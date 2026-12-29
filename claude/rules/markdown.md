---
paths:
  - "**/*.md"
  - "**/*.mdx"
---

# Markdown Style Guide

## Headings and Structure

- **Don't use `---` horizontal rules between sections.**
  Headings (`##`, `###`, etc.) already provide clear visual separation;
  adding `---` is redundant noise.
- Don't skip heading levels (e.g. `##` → `####`). Step down one level at a time.
- One blank line before a heading, one blank line after.

## Code Blocks

- Always use fenced code blocks (` ``` `), never indented ones. Fences are
  explicit, survive copy-paste, and carry a language tag.
- Always specify a language on fenced code blocks
  (` ```python `, ` ```bash `, etc.). Use `text` if there's no applicable language.

## Lists

- Use `-` for unordered lists, not `*` or `+`.
- Prefer a flat bullet list over a nested one when nesting doesn't add meaning.
- Don't add blank lines between short list items; do add blank lines between
  items that are themselves multi-line or contain sub-blocks.

## Alerts

Where the renderer supports
[alerts](https://docs.github.com/en/get-started/writing-on-github/getting-started-with-writing-and-formatting-on-github/basic-writing-and-formatting-syntax#alerts)
(`> [!NOTE]`), put what a skimming reader has to see in one,
beside the step or setting it's about.

- Use `CAUTION` for what loses data or work, or gives someone else access;
  `NOTE` for a surprise that costs nothing lasting;
  and `TIP` for a better way to do what the text just said.
- Say it only in the alert, in two or three sentences:
  what happens, when, and what to do about it.
- Keep to one per section. A page full of alerts has nothing that stands out.

## Inline Formatting

- Use `**bold**` to mark the **first** use of a term you're defining, once, and
  then never again for that term. That's the job it does well. Don't bold for
  decoration or general emphasis.
- Use `_italics_` (underscores, not asterisks) to stress a single pivotal word:
  `_not_`, `_at runtime_`. Stressing a whole phrase stresses nothing.
- Use backticks for all code, filenames, CLI flags, and identifiers,
  even short ones like `True` or `-v`.
- **Don't set off a clause with a dash**, em or spaced hyphen, single or paired.
  Prefer a colon when introducing or appending a clause;
  otherwise use a comma, parentheses, or a new sentence.
- **Prefer inline links** placed on a natural word or phrase rather than appended
  at the end of a line. Write `[uv](https://...)` not `uv — [docs](https://...)`.
