---
name: xlate
description: Use when translating documents (Perl POD, Markdown, text) with greple -Mxlate or the xlate command, when retranslating after the source was edited, or when improving a source document by reading its machine translations - finding passages that translators misread in several languages, rewriting the source so that it translates without misunderstanding, retranslating only the changed paragraphs with or without the previous wording, and keeping a report of each round.
---

# xlate — translate documents and improve the source through them

App::Greple::xlate translates the parts of a document that greple
matches, through an LLM (`terra`, `gpt5`, `gpt6`, via the `llm`
command) or DeepL.  What it adds to an agent that can translate by
itself:

- **A cache per document and language**: translations are kept in
  `FILE.xlate-ENGINE-LANG.json`, a list of [source, translation] pairs
  in document order.  Running again costs nothing for unchanged
  paragraphs; only changed ones go to the API
- **Context-aware retranslation**: a changed paragraph is sent with
  the neighboring translations and its previous version, so the new
  translation keeps the established wording
- **Reproducible output** that a Makefile builds for many languages
  and that is committed with the source
- **A second model**: the translator is not the agent, so the agent
  can review the translations with independent eyes

## When to use

- Translating a document, or a module's POD, into other languages
- Retranslating after the source was edited, and checking what the
  edit changed in each translation
- **Improving the source through its translations** (the cycle below):
  read the translations in several languages, find where they misread
  the source, rewrite those passages, translate again, and repeat
  until nothing worth fixing is left

## Prerequisites

```sh
cpanm -n App::Greple::xlate                     # CPAN
brew install tecolicom/tap/app-greple-xlate     # Homebrew
```

Check with `xlate --version` (`greple -Mxlate --version` prints the
version of greple instead).  The `terra` engine needs a version later
than 2.03.  The `terra`, `gpt5` and `gpt6` engines run the `llm`
command with an OpenAI key; DeepL needs `DEEPL_AUTH_KEY`.  **Every
translation that misses the cache is a paid API call: ask the user
before running one**, and use `--xlate-dryrun` first to see what would
be sent.

The scripts of this skill are in `scripts/` next to this file.  Run
them with `perl` (an installed copy may not be executable).  They need
only Perl with JSON::PP (core since 5.14).

## How a project builds its translations

Look before running anything: the project decides the options.

- **A `docs/Makefile` that runs `greple -Mxlate`** (Perl modules by
  this author): `make -C docs` translates the POD into every language
  listed in it and writes `docs/src/MODULE.ENGINE-LANG.pod`, Markdown
  and `README.ENGINE-LANG.md`.  The caches are
  `docs/src/MODULE.pod.xlate-ENGINE-LANG.json`.  Read the Makefile for
  the exact greple options (`--match-podtext`, the excluded sections,
  `CONTEXT.md`, `PATTERN_MASK`)
- **`xlate -M`** runs the generic Makefile `XLATE.mk` from the
  distribution: `xlate -M -t 'JA KO' -e gpt5 file.md` writes
  `file.gpt5-JA.xtxt` and `file.gpt5-JA.cm` for each language
  (`xlate -M -n ...` shows the commands without running them).  Make
  variables such as `XLATE_REVIEW=1` go after the file name or into
  the environment
- **Directly**, for one file and one language (below)

**Give the engine that the existing caches name.**  Each engine has its
own cache, so another engine translates the whole document again, paid.
`xlate` and `xlate -M` default to `terra` after 2.03 (`gpt5` up to
2.03): when the cache is `FILE.xlate-gpt5-JA.json`, give `-e gpt5`, or
`XLATE_ENGINE=gpt5` in a Makefile.  Changing the engine of a project is
the author's decision.


```sh
greple -Mxlate --xlate --xlate-cache=yes --xlate-engine=gpt5 --xlate-to JA \
    --match-podtext --xlate-format=none --all --need=0 \
    --exclude '^=head\d[ ]+(?i:VERSION|AUTHOR|LICENSE)\b(?s:.*?)(?=^=|\z)' \
    src/MODULE.pod > src/MODULE.gpt5-JA.pod
```

- `--match-podtext` selects POD paragraphs that start with a word
  character, so `=head` and `=item` lines stay in the original
- `--xlate-cache=yes` keeps the cache file even when it does not
  exist yet (the default `auto` uses it only if it exists)

## Recipes (all verified)

### See what would be sent, without calling the API

```sh
greple -Mxlate ... --xlate-dryrun src/MODULE.pod > /dev/null
```

The progress output on STDERR shows each request, and for a changed
paragraph a line like `3 reference pair(s), 1 previous pair(s)`:
reference pairs are the neighboring translations, the previous pair is
the old version of the paragraph and its translation.  The cache is
not changed.

### Retranslate keeping the previous wording (the default)

After editing the source, run the usual command (or `make -C docs`).
Only the changed paragraphs are translated, with their previous
version as context, so the translation changes only where the source
did.  Add `--xlate-review` (or `XLATE_REVIEW=1` for `xlate -M`) to
see, on STDERR, the changed span of the source and of the translation:

```
[xlate.pm] Review:
  source @149: "is derived from the command called B<teip>" -> "comes from the B<teip> command"
  target @84: "と呼ばれる" -> ""
```

Use this for corrections that should not disturb the translation:
grammar, a typo, a changed option name.

### Retranslate from scratch: forget the previous version

When a passage was rewritten **because the translation misread it**,
keeping the previous wording defeats the purpose: the old misreading
tends to survive.  Remove the old entry from the caches before
translating:

```sh
S=path/to/this/skill/scripts
perl $S/xlate-forget -n 'idea is derived from' docs/src/*.xlate-*.json   # check
perl $S/xlate-forget    'idea is derived from' docs/src/*.xlate-*.json
greple -Mxlate ... --xlate-dryrun src/MODULE.pod > /dev/null            # 0 previous pair(s)
make -C docs
```

- **Not translated since the edit**: take the pattern from the *old*
  source text, as above.  The old entry is still in the cache
- **Already translated** (someone ran `make` after the edit): the run
  removed the old entry and stored a translation that kept the old
  wording.  Take the pattern from the *current* text instead: the
  paragraph is then translated again, and with the old entry gone it
  gets no previous version either
- The neighboring translations are still sent, so terminology stays
  consistent with the rest of the document
- `xlate-forget` exits with 1 when nothing matched
- `--xlate-cache=never` translates the whole document without reading
  or writing any cache: use it to see how a first translation of the
  current source reads, without touching the caches

Verified on one paragraph: the default run changed only
「と呼ばれるコマンド」→「コマンド」 and kept 「アイデアは」; after
`xlate-forget` the paragraph was translated anew (「この発想は」).

### Read the source with its translations

```sh
perl $S/xlate-pairs docs/src/MODULE.pod.xlate-gpt5-{JA,KO,ZH}.json
perl $S/xlate-pairs --changed HEAD~1 docs/src/MODULE.pod.xlate-gpt5-{JA,KO,ZH}.json
```

Each paragraph is printed with its number in document order, the
source (`SRC:`) and one line per cache (`gpt5-JA:` ...).  `--changed
REV` prints only the paragraphs whose source is not in the first
cache as of git revision REV: the ones translated since then.  The
count goes to STDERR.

## The source revision cycle

A translation shows how the source can be read.  Where several
translators misread a sentence the same way, the sentence is the
problem, not the translators.  One round:

1. **Translate** every language (after the first round, only the
   changed paragraphs are translated)
2. **Review**: read the source with the translations (`xlate-pairs`;
   after the first round `--changed` and the paragraphs around them)
   and list the problems
3. **Select** what to fix in the source
4. **Revise** the source, then read the revised sentences as English
   (or whatever the source language is)
5. **Evaluate** the new translations: is each problem gone, is there a
   new one?  Stop or go back to 2

Two or three rounds are usual.  In the cycle this skill was derived
from (the POD of App::Greple::tee, JA/KO/ZH by gpt5): 22 passages
rewritten in round 1 (and 23 English fixes found on rereading), 2 in
round 2, none in round 3.

### Weigh the problems

| Found | Means | Action |
|---|---|---|
| Several languages misread it the same way | the source is ambiguous or wrong | fix |
| One language misreads it | the source may allow two readings | fix if it does |
| One language reads it awkwardly | usually a choice of words in that language | leave |

Also check the text that a program prints or accepts, such as an error
message quoted in the prose: a translated message cannot be matched
with the real output.  Marking it as code (`C<...>`, backquotes) tells
the translator that it is literal.

Then look for what translation does not show: a statement that is
wrong (the code does something else), and grammar.  Check these once,
apart from the cycle.

### The author decides

The source is the author's text.  Ask for their criterion at the
start; a common one is: **tolerate some awkwardness as long as the
meaning comes across without misunderstanding, and never make the
source unnatural to fix a translation**.  Show the proposed rewrites
(old and new, with the reason) and let the author approve them before
retranslating.  Stopping is also their call.

### Choose how to retranslate, paragraph by paragraph

- Rewritten because a translation misread it → **forget** the old
  entry first (`xlate-forget`)
- Corrected for grammar or spelling → **keep** the previous wording
  (the default)

Write the choice and the reason into the report.

### Evaluate by the problem, not by the wording

Translations vary a little on every run.  A changed translation is not
an improvement by itself: check whether the problem listed for the
paragraph is gone.  `--xlate-review` or `xlate-pairs --changed` keeps
this to the paragraphs that changed.

### Stop

- No problem worth fixing is left (a misreading shared by languages,
  or a misreading in one language)
- A paragraph rewritten twice still fails: stop there and ask the
  author, instead of going back and forth
- Agree on a limit, about three rounds

### What breaks the cycle

- **Raising the same point again**: record what the author accepted,
  per paragraph, in the report, and do not raise it in the next round
- **Fitting one model**: a source tuned to one engine's habits may
  read worse with another.  Preferring problems shared by languages
  guards against this; another engine (DeepL) is a second opinion
- **Translating the whole document again** with `--xlate-cache=clear`
  replaces every translation and loses the comparison with the
  previous round: forget only the paragraphs that need it

## The report

Keep a report of the whole cycle, so that the author can see what was
done and why, and so that the work can resume after an interruption.

- Write it in the author's language, in the repository (for example
  `docs/xlate-review/YYYY-MM-DD.md`), and commit it with the source
  changes when the author agrees
- **Add to it at the end of every phase**, not at the end of the cycle
- Follow `report-template.md` next to this file: summary, each round
  phase by phase, the ledger of problems with their states, the final
  products, what is unresolved, and what may still be wrong

## Caveats

- `=item` and `=head` labels are not translated with
  `--match-podtext`; a label that is prose, not an option name, stays
  in the original
- A first translation gets no document context (the context is built
  only from cached neighbors), so the first round may show misreadings
  that a later partial retranslation does not
- `xlate-forget` matches the source as stored in the cache: one line
  per paragraph, with POD markup such as `B<...>` kept
