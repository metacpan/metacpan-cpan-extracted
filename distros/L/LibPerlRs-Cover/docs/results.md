# Measurements

[日本語](results.ja.md)

(2026-12-28, perl 5.42.3 thread-multi, Devel::Cover 1.52, Linux x86_64)

LibPerlRs::Cover 0.01 (libperl-rs 0.4.11) compared with Devel::Cover 1.52. The numbers of the
"known differences" are those of "DIFFERENCES FROM Devel::Cover" in the POD of `LibPerlRs::Cover`.

## Speed

The test suite of Plack (154 files, 199 processes with the forked children):

| | time |
|---|---|
| plain `prove -l -r t` | 20.7–20.9s |
| Devel::Cover 1.52 (`-coverage statement,subroutine,branch,condition`) | 92.2s |
| LibPerlRs::Cover (default: with branch and condition), empty db | 28.0s |
| the same, later runs (the structure is in the db) | 23.3–25.7s |
| LibPerlRs::Cover `-coverage statement,subroutine` | 22.5–25.5s |
| LibPerlRs::Cover, `prove -j8`, empty db / later runs | 5.5s / 4.2s |
| Devel::Cover 1.52, the 4 criteria above + pod | 101s |
| LibPerlRs::Cover, the 4 criteria above + pod, empty db | 32.5s |
| the same, later runs | 23.7–24.1s |

Over the whole suite, what branch and condition coverage cost is lost in the variation between
runs (±1.5s). The first run, from an empty db, is slower because B::Deparse (and Pod::Coverage,
when pod is collected) is called for the subs the db does not describe yet (see
[internals.md](internals.md)). In later runs collecting pod makes no difference.

Per process (`/usr/bin/perl` started directly, the minimum of 15 runs):

| | plain | statement, subroutine | default (+ branch, condition) | Devel::Cover 1.52 (the same 4 criteria) |
|---|---|---|---|---|
| `t/Plack-Request/params.t` | 76ms | 88ms | 88ms | 296ms |
| the same, empty db (B::Deparse is called) | | | 177ms | |
| `bench/hot.pl` (3.55 million statements, 2 million `\|\|`, 2.25 million `?:`) | 229ms | 259ms | 391ms | 2505ms |

`bench/hot.pl` with `-coverage all` (which collects time too) takes 500ms.

Of the 12ms added to params.t, about 1.8ms is the work at INIT and about 4ms the walk and the
writing at END (shown with `LIBPERLRS_COVER_TIMING=1`). The rest is loading, the optimisations
turned off through `$^P`, and the hooks.

## Agreement with Devel::Cover 1.52

The comparison is a diff of the output of `tools/dump-db.pl`, which reads a database with
Devel::Cover::DB and lists the values by file, criterion and line. The order of the statements
within a line is not compared.

For branch and condition, all the counts of the outcomes are listed (true / false, `!l` /
`l&&!r` / `l&&r` and so on), and the text and the kind (`or_3` and so on) of each condition are
compared too.

- **The 124 test scripts of Devel::Cover itself** (`tests/` of the development version): 108 agree
  completely on the 4 criteria. 13 are explained by the known differences 1 to 5. The result of
  `anon_line` under 1.52 changes from run to run (known difference 2). `exec_die` replaces an
  internal function of Devel::Cover to make the writing fail, and is not something to compare.
  `multiconcat` does not finish under 1.52 and cannot be compared.
  8 scripts differ in branch or condition, explained by the known differences 1 (the 3 `class`
  scripts), 4 (`inc_sub`) and 5 (the 4 overload scripts).
- **Plack**: of 8623 lines (846 of them branch or condition), none differs without an
  explanation. The differences are of these 4 kinds.
  - `lib/Plack/Util.pm:145-148`: statements inside `eval {...} || do {...}`. 1.52 does not report
    them (known difference 3).
  - The number of calls of `BEGIN` at `lib/Plack/Util/Accessor.pm:2`. 1.52 has 165, this module
    139. The statements of the same block are counted 139 times by 1.52 too, so this looks like a
    miscount in 1.52 (the cause has not been found).
  - 21 lines of `lib/HTTP/Server/PSGI.pm` (4 of them branch). The path taken there depends on
    whether the body of a request arrives in the same read as its headers, which depends on how
    fast the processes are. The totals agree (the branch at line 176 is 46 + 77 under 1.52 and
    6 + 117 here, 123 either way).
  - The number of calls of the `""` overload at
    `t/Plack-Middleware/stacktrace/multiple_exceptions.t:12`. 1.52 has 17, this module 13 (known
    difference 5: 1.52 looks at the value of a condition itself).
- **pod** (Pod::Coverage 0.23, with CountParents): compared with pod added to the 4 criteria
  above.
  - The 124 scripts: 107 agree completely on the 5 criteria. 16 of them have pod lines (46 lines),
    and no pod value differs. The only difference that the 4 criteria did not have is
    `delete_package`: when pod is collected, 1.52 writes an empty db for this script, which calls
    `Symbol::delete_package` (GH-313 of Devel::Cover, fixed in the development version). `pod`,
    `pod_nocp` and `uncoverable_pod` (run with options, `pod-also_private-xx` and `pod-nocp-...`)
    agree too.
  - Plack: 247 of the 8870 lines are pod, and all of them agree. The differences overall are only
    the 3 kinds above in `Util.pm`, `Accessor.pm` and `multiple_exceptions.t`.
  - When pod is collected, 1.52 reports a file that has a sub but not a single statement
    (`final_op` among the scripts). This module does the same.
- The result under `prove -j8` differs from that of a serial run in 7 lines of
  `lib/Plack/App/WrapCGI.pm` only: a loop that waits for a child process to end, where the count
  depends on the load.
- The text and html reports of `cover` are made from this database as it is (in both formats,
  Sereal and JSON). For a small example, the text report with branch and condition is the same,
  character for character, as the one from the database of 1.52.

### Other versions of perl

The numbers above are from perl 5.42.3. CI runs the same comparison (5 criteria, with
`tools/corpus-known.txt` as the list of known differences) on each version from 5.32:

| perl | same | differ | failed | not in the list |
|---|---|---|---|---|
| 5.42 | 107 | 15 | 2 | none |
| 5.40 | 108 | 14 | 2 | none |
| 5.38 | 109 | 13 | 2 | none |
| 5.36 | 111 | 11 | 2 | none |
| 5.34 | 111 | 11 | 2 | none |
| 5.32 | 111 | 11 | 2 | none |

The scripts that differ are the same from version to version, except for the 4 that use the
`class` feature (`class38`, `class40`, `class42`, `module_class`): on a perl that does not have
what they need, they end with the same error under both and agree. The 2 that fail are
`cond_overload` and `multiconcat` on every version.

## Repeating this

Run these at the top level of the repository. With `-Iblib/lib -Iblib/arch` XSLoader does not find
the .so and falls back to DynaLoader, which makes startup about 6ms slower: measure time with the
module installed.

```sh
# Compare on the test scripts of Devel::Cover (put Devel::Cover's tests/ at CORPUS/tests/).
# statement, subroutine, branch, condition
zsh tools/diff-corpus.zsh CORPUS WORK
# with pod too
COVERAGE=statement,subroutine,branch,condition,pod zsh tools/diff-corpus.zsh CORPUS WORK
# fail when a script outside the list of known differences differs (what CI runs)
KNOWN=tools/corpus-known.txt COVERAGE=statement,subroutine,branch,condition,pod zsh tools/diff-corpus.zsh CORPUS WORK

# A real project
HARNESS_PERL_SWITCHES="-MDevel::Cover=-db,/tmp/dc,-coverage,statement,subroutine,branch,condition" prove -l -r t
HARNESS_PERL_SWITCHES="-MLibPerlRs::Cover=-db,/tmp/rs" prove -l -r t
perl tools/dump-db.pl /tmp/dc > dc.dump    # merges the runs, so do it on a copy of the db
perl tools/dump-db.pl /tmp/rs > rs.dump
diff dc.dump rs.dump
```
