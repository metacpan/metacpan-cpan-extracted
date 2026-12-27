# Source revision through translation: DOCUMENT

<!--
Write the report in the author's language.  Add to it at the end of
every phase.  Remove these comments.
-->

## Summary

- Document: PATH (source file)
- Languages and engine: JA, KO, ZH / gpt5 (model and version if known)
- Reviewer: the agent and its model
- The author's criterion: (as the author stated it)
- Commits: start COMMIT, end COMMIT
- Rounds: N
- Result: converged / stopped at the limit / stopped by the author
- In one or two sentences: what changed in the source and why

## Round 1

### Translate

- Command(s):
- Paragraphs translated: N of M
- Commit of the translations:

### Review

| # | Paragraph | Languages | Kind | Problem |
|---|-----------|-----------|------|---------|
| 1 | [12] =head2 ... | JA, ZH | misread | ... |

Kinds: misread (shared by languages / one language), awkward, two
readings, wrong in the source, grammar.

### Select

| # | Decision | Reason |
|---|----------|--------|
| 1 | fix / accept / ask the author | ... |

### Revise

| # | Old | New | Reason | Retranslate |
|---|-----|-----|--------|-------------|
| 1 | ... | ... | ... | forget / keep |

- Commit of the source changes:
- Approved by the author: yes / partly (what was changed)

### Evaluate

| # | Result |
|---|--------|
| 1 | solved / not solved (what remains) / new problem (#N) |

## Round 2

(the same sections)

## Ledger

Every problem from every round, with its current state.  An accepted
problem is not raised again.

| # | Round | Paragraph | Problem | State | Note |
|---|-------|-----------|---------|-------|------|
| 1 | 1 | [12] | ... | fixed / accepted / unresolved / waiting for the author | ... |

## Final products

- Source: PATH at COMMIT
- Translations: FILES at COMMIT
- Paragraphs changed over the cycle: N of M

## Unresolved

- Problems that two rewrites did not solve
- Problems waiting for the author

## What may still be wrong

- Kinds of problems this cycle does not find, and whether they were
  checked: wrong statements (the code behaves otherwise), grammar,
  wording tuned to one engine
- Limits of the tools: untranslated `=item` labels, no document
  context in a first translation
- Anything else the reviewer is not sure about
