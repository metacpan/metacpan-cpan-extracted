# The 130 open differences, snippet by snippet: a review

[README's "How close"](../../README.md#my-how-close) sorts the corpus snippets in which ShellSpawn (`Proc::ShellSpawn`) differs from dash or from `bash --posix` in some run into three groups: differences that a ruling of the author allows (*legalized*), results that change from run to run (*chance*), and differences that may turn out to be bugs of ShellSpawn. This review took the 130 of the third group in the runs of 2026-11-17: 88 that had a proposed ruling waiting for the author ([`TODO` A12](../../TODO.md#my-a12)) and 42 that had no ruling the match knew of ([TODO A13](../../TODO.md#my-a13)). In the runs of 2026-12-07 the corpus's 1,907 such snippets are 1,851 legalized + 49 chance + 7 open, and the 7 are among the 130 ([section 0](#my-section-0)).

This document reviews the 130 one at a time. Each snippet is run again in every environment that the match ([section 11 of `large-subset-environment.md`](large-subset-environment.md#my-section-11)) counts it in. Wherever ShellSpawn is not as both shells, what dash, bash and ShellSpawn did is read, and the difference is put in one of three kinds: a bug of ShellSpawn; a case that an existing ruling already covers; or a question for the author. The document is a log: each review adds its rows to [section 4](#my-section-4) and an entry to [section 6](#my-section-6), with the date and the code it ran. [Section 0](#my-section-0) says where the review stands and where to go on.

Words used below:

- A *snippet* is one text taken from the six public collections of the corpus ([`test-pools.md`](../test-pools.md)); the tools and their records call it a *sample*. Its ID starts with its collection: `TL:` the tldr pages, `NB:` NL2Bash, `SC:` ShellCheck's tests (the others do not occur here). The large parser, `Proc::ShellSubset::Large`, reads each snippet; ShellSpawn runs the snippets it accepts (40,410 in 0.13, 40,409 since D1, below).
- *The match* compares dash, `bash --posix` and ShellSpawn over all the environments of each snippet ([`large-subset-matchreport.pl`](tools/large-subset-matchreport.pl)). Its record, [`large-subset-match.tsv`](tools/large-subset-match.tsv), has one line for each snippet where ShellSpawn is not as both shells in some environment (1,907 in the runs of 2026-12-07), or where the runs ran out of time (13). Its columns: (1) the snippet ID, (2) the level (how far the environment can change the result: [section 1 of `large-subset-environment.md`](large-subset-environment.md#my-section-1)), (3) the number of environments, (4) whether the shells agree, (5) ShellSpawn where they agree, (6) ShellSpawn where they differ, (7) *why*, (8) the rules found, (9) *stable* (two runs of the base environment in the same class), (10) the class in each environment, (11) the check of `echo`, `printf`, `test`, `[`, `kill` and `pwd` against the programs. Column 7, *why*, is `yes` where a ruling covers every environment in which ShellSpawn is not as both shells, `proposed` where a ruling not yet decided does, `chance` for results that change from run to run, `open` where [`large-subset-match-known.tsv`](tools/large-subset-match-known.tsv) marks the snippet as a known open item of TODO, and `no` where nothing covers it. The 42 of [TODO A13](../../TODO.md#my-a13) were the `no` (38) and the `open` (4) of the runs of 2026-11-17; in those of 2026-12-07 the 7 open are 6 `no` and 1 `open` ([section 0](#my-section-0)).
- *Steps 2 and 3* run again the snippets whose result may depend on the environment, in example environments made for each (step 2 from the dependences the text names, step 3 from where each value from the environment goes; step 1 sorted the snippets by their parse trees alone: [sections 10 and 12 of `large-subset-environment.md`](large-subset-environment.md#my-section-10)).
- An *environment* is one run of a snippet by all three shells: the base run (label `base`), or one of the example setups of steps 2 and 3 (labels `s1`, `s2`, … for step 2; `control/s1`, … and `affects-shell/s1`, … for the two classes of step 3: [section 12 of `large-subset-environment.md`](large-subset-environment.md#my-section-12)).
- A *setup* is what an environment changes for the snippet: files made, variables set, and what the programs answer (step 3 replaces programs by *stand-ins* that print a chosen text, for example `two  words *` or `-n a\b %s`).
- The *class* says how the three compare in one environment, messages not counted ([section 7 of `large-subset-state.md`](large-subset-state.md#my-section-7)): `same`; `=dash` or `=bash` (the shells differ and ShellSpawn does as that one); `neither`; `SHELLSPAWN` (dash and bash agree, ShellSpawn differs).
- The author's rulings and the known issues: A5 (where dash and bash differ at run time, ShellSpawn may do as dash: [`large-subset-spec.md`](large-subset-spec.md)); rule E and its rows, each named by a short word (`cdargs`, `caret`, …: [`large-subset-logical.md`](large-subset-logical.md)); B2 (the interactive builtins `history`, `fc`, `bind`, `help`, `compopt`, `logout` do nothing: [section 1 of `large-subset-state.md`](large-subset-state.md#my-section-1)); D1 (decided 2026-11-21: every grammar refuses `exec` followed by a builtin's name; [section 3 of `large-subset-state.md`](large-subset-state.md#my-section-3)); D3 (decided 2026-11-22: a command run inside Perl that writes into a broken pipe ends its shell, as SIGPIPE does in the shells); X numbers, the known issues ([`pspawn-known-issues.md`](../pspawn-known-issues.md)). "[TODO A12](../../TODO.md#my-a12)" is item 12 of part A of [`TODO`](../../TODO.md) (the decisions that wait for the author); "TODO B" is its part B (work).

## <a id="my-section-0"></a>0. Where the review stands

<a id="my-table-0"></a>

| README's 130 | Snippets | Reviewed |
|---|---|---|
| no ruling ([TODO A13](../../TODO.md#my-a13)) | 42 | all 42, on 2026-11-22 ([section 4](#my-section-4)); after the fixes of that day 38 of them still have no ruling: groups G1, G2 and G3, exactly the 38 not legalized of the full runs of 2026-11-22 ([section 6](#my-section-6)) |
| a proposed ruling ([TODO A12](../../TODO.md#my-a12)) | 88 | all 88, on 2026-12-01 ([section 7](#my-section-7)): 66 wait for A12 alone; the other 22 were counted there by a fault of the counting program, [X87](../pspawn-known-issues.md#my-x87), fixed since: 20 of them legalized, 2 without a ruling |
| all | 130 | 130 |

**The state, in the runs of 2026-12-07** (collection `2026-12-07-post-0.14-parts` of Proc-Spawner-results; read from their records, not run again for this review): 7 open, each in the same class in every environment where ShellSpawn is not as both shells as when it was reviewed:
- 6 without a ruling ([TODO A13](../../TODO.md#my-a13), proposal P2, [section 5](#my-section-5)): 5 of group G3 (`[^…]` three times, `return` outside a function, `$LINENO`) and `TL:common/du.md:33` (rule E's `caret`, table 7);
- 1 open item of TODO: `command & progress -m -p $!` ([X2](../pspawn-known-issues.md#my-x2), table 7).

The others of the 130 are legalized: the 66 of group G6 by a ruling D7 (`~` with `HOME` empty is one empty field, XCU 2.6.1), the 2 of G3 with a descriptor of two digits by a ruling D7 (XCU 2.7), the 30 of G1 and G2 and `NB:10012` of G3 by the ruling R3 (P3, decided 2026-12-03), the 2 of G9 by the ruling R2 (P9, decided 2026-12-01), the rest by the rulings named in [section 6](#my-section-6) and [section 7](#my-section-7); `echo "${var%%$(x)}"` (table 7) by a ruling D7 (XCU 2.6.2). The `zenity` subshell of group G5 (table 2) is chance, by its code `race`.

<a id="my-table-7"></a>Table 7: four snippets reviewed from the stored records of the runs of 2026-12-01, outside the 130 of 2026-11-17: with the stand-ins of decision D6 ([X84](../pspawn-known-issues.md#my-x84)) their difference shows (columns as in table 2, [section 4](#my-section-4)).

| Snippet | Text | Environments where ShellSpawn is not as both shells | Group | Cause, and the ruling or issue |
|---|---|---|---|---|
| `NB:1087` | `` echo -e  'y\n'\|ssh-keygen -q -t rsa -N "" -f ~/.ssh/id_rsa `` | as bash: 4 | legalized | the match counted it awaiting A12 at first, as one setup has `HOME` empty; but there dash and bash pass the same `-f /.ssh/id_rsa`, and in all 4 environments the difference is what `echo -e` feeds `ssh-keygen` (dash's builtin 6 bytes, bash's 3: R-program), with G16 where `HOME` is unset. A12's case, dash dropping a bare `~`, does not show in it: the row of `large-subset-match-known.tsv` for `HOME` empty took every word starting with `~`; it now takes a bare `~` only, and the snippet is legalized (G16, R-program) |
| `TL:common/du.md:33` | `` du -ah -t 1G\|1024M\|1048576K .[^.]* * `` | as bash: 10 | G3 | rule E `caret`: to dash `.[^.]*` is no negation and matches `..`, not `.hidden` |
| `SC:Analytics.hs:prop_checkUnquotedParameterExpansionPattern2` | `` echo "${var%%$(x)}" `` | the shells agree, ShellSpawn differs: 1; as dash: 3 | open | ShellSpawn always expands the word of `${parameter%%word}`, so `$(x)` runs, as POSIX.1-2024 says (XCU 2.6.2); dash skips it when `var` is unset, bash when it is unset or null: possibly a bug of both ([TODO B](../../TODO.md#my-b-parameter-word-unset-or-null)) |
| `TL:common/progress.md:20` | `` command & progress -m -p $! `` | the shells agree, ShellSpawn differs: 4 | open | [X2](../pspawn-known-issues.md#my-x2): `command &` runs as a builtin, starts no process, and leaves `$!` empty ([TODO A5](../../TODO.md#my-a5)); the same in 20 runs of each of its 4 environments |

**Where to go on.** Every one of the 130 is reviewed; none of them is a bug of ShellSpawn that is not fixed. What is left is the author's: P2 for the 6 of [TODO A13](../../TODO.md#my-a13). The fixes of [X87](../pspawn-known-issues.md#my-x87) (the counting program) and [X88](../pspawn-known-issues.md#my-x88) (a bug of ShellSpawn that X87 hid, in two snippets outside the 130), P7 and P8, are done.

## <a id="my-section-1"></a>1. How a snippet is run again

From a clone of the repository `https://github.com/ilyaz-ai/Proc-Spawner` (not public; branch `main`, or the commit to be reviewed; the review of 2026-11-22 used 97b63f2), as root on Linux with dash 0.5.12 and bash 5.2.21 (Ubuntu 24.04), with network access for `git`, `pip` and the corpora. For 42 snippets it takes about 5 minutes:

```sh
perl Makefile.PL && make
make corpora corpus-samples                    # the pinned corpora and their samples (seconds)
mkdir -p corpus-work/oldscan                   # a stored scan, reparsed (15 s) instead of scanning again (25 min):
for f in large-scan.jsonl sc-cache.jsonl; do   # the repository's prep.tar.xz holds one (not in the distribution)
  tar -xJOf doc/large-subset/tools/parts/prep.tar.xz corpus-work/$f > corpus-work/oldscan/$f; done
pip install shellcheck-py==0.11.0.1
make corpus-parse OLDSCAN=corpus-work/oldscan/large-scan.jsonl SCCACHE=corpus-work/oldscan/sc-cache.jsonl
make corpus-digest                             # must be the digest in section 3 of large-subset-state.md
awk -F'\t' '$7=="no"||$7=="open"' doc/large-subset/tools/large-subset-match.tsv | cut -f1 > corpus-work/ids.txt
sh doc/large-subset/tools/large-subset-rerun.sh corpus-work/ids.txt corpus-work/review
perl doc/large-subset/tools/large-subset-envs.pl corpus-work/review/match.tsv corpus-work/review > corpus-work/review/envs.txt
```

- If the digest differs, the parsers or the measurement scripts changed since the parse results were measured, and the snippets accepted may differ: measure the parse results again first ([section 0 of `test-pools.md`](../test-pools.md#my-section-0)), then compare with the shipped records.
- [`large-subset-rerun.sh`](tools/large-subset-rerun.sh) does for the snippets named what `make corpus-run`, `corpus-step2`, `corpus-step3` and `corpus-match` do for the whole corpus: the base run; the setups of steps 2 and 3, made for the whole corpus so that each setup has the number it has in a full run; the named snippets run in each setup; and the match over these runs (`match.tsv` and `match.txt` in the output directory). It does not do the parts of the full runs that the review does not need: the check of each `echo`, `printf`, `test`, `[`, `kill` and `pwd` call against the programs (column 11 of `match.tsv`; `make corpus-threeway`), the races run 20 times (`make corpus-races`), and ShellSpawn's waiting at exit in each mode (`make corpus-endmodes`).
- [`large-subset-envs.pl`](tools/large-subset-envs.pl) lists, for each snippet, every environment where ShellSpawn is not as both shells: what the setup did, and each shell's status, standard output, messages, and the programs it called.
- To try a text by hand: `perl -Iblib/lib -Iblib/arch t/try.pl 'TEXT'` runs it in ShellSpawn; `dash -c 'TEXT'` and `bash --posix -c 'TEXT'` in the shells.
- Checked on 2026-11-22: for the 42 of [TODO A13](../../TODO.md#my-a13), `match.tsv` came out with the same columns 1 to 10 as the shipped `large-subset-match.tsv`. So the runs of `make corpus-all` of 2026-11-17, which the shipped records come from, hold on another machine. (`make corpus-provenance` is not needed for this. It would rewrite `large-subset-provenance.tsv` without the marks of its column `CALLS`, which only a full behaviour run makes.)

## <a id="my-section-2"></a>2. The modes of failure

<a id="my-table-1"></a>Table 1 counts every environment of the 42 where ShellSpawn is not as both shells, 252 in all, by what the three did (64+92+73+18+2+1+2=252). One snippet can have environments of several modes.

| Mode | What dash, bash and ShellSpawn do | Environments | Snippets | Verdict |
|---|---|---|---|---|
| M1 | `cd` gets, from an expansion, a first operand that starts with `-` and more operands (`cd $(find …)` where the program answers `-n a\b %s`): dash and bash refuse the option, status 2; ShellSpawn says "too many arguments", status 1 | 64 | 26 | **a bug of ShellSpawn: [X80](../pspawn-known-issues.md#my-x80)** ([section 3](#my-section-3)) |
| M2 | `cd` gets more than one operand (`cd $(find …)` where the program answers `two  words *`; `cd bar1 find …` in the text): dash takes the first and ignores the rest; bash and ShellSpawn say "too many arguments", status 1 | 92 | 31 | operands in the text (8 environments, 1 snippet): rule E's row `cdargs`; operands made at run time (84, 30): open, the question of [X54](../pspawn-known-issues.md#my-x54) ([TODO A13](../../TODO.md#my-a13)); decided 2026-12-03 as the ruling R3, both legalized (P3) |
| M3 | dash and bash differ at run time, ShellSpawn does as dash | 73 | 30 | legalized by A5 |
| M4 | ShellSpawn does as bash, as a row of rule E says: `[^…]` negates (`caret`), a descriptor of two digits (`fdmulti`), `return` outside a function is an error (`returnout`), `$LINENO` in `sh -c` (`lineno`) | 18 | 7 | covered by those rows; [`large-subset-match-known.tsv`](tools/large-subset-match-known.tsv) lacks the lines that would say so |
| M5 | `cd -` with `OLDPWD` unset: dash prints the directory, bash fails, ShellSpawn prints nothing | 2 | 2 | known; ShellSpawn does as dash since the branch `post-0.13-todo` was merged into `main` (2026-11-22) |
| M6 | `exec command -with -flags`: both shells look for a program `command` (127); ShellSpawn runs its builtin | 1 | 1 | X56; since the merge of `post-0.13-todo` the parser refuses the text (decided 2026-11-21, D1) |
| M7 | a builtin writes into a pipe whose reader has gone, in a pipeline element that ShellSpawn runs in Perl: the shells end the element (SIGPIPE), ShellSpawn's write fails and the element goes on | 2 | 1 | [TODO A17](../../TODO.md#my-a17) ([section 5](#my-section-5), P5). Not chance: ShellSpawn gives the same result in every run (20 runs), while dash and bash agree with each other in most runs and only now and then come out as ShellSpawn |

Each of the 42 snippets is in exactly one group (26+4+8+3+1=42):

- **G1, 26**: M1 in some environment (and M2, M3 in others): X80 shows in them.
- **G2, 4**: only M2 with operands made at run time, and M3: the open question of X54 (decided 2026-12-03, R3: legalized, with the M2 of G1).
- **G3, 8**: only cases that a decided row of rule E covers (M2 with operands in the text, M4). They count as having no ruling only because `large-subset-match-known.tsv`, where the match looks up such rows, has no line for them. A 9th of the same kind, not among the 42, is `TL:common/du.md:33`, rule E's `caret` (table 7, [section 0](#my-section-0)). 2 of the 8, the descriptors of two digits, are legalized by a ruling D7 (XCU 2.7: a descriptor number is one or more digits); `NB:10012` by the ruling R3.
- **G4, 3**: M5 and M6, which the branch `post-0.13-todo` settles (merged into `main` on 2026-11-22).
- **G5, 1**: M7.

So the 42 hold one bug of ShellSpawn not known before (X80, in the 26 snippets of G1); no other environment shows a fault of ShellSpawn that was not already known (X56, `cd -`, A17).

## <a id="my-section-3"></a>3. X80: `cd` takes its operands apart before they are expanded

The large parser keeps only the first operand word of `cd`, and a flag that more words follow (`cd_extra`; [`Large.pm`](../../lib/Proc/ShellSubset/Large.pm), in the rule for `cd`). ShellSpawn ([`ShellSpawn.pm`](../../lib/Proc/ShellSpawn.pm), `x_cd`) expands that one word, then checks, in this order: more than one field, or the flag, gives "too many arguments", status 1; a field that starts with `-` (other than `-` itself) gives "bad argument", status 2. Options are read only from the text (`-L`, `-P`; the parser refuses the others). So ShellSpawn goes wrong in three ways. In every row of table 3 but row 5, dash and bash agree with each other and ShellSpawn does not:

1. options made by an expansion are not read as options (rows 1 to 5 of table 3);
2. the operands are counted as words of the text, not as fields after the expansion, so a word that expands to nothing still counts (rows 6 and 7);
3. the words after the first are never expanded: a command substitution in them does not run, `${v:=…}` assigns nothing, `${u?…}` raises no error (rows 8 and 9).

<a id="my-table-3"></a>Table 3, checked by hand on 2026-11-22, each line in a new directory holding a subdirectory `d` (dash 0.5.12, bash 5.2.21; ShellSpawn with the code of `main`, commit 97b63f2, and of `post-0.13-todo`, commit 3f7fecb, alike):

| # | Text | dash | bash | ShellSpawn |
|---|---|---|---|---|
| 1 | `x="-n d"; cd $x` | "Illegal option -n", 2 | "invalid option", 2 | "too many arguments", 1 |
| 2 | `x="-P d"; cd $x` | to `d`, 0 | to `d`, 0 | "too many arguments", 1; stays |
| 3 | `x=-P; HOME=$PWD/d; cd $x` | to `d` (`HOME`), 0 | to `d`, 0 | "bad argument", 2; stays |
| 4 | `x="-- d"; cd $x` | to `d`, 0 | to `d`, 0 | "too many arguments", 1; stays |
| 5 | `x="-e d"; cd $x` | "Illegal option -e", 2 | to `d`, 0 | "too many arguments", 1 (as neither) |
| 6 | `cd $x d` (`x` unset) | to `d`, 0 | to `d`, 0 | "too many arguments", 1; stays |
| 7 | `set --; cd d "$@"` | to `d`, 0 | to `d`, 0 | "too many arguments", 1; stays |
| 8 | `cd d $(echo SUBST >&2)` | prints `SUBST`; to `d`, 0 | the same | "too many arguments", 1; `SUBST` not printed |
| 9 | `cd d ${u?unset-err}` | the message; the shell ends | the same | "too many arguments", 1; the shell goes on |
| 10 | `x=-n; cd $x` | "Illegal option -n", 2 | "invalid option", 2 | "bad argument", 2 (the status as both) |

The corpus runs show only the first way: in 64 environments of the 26 snippets of G1, those where step 3's stand-ins answer `-n a\b %s` (row 1's case with more operands). No snippet of the 42 has a word after the first operand of `cd` that could expand to nothing or has an expansion with an effect.

The fix (proposed, [section 5](#my-section-5), P1): the parser keeps every operand word; ShellSpawn expands them as a command's arguments, reads the options from the fields as both shells do (`-L`, `-P`, both in one word, `--`), refuses as dash does an option that only bash has (`-e`, `-@`; A5), and only then counts the operands (more than one: "too many arguments", status 1, as bash, X54). An unknown option gives status 2, as in both shells, with dash's message `cd: Illegal option -n`. The rows of table 3 become tests in [`t/programs.t`](../../t/programs.t). The 64 environments of M1 would then come out `same`.

## <a id="my-section-4"></a>4. The snippets, one by one

<a id="my-table-2"></a>Table 2: the 42 of [TODO A13](../../TODO.md#my-a13), reviewed on 2026-11-22, by group, then by snippet ID. The third column counts the snippet's environments where ShellSpawn is not as both shells, by mode: "X80" (M1), "as bash, too many operands" (M2), "as dash (A5)" (M3), and the others by their class. Snippet texts are cut at 90 characters; ⏎ stands for a new line.

| Snippet | Text | Environments where ShellSpawn is not as both shells | Group | Cause, and the ruling or issue |
|---|---|---|---|---|
| `NB:12294` | `` cd `find . -name "config"` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:12295` | `` cd $(find . -name config -type d \| sed 1q) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:1936` | `` cd `find . -name file.xml -exec dirname {} \;` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:1937` | `` cd `find . -name file.xml -printf %h` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:2029` | `` cd $(dirname $(find . -name $1 \| sed 1q)) `` | X80: 1; as bash, too many operands: 2; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:2030` | `` cd $(find . -name $1 \| xargs dirname) `` | X80: 1; as bash, too many operands: 2; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:2461` | `` cd $(find . -name Subscription.java -printf '%h\n') `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:2462` | `` cd $(find . -name Subscription.java \| xargs dirname) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:2463` | `` cd `find . -name Subscription.java \| xargs dirname` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:357` | `` cd $(dirname $(dirname $(which perl)))/lib `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:359` | `` cd $(basename $1 .tar.gz) `` | X80: 1; as bash, too many operands: 1; as dash (A5): 9 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:363` | `` cd $(dirname $(which oracle)) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:364` | `` cd $(dirname `which oracle`) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:366` | `` cd $(which oracle \| xargs dirname) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:371` | `` cd $(readlink /proc/$PID/cwd) `` | X80: 1; as bash, too many operands: 1; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:4730` | `` cd $(ls -d */ \| grep 1670) `` | X80: 1; as bash, too many operands: 1; as dash (A5): 3 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:4731` | `` cd `find . -maxdepth 1 -type d \| grep 1670` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:4732` | `` cd `ls -d */ \| grep 1670` `` | X80: 1; as bash, too many operands: 1; as dash (A5): 3 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:4743` | `` cd $(dirname $(which ls)) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:4747` | `` cd $(git rev-parse --show-cdup) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:509` | `` cd `dirname $TARGET_FILE` `` | X80: 1; as bash, too many operands: 2; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:513` | `` cd `dirname $(which python)` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:529` | `` cd $(dirname $(which ssh)); `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:8019` | `` cd `script` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:9318` | `` cd $(find . -maxdepth 1 -type d -name "folder_*" \| sort -t_ -k2 -n -r \| head -1) `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:9799` | `` cd `find a \|sed '$!d'` `` | X80: 3; as bash, too many operands: 3; as dash (A5): 2 | G1 | **X80** (bug); also X54/A13 for the environments as bash |
| `NB:2773` | `` find . -mtime -1 \| cpio -oa 2>/dev/null \| ( cd $backup_dir && cpio -imd) `` | as bash, too many operands: 2; as dash (A5): 4 | G2 | X54/A13: `cdargs` for operands made at run time |
| `NB:3311` | `` cd ${CURR_DIR} && find . `` | as bash, too many operands: 3; as dash (A5): 2 | G2 | X54/A13: `cdargs` for operands made at run time |
| `NB:354` | `` cd /lib/modules/$(uname -r)/ `` | as bash, too many operands: 6; as dash (A5): 4 | G2 | X54/A13: `cdargs` for operands made at run time |
| `NB:360` | `` cd /home/`whoami` `` | as bash, too many operands: 6; as dash (A5): 2 | G2 | X54/A13: `cdargs` for operands made at run time |
| `NB:10012` | `` cd bar1 find . -maxdepth 1 -name '*foo*' -not -name '*.cc'  -exec echo ln -s $PWD/{} ../ba… `` | as bash, too many operands: 8 | G3 | rule E `cdargs` (operands in the text) |
| `NB:5607` | `` mv /mnt/usbdisk/[^l]* /home/user/stuff/. `` | as bash: 2 | G3 | rule E `caret` |
| `NB:6724` | `` head -<$LINENUM + 10> filename \| tail -20 `` | as bash: 3 | G3 | rule E `fdmulti`; legalized by a ruling D7 (XCU 2.7) |
| `SC:Analytics.hs:prop_checkUseBeforeDefinition7` | `` f() { true; } ⏎ return ⏎ echo "$(f)" ⏎ echo "$(f)" `` | as bash: 1 | G3 | rule E `returnout` |
| `SC:Checks/ShellSupport.hs:prop_checkBashisms27` | `` echo *[^0-9]* `` | as bash: 6 | G3 | rule E `caret` |
| `SC:Checks/ShellSupport.hs:prop_checkBashisms47` | `` #!/bin/dash ⏎ echo foo 42>/dev/null `` | as bash: 1 | G3 | rule E `fdmulti`; legalized by a ruling D7 (XCU 2.7) |
| `SC:Checks/ShellSupport.hs:prop_checkBashisms48` | `` #!/bin/sh ⏎ echo $LINENO `` | as bash: 1 | G3 | rule E `lineno` |
| `SC:Checks/ShellSupport.hs:prop_checkBashisms99` | `` #!/bin/dash ⏎ echo [^f]oo `` | as bash: 4 | G3 | rule E `caret` |
| `NB:4727` | `` cd - `` | as neither shell: 1 | G4 | `cd -` with `OLDPWD` unset; as dash since the merge of `post-0.13-todo` |
| `TL:common/cd.md:24` | `` cd - `` | as neither shell: 1 | G4 | `cd -` with `OLDPWD` unset; as dash since the merge of `post-0.13-todo` |
| `TL:common/exec.md:8` | `` exec command -with -flags `` | the shells agree, ShellSpawn differs: 1 | G4 | X56; refused by the parser since the merge of `post-0.13-todo` (D1) |
| `TL:linux/zenity.md:25` | `` (echo "#1"; sleep 1; echo "50"; echo "#2"; sleep 1; echo "100") \| zenity --progress `` | the shells agree, ShellSpawn differs: 2 | G5 | [TODO A17](../../TODO.md#my-a17): SIGPIPE in a pipeline element run in Perl |

A 9th snippet of the kind of G3, `TL:common/du.md:33`, is not among the 42: [table 7](#my-table-7), section 0.

## <a id="my-section-5"></a>5. Proposals

Each is also an item of [`TODO`](../../TODO.md), where it waits.

- **P1 (done 2026-11-22): fix X80** as [section 3](#my-section-3) says. Then `make corpus-all`, since the code of `lib/` changes ([section 0 of `test-pools.md`](../test-pools.md#my-section-0)).
- **P2 (the author confirms; [TODO A13](../../TODO.md#my-a13)): the 8 snippets of G3 are legalized by rows of rule E that are decided and marked done** in [`large-subset-logical.md`](large-subset-logical.md): `cdargs` (`NB:10012`, operands written in the text; legalized since by R3, P3), `caret` (`NB:5607` and two ShellCheck tests; `NB:74` and `NB:9927` already have that line in [`large-subset-match-known.tsv`](tools/large-subset-match-known.tsv)), `returnout` (one ShellCheck test; two others already have that line), `fdmulti` (`NB:6724` and one ShellCheck test), `lineno` (one ShellCheck test). Once confirmed: one line each in `large-subset-match-known.tsv`, then `make corpus-match` and the counts of README's "How close" (130 would become 122).
- **P3 (decided 2026-12-03 as the ruling R3, done): does rule E's `cdargs` also cover operands made at run time?** Yes, and for operands written in the text (`NB:10012`) too: POSIX leaves `cd` with more than one operand to the application (XBD 12.1), ShellSpawn keeps bash's answer by default, and `PROC_SHELLSPAWN_CD_EXTRA_OPERANDS=ignore` gives dash's ([`large-subset-logical.md`](large-subset-logical.md), the row `cdargs`). The question as it was put: ShellSpawn has answered as bash ("too many arguments", status 1) since X54, as it does for operands written in the text; dash takes the first operand and ignores the rest. This concerns the environments "as bash, too many operands" of the 30 snippets of G1 and G2 (84 environments). If yes: once X80 is fixed, lines in `large-subset-match-known.tsv` for those environments only (in their other environments A5 applies, and X80's would come out `same`), and G2's 4 snippets and G1's 26 become legalized.
- **P4 (done 2026-11-22: merged into `main`): the branch `post-0.13-todo`** settles G4: `cd -` with `OLDPWD` unset does as dash there (then legalized by A5), and the parser refuses `exec command -with -flags` (D1), which leaves the accepted snippets (40,409).
- **P5 (decided 2026-11-22, D3, and done): SIGPIPE in a pipeline element that ShellSpawn runs in Perl.** The difference is wider than the `zenity` snippet: any builtin ShellSpawn runs in Perl (`echo`, `printf`, …) writing into a pipe whose reader has gone, in an element written as `( … )`, as `{ …; }` or as a function, goes on after the failed write, where both shells end the element. Table 4, checked on 2026-11-22 (the same with the code of `post-0.13-todo`):

  <a id="my-table-4"></a>

  | Text | dash and bash | ShellSpawn |
  |---|---|---|
  | `(echo a; sleep 1; echo b; echo after-b >&2) \| true` | `after-b` not printed | `after-b` printed |
  | `{ echo a; sleep 1; echo b; echo after-b >&2; } \| true` | not printed | printed |
  | `(printf 'a\n'; sleep 1; printf 'b\n'; echo after-b >&2) \| true` | not printed | printed |
  | `trap '' PIPE; (echo a; sleep 1; echo b; echo after-b >&2) \| true` | a write error; `after-b` printed | a write error; `after-b` printed (as both) |

  Proposed: do as the shells. When such a write fails with EPIPE and SIGPIPE is not ignored (inherited so, or `trap '' PIPE`), the element ends there, as a process killed by SIGPIPE would: nothing more of it runs, no message, status 141 for that element. With SIGPIPE ignored, keep what ShellSpawn does now, which is what both shells do then.

- **P6 (the author decides; [TODO A12](../../TODO.md#my-a12)): confirm A12 for the 66 snippets of group G6** ([section 7](#my-section-7)): with `HOME` empty, `~` alone gives one empty field, as bash and POSIX.1-2024 (2.6.1: "this produces an empty field (as opposed to zero fields)"); dash 0.5.12 drops it, ❰BUG❱ dash. The report to dash, drafted in the repository Proc-Spawner-results (`upstream-reports-dash.md`, item 2), names the 88; only the 66 of G6 show the bug.
- **P7 (done post-0.14): fix [X87](../pspawn-known-issues.md#my-x87)**: a row `does:` that says "as bash" is taken only where ShellSpawn did as bash. Tried on a copy of the tool over the stored runs: exactly the 22 of groups G7, G8 and G9 change (20 to legalized, the 2 of G9 to the open ones without a ruling), and the 2 snippets README counts as "what dash does, by rule E" become A5. Then `make corpus-rereport` and README's counts.
- **P8 (done post-0.14, tests in `t/programs.t`): fix [X88](../pspawn-known-issues.md#my-x88)**, with tests; `NB:11515` and `NB:12383` then do as bash in their setup of step 3, as rule E's row `dotstar` says.
- **P9 (decided 2026-12-01 as the ruling R2, done): the 2 snippets of group G9.** ShellSpawn follows a decided ruling at each step (G16: `~` with `HOME` unset is the home from the password file, as bash; A5: a failed redirection gives status 2, as dash), and so ends as neither shell. Either a ruling that such a combination of decided rulings is legalized (it would also cover the fuzzer's `return || shift` of [TODO A13](../../TODO.md#my-a13)), or the 2 stay open.

## <a id="my-section-6"></a>6. Log

- **2026-11-22.** The 42 of [TODO A13](../../TODO.md#my-a13) run again with [`large-subset-rerun.sh`](tools/large-subset-rerun.sh), in every environment of the match, with the code of `main` after 0.13 (commit 97b63f2) and, for comparison, of the branch `post-0.13-todo` (commit 3f7fecb). The match of `main`'s runs is the shipped one, sample by sample, in columns 1 to 10. On `post-0.13-todo` only the 3 snippets of G4 change, and the `zenity` snippet's class in one environment: in one of its runs there dash too ran both `sleep 1`, as ShellSpawn does in every run (the shells vary there, as [section 7 of `large-subset-state.md`](large-subset-state.md#my-section-7) says; ShellSpawn does not). X80 found (G1). The 42 sorted into the modes of table 1 and the groups G1 to G5; proposals P1 to P5. Not done: the 88 of [TODO A12](../../TODO.md#my-a12); `make corpus-all` (no code changed).
- **2026-11-22, later.** P1, P4 and P5 done: X80 fixed, the branch `post-0.13-todo` merged into `main`, D3 (SIGPIPE ends the element) made; on the way X81 (an in-Perl command whose redirected standard error it had let go never ended) found and fixed. The four snippets marked open in `large-subset-match-known.tsv` (G4 and G5) taken out of it. The 42 run again with that code: in the 30 `cd` snippets of G1 and G2 ShellSpawn is now as both shells wherever they agree, and what is left there is X54's question (P3); the 8 of G3 as before (P2); the two `cd -` snippets and the `zenity` snippet legalized by A5 (in one environment of the `zenity` snippet bash ran no `sleep 1` at all, its first `echo` already too late: the shells race there); `exec command -with -flags` no longer accepted (D1). So 38 of the 42 still have no ruling (30+8=38), each waiting on P2 or P3. The counts of README's "How close" change only with the next `make corpus-all`.
- **2026-11-22, the full runs.** `make corpus-all` from an empty work directory, with that code (commit f781213, on the branch `corpus-run-2026-11-22`; 3 h 39 min). The match: 38,594 alike, 1,802 where ShellSpawn is not as both shells (legalized 1,633, awaiting A12 88, chance 43, not legalized 38), 13 timeouts; 38,594+1,802+13=40,409. The 38 not legalized are exactly the snippets of G1, G2 and G3 (checked by their IDs against table 2); of G4 and G5, the two `cd -` and the `zenity` snippet are legalized (A5), and `exec command -with -flags` is not accepted. Against the runs of 2026-11-17 two more snippets changed group, neither of the 42: `find . -print | xargs ls -gilds` (chance) came out alike, and `echo $(date) "0" | tee -a log.csv` went from chance to legalized (section 11 of [`large-subset-environment.md`](large-subset-environment.md#my-section-11)). README's "How close" and the documents it rests on now give these counts. The 88 of [TODO A12](../../TODO.md#my-a12) are unchanged: still the next step (section 0).
- **2026-12-01.** The 88 of [TODO A12](../../TODO.md#my-a12) reviewed, and the 38 of [TODO A13](../../TODO.md#my-a13) checked again, from the stored runs of 2026-11-22 (no shell run; [section 7](#my-section-7)). The 38: in every environment where ShellSpawn is not as both shells it does exactly as dash (A5) or exactly as bash, as section 4 says (30 with "too many arguments", 8 of rule E's rows). The 88: no bug of ShellSpawn; 66 wait for A12 alone; 22 are counted there by X87, found on the way, and through it X88, a bug of ShellSpawn in two snippets the record counts as legalized by rule E. Also looked at, outside the 130: the 43 of chance (by their codes and classes; `ls -l /proc/self/fd/` shows no descriptor of ShellSpawn's leaking to its children) and the 13 that did not end, of which `BC:ch11/default_date` did not end in ShellSpawn alone by its slowness ([X89](../pspawn-known-issues.md#my-x89)).
- **2026-12-01, later.** P7 and P8 done: X87 fixed in `large-subset-matchreport.pl` and `make corpus-rereport` run over the stored runs of 2026-11-22 (only `large-subset-match.tsv` changed, exactly as the trial on a copy had said; the other records byte for byte the same); X88 fixed in ShellSpawn, with tests. The counts: legalized 1,653, awaiting A12 66, chance 43, not legalized 40. The runs themselves are of the code before X88's fix.
- **2026-12-01, the full runs again.** `make corpus-all` with that code (commit 299deb6; collection `2026-12-01-post-0.14` of Proc-Spawner-results), the runner giving a stand-in to every program not on its list (D6), and the match made again with three new lines of `large-subset-match-known.tsv`: legalized 1,717, awaiting A12 66, chance 47, not legalized 43 (2 of them open items of TODO). The 66 of G6 and the 40 of G1, G2, G3 and G9 are the same snippets, in the same classes; the 3 new ones, and `NB:1087`, counted awaiting A12 at first by a row of the known list too wide for A12's case (narrowed since), were read from the records, not run again ([table 7](#my-table-7), section 0).
- **2026-12-01, P9 decided as the ruling R2.** Where each step of ShellSpawn's run follows a decided ruling, the whole is legalized, although it matches neither shell: lines in `large-subset-match-known.tsv` for `NB:4365` and `TL:common/nix.md:11` in their three environments with `HOME` unset, the reports made again from the stored runs of 2026-12-01: legalized 1,719, not legalized 41.  The fuzzer's `return || shift` of TODO A13 is covered too (rule E for `return`, A5 for the failed `shift`, which POSIX lets end the shell or not); it is no corpus snippet, so nothing is counted for it.
- **2026-12-03, P3 decided as the ruling R3.** `cd` with more than one operand is outside POSIX (XBD 12.1: its synopsis binds the application); ShellSpawn keeps rule E's `cdargs`, "too many arguments", status 1, as bash, also for operands made by an expansion, and `PROC_SHELLSPAWN_CD_EXTRA_OPERANDS=ignore` gives dash's way. Lines in `large-subset-match-known.tsv` for the 30 snippets of G1 and G2 and `NB:10012` of G3 in their 95 environments as bash (in their other environments A5 applies), the reports made again from the stored runs of 2026-12-01: legalized 1,750, not legalized 10; exactly those 31 moved. From the stored runs of 2026-12-02, the same 31 in the same 95 environments: legalized 1,852, not legalized 7.

## <a id="my-section-7"></a>7. The 88 of TODO A12, one by one

Reviewed on 2026-12-01, not by running them again (section 1) but from the stored records of the full runs of 2026-11-22 (the repository Proc-Spawner-results, `proc-spawner/2026-11-22-post-0.13/corpus-work.tar.xz`, unpacked into `corpus-work/`), which the shipped [`large-subset-match.tsv`](tools/large-subset-match.tsv) comes from. Release 0.14 came since, with no change of code but `$VERSION` ([`Changes`](../../Changes), post-0.14), and running the 42 of [TODO A13](../../TODO.md#my-a13) again on 2026-11-22 gave the same match (section 1, its last point). [`large-subset-envs.pl`](tools/large-subset-envs.pl), which lists each environment where ShellSpawn is not as both shells, reads such a directory once `corpus-work/base` is a link to `corpus-work/run` (it looks for the base run where [`large-subset-rerun.sh`](tools/large-subset-rerun.sh) puts it). Each environment of the 88 where ShellSpawn is not as both shells (545 in all) was put into one of the modes of table 5 by a script that compares the three results field by field: the status, the output, the files left, and the programs called with their arguments, in any order (the recorders log a pipeline's programs in the order they start, which varies). Every environment fell into exactly one mode, with the checks the table names.

<a id="my-table-5"></a>Table 5: the modes of the 88 (140+140+254+5+6=545 environments).

| Mode | What dash, bash and ShellSpawn do | Environments | Snippets | Verdict |
|---|---|---|---|---|
| M8 | `HOME` empty: dash drops the word `~`; bash and ShellSpawn give an empty field. Checked: ShellSpawn's result is bash's in every field, and dash's program calls are bash's without the empty arguments | 140 | 66 | the proposal of [TODO A12](../../TODO.md#my-a12) |
| M9 | `HOME` unset: bash and ShellSpawn take the home from the password file; dash leaves `~` as it is. Checked: ShellSpawn's result is bash's in every field | 140 | 66 | legalized by G16 |
| M3 | dash and bash differ at run time, ShellSpawn does as dash (in every field) | 254 | 23 | legalized by A5 |
| M10 | `bind -f ~/.inputrc`: ShellSpawn's `bind` does nothing | 5 | 1 | legalized by B2 |
| M11 | `HOME` unset and a redirection to `~/…`: ShellSpawn takes the home as bash does (G16), the redirection fails, and its status is 2, as dash gives for a failed redirection (A5; bash: 1); dash leaves `~` as it is, so its run goes otherwise | 6 | 2 | each step by a decided ruling; no ruling covers the two together |

Each of the 88 is in exactly one group (66+19+1+2=88):

- **G6, 66**: M8 in some environment, with M9 in others (and M3 in 2 of them): they waited for A12 alone, whose case a ruling D7 decides ([section 0](#my-section-0)). Every one has `~` as a whole word, unquoted (`find ~ …`, `ls ~`).
- **G7, 19**: only M3; **G8, 1**: only M10; **G9, 2**: M11, and M3 in other environments. These 22 are counted as waiting for A12 only by [X87](../pspawn-known-issues.md#my-x87): the match took the row for `~` with `HOME` empty, which says "as bash", in environments with `HOME` empty where ShellSpawn did as dash (G7, G9) or as neither shell (G8: `bind` does nothing), and in G9's environments with `HOME` unset it took G16's row, which also says "as bash", where ShellSpawn did as neither shell (in all 19 of G7, a redirection to `~/…` or a `cd ~/…` fails in all three shells, with status 2 in dash and ShellSpawn and 1 in bash).

So the 88 hold no bug of ShellSpawn. With X87 fixed, as tried on a copy of the tool (P7), they are 66 waiting for A12, 20 legalized and 2 open without a ruling.

<a id="my-table-6"></a>Table 6: the 88, by group, then by snippet ID; the third column counts the snippet's environments by mode. Snippet texts are cut at 90 characters; ⏎ stands for a new line.

| Snippet | Text | Environments where ShellSpawn is not as both shells | Group | Cause, and the ruling or issue |
|---|---|---|---|---|
| `NB:10096` | `` find ~ -type f -mtime 0 -ls `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10108` | `` find ~ -iname '*.jpg' -exec ls {} \; `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10109` | `` find ~ -iname '*.jpg' -exec ls {} + `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10450` | `` find ~ -size -500b `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10451` | `` find ~ -name 'arrow*' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10452` | `` find ~ -name 'arrow*.xbm' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10454` | `` find ~ -name '*.xbm' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10544` | `` find ~ -name "*.txt" — print -o -name ".*" — print `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10835` | `` find ~ -newer /tmp/timestamp `` | `~` with `HOME` empty, as bash: 3; `~` with `HOME` unset, as bash (G16): 3 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10836` | `` find ~ -mtime 1 -daystart `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:10893` | `` find ~ -mtime 2 -mtime -4 -daystart `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11229` | `` find ~ -type f -name test-a -exec mv {} test-10 \; `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11230` | `` find ~ -type f -name test-a -execdir mv {} test-10 \; `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11292` | `` find ~ -size +2000000c -regex '.*[^gz]' -exec gzip '{}' ';' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11294` | `` find ~ -size -300b `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11296` | `` find ~ -iname '*.tex' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11356` | `` find ~ -atime 100 `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11513` | `` find ~ -name "*.txt" — print `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11522` | `` find /tmp /var/tmp ~ -type f -size +10M -mtime +60 -ctime -100 -exec file -N -i -- {} + \| … `` | `~` with `HOME` empty, as bash: 3; `~` with `HOME` unset, as bash (G16): 3 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:11574` | `` find ~ -name game `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:1166` | `` find ~ -type d -exec mkdir junk {} \; 2> /dev/null `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:12317` | `` find ~ -name myletter.doc -print `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:12318` | `` find ~ -name "name_to_find" `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:1352` | `` find ~ -atime +100 -delete `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:1371` | `` find ~ -used +365 -ok rm '{}' ';' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2263` | `` find ~ -name "*.txt" -print `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2422` | `` find ~ -type f -mtime 0 -iname '*.mp3' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2672` | `` find ~ -empty `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2761` | `` find ~ -mmin -90 `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2831` | `` find ~ ! -user ${USER} `` | `~` with `HOME` empty, as bash: 3; `~` with `HOME` unset, as bash (G16): 3 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2832` | `` find ~ ! -user $USER -exec sudo chown ${USER}:"{}" \; `` | `~` with `HOME` empty, as bash: 3; `~` with `HOME` unset, as bash (G16): 3 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2833` | `` find ~ -perm 777 `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2835` | `` find ~ -size 100M `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2836` | `` find ~ -size +100M `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2837` | `` find ~ -size -100M `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:2881` | `` find ~ -type f -name 'foo*' -ok ls -l '{}' ';' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3147` | `` find ~ -type f -mtime -2 `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3152` | `` find ~ -name 'top*' -newer /etc/motd `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3235` | `` find ~ -name myfile `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3278` | `` find ~ -user dave -print `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3295` | `` find ~ -iname "screen*" `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3296` | `` find ~ -iname "screen*" \| more `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:348` | `` find ~ -group vboxusers -exec chown kent:kent {} \; `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3548` | `` find ~ -name readme.txt `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3558` | `` find ~ -type f -mmin -90 `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3586` | `` find ~ -type f -mtime 0 `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3814` | `` find ~ -name 'xx*' -and -not -name 'xxx' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3952` | `` find ~ -size +20M `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:4130` | `` find ~ -size +10M `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:5075` | `` find ~ -type f -mmin -90 \| xargs ls -l `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:5076` | `` find ~ -type f -mtime +1825 \|xargs -r ls -l `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:5077` | `` find ~ -type f -mtime +1825 \|xargs ls -l `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:5103` | `` find ~ `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:52` | `` find ~ -type d -exec chmod +x {} \; `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:5398` | `` find ~ -type f \( -iname '*.mp3' -o -iname '*.ogg' \) > mynewplaylist.m3u `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2; as dash (A5): 12 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:6297` | `` find ~ -name '*.txt' -print0 \| xargs -0 cat `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:6578` | `` find ~ -name 'Foto*' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:6608` | `` find ~ -type f -exec file -i {} + \| grep video `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:8172` | `` find ~ -name 'Foto*' > results.txt `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2; as dash (A5): 12 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:8955` | `` find ~ -name "test*" -print `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:8960` | `` find ~ -name *.txt `` | `~` with `HOME` empty, as bash: 6; `~` with `HOME` unset, as bash (G16): 6 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:8964` | `` find ~ -daystart -type f -mtime 1 `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:8965` | `` find ~ -type f -name '*.mkv' -o -name '*.mp4' -o -name '*.wmv' -o -name '*.flv' -o -name '… `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:8966` | `` find ~ -type f -regex '.*\.\(mkv\\|mp4\\|wmv\\|flv\\|webm\\|mov\)' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:8998` | `` find ~ Music -name '*.mp3' `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `TL:common/~.md:8` | `` ls ~ `` | `~` with `HOME` empty, as bash: 2; `~` with `HOME` unset, as bash (G16): 2 | G6 | A12 (the proposal); G16 and A5 in the other environments |
| `NB:3160` | `` (cd ~/bin/FilesDvorak/; find . -maxdepth 1 \| sort > b) `` | as dash (A5): 4 | G7 | A5; counted as awaiting A12 by **X87** |
| `NB:3299` | `` find . -mtime +2 \| perl -pe 's{^}{\"};s{$}{\"}' > ~/output.file `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `NB:4768` | `` ( cd ~/mydir && mycommand ) `` | as dash (A5): 13 | G7 | A5; counted as awaiting A12 by **X87** |
| `SC:Analytics.hs:prop_checkUncheckedCd2` | `` cd ~/src \|\| exit; rm -r foo `` | as dash (A5): 13 | G7 | A5; counted as awaiting A12 by **X87** |
| `SC:Analytics.hs:prop_checkUncheckedCd3` | `` set -e; cd ~/src; rm -r foo `` | as dash (A5): 13 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/antibody.md:8` | `` antibody <~/.zsh_plugins.txt bundle >~/.zsh_plugins.sh `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/gh-completion.md:12` | `` gh completion -s bash >>~/.bashrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/gh-completion.md:16` | `` gh completion -s zsh >>~/.zshrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/gh-copilot.md:21` | `` echo 'eval "$(gh copilot alias -- bash)"' >>~/.bashrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/gh-copilot.md:25` | `` echo 'eval "$(gh copilot alias -- zsh)"' >>~/.zshrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/kubectl-completion.md:16` | `` kubectl completion bash >>~/.bashrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/kubectl-completion.md:28` | `` kubectl completion fish >~/.config/fish/completions/kubectl.fish `` | as dash (A5): 13 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/npm-completion.md:12` | `` npm completion >>~/.bashrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/npm-completion.md:16` | `` npm completion >>~/.zshrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/ssh-keyscan.md:20` | `` ssh-keyscan -H hostname >>~/.ssh/known_hosts `` | as dash (A5): 13 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/starship-init.md:12` | `` starship init bash >>~/.bashrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:common/starship-init.md:16` | `` starship init zsh >>~/.zshrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:linux/conky.md:12` | `` conky -C >~/.conkyrc `` | as dash (A5): 11 | G7 | A5; counted as awaiting A12 by **X87** |
| `TL:linux/gcrane-completion.md:33` | `` gcrane completion fish >~/.config/fish/completions/gcrane.fish `` | as dash (A5): 13 | G7 | A5; counted as awaiting A12 by **X87** |
| `NB:5298` | `` bind -f ~/.inputrc `` | `bind` does nothing (B2): 5 | G8 | B2; counted as awaiting A12 by **X87** |
| `NB:4365` | `` find ~/code -name '.*' -prune -o -type f -a -perm /u+x -printf ':%h\n' \|sort \|uniq \|tr -d … `` | as dash (A5): 8; as neither: `~` as bash (G16), the status as dash (A5): 3 | G9 | no ruling covers G16 and A5 together; counted as awaiting A12 by **X87** |
| `TL:common/nix.md:11` | `` mkdir -p ~/.config/nix; echo 'experimental-features = nix-command flakes' >~/.config/nix/n… `` | as dash (A5): 8; as neither: `~` as bash (G16), the status as dash (A5): 3 | G9 | no ruling covers G16 and A5 together; counted as awaiting A12 by **X87** |
