# The match across environments, messages not compensated

*Not part of the analysis of [section 11 of `large-subset-environment.md`](large-subset-environment.md#my-section-11).*

[Section 11 of `large-subset-environment.md`](large-subset-environment.md#my-section-11) compares, for every snippet the large parser accepts, what dash, `bash --posix` and `Proc::ShellSpawn` (*ShellSpawn*) did, over every environment the snippet ran in. There, messages are not compared at all, wherever a redirection sends them, since each shell words them its own way. This page shows the same comparison with messages compared as in the releases up to 0.11: a message that went to standard output (`2>&1`) or into a file (`2>file`) counts as a difference. So the shells' own prefixes and wordings (`dash: 1: x: not found`, `bash: line 1: x: command not found`, `sh: x: not found`, ShellSpawn's) make differences, which rulings for messages then have to legalize.

## <a id="my-how-it-was-made"></a>How it was made

- The runs are those of section 11: the runs of 2026-12-07 (code label post-0.14, with X87 and X88 fixed, X89 in part and its second step, decision D7, POSIX.1-2024 first, and X110; the runner of X79 and X86; 40,465 snippets; with decision IN1: a recorded program logs what the snippet feeds it; in step 3 a stand-in for every program a snippet calls that is not on the runner's list, [X84](../pspawn-known-issues.md#my-x84)), over every environment a snippet ran in: the base run, step 2's setups, and step 3's base runs and setups.
- They are reported by [`tools/large-subset-matchreport.pl`](tools/large-subset-matchreport.pl) with `-raw`. The rulings for messages in its table of known differences, [`tools/large-subset-match-known.tsv`](tools/large-subset-match-known.tsv), apply only with `-raw`; without it messages are not compared.

## <a id="my-why-it-is-kept"></a>Why it is kept

It shows what leaving the messages out of the comparison (*compensating* them) changes. Against section 11:

- 11 snippets in which all three agree only when messages are left out: 38,534 agree here, 38,545 there. Here 8 of them are legalized by the ruling "messages" (each shell's own prefix and wording in a file or a pipe; the ruling legalizes 11 here in all), 3 by A5;
- 5 that are chance here, and legalized by A5 there;
- 1 (`test 2>&1 > cow`) that is not legalized here, and legalized by A5 there.

## <a id="my-the-words-and-the-columns"></a>The words and the columns

As in [section 11 of `large-subset-environment.md`](large-subset-environment.md#my-section-11), where they are defined in full:

- **≠coreutil**: in every environment where ShellSpawn differs from a shell, the snippet runs one of the six commands (`echo`, `printf`, `test`, `[`, `kill`, `pwd`: those the subset runs as programs, but `time`, `true` and `false`) with arguments for which coreutils differs from that shell's builtin, and ShellSpawn does what coreutils does.
- **¬coreutil**: the snippet runs none of the six commands.
- **rest**: it runs one of the six in some environment, but not in every environment where ShellSpawn differs in the way ≠coreutil says.
- *Legalized*: a ruling of the user allows the difference. *Chance*: a result expected to vary from run to run anyway (a race, process IDs, times, …).
- *Timeout*: a shell ran out of the runner's time in every environment of the snippet. There is nothing to legalize, so tree 2 does not split that row; the column totals include it (157 + 1,684 + 90 = 1,931 = 13 + 1,918).
- The rulings (A5, G16, B2, Q2, A4, $0, rule E, builtin-vs-coreutils, the runner, R2, D7) are stated in section 11 of that document. Only this page has the ruling *messages*: a message in a file or a pipe, worded with each shell's own prefix, is not a difference; *A5 + messages* is one snippet's record that names both at once.

## <a id="my-tree-1"></a>Tree 1

```
40,465  all snippets the parser accepts; each run by dash, bash and ShellSpawn
│
│                                                             ≠coreutil  ¬coreutil  rest
├── 38,534  ShellSpawn = dash = bash, in every environment¹
├──     13  timeout                                                   0         11     2
├──      5  dash = bash; ShellSpawn ≠ them                            1          4     0
└──  1,913  dash ≠ bash, in some or all environments
     ├── 1,252  ShellSpawn = dash                                    14      1,192    46
     ├──   442  ShellSpawn = bash                                   132        297    13
     ├──   154  ShellSpawn ≠ dash, ShellSpawn ≠ bash                  9        127    18
     └──    65  depends on the environment                            1         53    11
                ├── 44  ShellSpawn = dash in some, = bash in others         0         37     7
                ├── 15  ShellSpawn = dash in some, ≠ both in others         0         11     4
                ├── 3  ShellSpawn = bash in some, ≠ both in others         1          2     0
                └── 3  ShellSpawn = dash, = bash, ≠ both, by environment         0          3     0
                                                              ─────────  ─────────  ────
                                                                    157      1,684    90
```

¹ The runner did not record which of the six commands these snippets run (it records them only for snippets where ShellSpawn differs from a shell): nothing in them needs a reason, so they have no column counts.

## <a id="my-tree-2"></a>Tree 2

```
40,465  all snippets the parser accepts; each run by dash, bash and ShellSpawn
│
│                                                             ≠coreutil  ¬coreutil  rest
├── 38,534  ShellSpawn = dash = bash, in every environment¹
├──     13  timeout                                                   0         11     2
├──      5  dash = bash; ShellSpawn ≠ them                            1          4     0
│           ├── 4  legalized by rulings²                              1          3     0
│           └── 1  not legalized (1 already in TODO)                  0          1     0
└──  1,913  dash ≠ bash, in some or all environments
     ├── 1,252  ShellSpawn = dash                                    14      1,192    46
     │          ├── 1,248  legalized by rulings³                     14      1,189    45
     │          └──     4  chance                                     0          3     1
     ├──   442  ShellSpawn = bash                                   132        297    13
     │          ├── 432  legalized by rulings⁴                      132        291     9
     │          ├──   4  chance                                       0          3     1
     │          └──   6  not legalized                                0          3     3
     ├──   154  ShellSpawn ≠ dash, ShellSpawn ≠ bash                  9        127    18
     │          ├── 113  legalized by rulings⁵                        9         90    14
     │          ├──  40  chance                                       0         37     3
     │          └──   1  not legalized                                0          0     1
     └──    65  depends on the environment                            1         53    11
                ├── 44  ShellSpawn = dash in some, = bash in others         0         37     7
                │      ├── 43  legalized by rulings⁶                  0         36     7
                │      └──  1  chance                                 0          1     0
                ├── 15  ShellSpawn = dash in some, ≠ both in others         0         11     4
                │      ├── 10  legalized by rulings⁷                  0          6     4
                │      └──  5  chance                                 0          5     0
                ├── 3  ShellSpawn = bash in some, ≠ both in others         1          2     0
                │         legalized by rulings⁸
                └── 3  ShellSpawn = dash, = bash, ≠ both, by environment         0          3     0
                          legalized by rulings⁹
                                                              ─────────  ─────────  ────
                                                                    157      1,684    90
```

¹ As above.
² D7 2, A4 1, Q2 1.
³ A5 1,247, D7 11.
⁴ G16 230, builtin-vs-coreutils 132, D7 91, B2 32, rule E 12, R3 (2026-12-03) 1.
⁵ B2 37, $0 36, A4 17, builtin-vs-coreutils 8, messages 8, A5 4, D7 1, Q2 1, the runner 1.
⁶ A5 42, R3 (2026-12-03) 30, builtin-vs-coreutils 7, D7 3, rule E 3, G16 2.
⁷ A5 6, D7 3, messages 3, R2 (2026-12-01) 2, A5 + messages 1, D7 and A5 1.
⁸ $0 2, builtin-vs-coreutils 1.
⁹ $0 3, A5 3.

In each footnote a snippet counts once under every ruling its record names (a record that names "A5, and messages …" as one rule counts under "A5 + messages" only), so a footnote may add up to more than its row (⁴: 498 for 432 snippets).

## <a id="my-the-totals"></a>The totals

ShellSpawn differs from at least one shell in 1,918 = 5 + 1,913 snippets (5 where dash = bash, 1,913 where dash ≠ bash). They fall into three groups, 1,856 + 54 + 8 = 1,918:

- legalized by rulings: 1,856;
- chance: 54;
- not legalized: 8 (the 7 of section 11, and `test 2>&1 > cow`).

The rulings, by how many snippets' records name each, whatever the snippet's group (as in section 11). A snippet may need more than one ruling, so these counts add up to more than 1,856. Three count snippets outside the legalized group too: A5 1,309 = 1,302 legalized + 6 chance + 1 not legalized; rule E 16 = 15 + 1 not legalized. What each ruling says: [section 11 of `large-subset-environment.md`](large-subset-environment.md#my-section-11).

| Ruling | Snippets |
|---|---|
| A5 | 1,309 |
| G16 | 232 |
| builtin-vs-coreutils | 148 |
| D7 | 111 |
| B2 | 69 |
| $0 | 41 |
| R3 (2026-12-03) | 31 |
| A4 | 18 |
| rule E | 16 |
| messages | 11 |
| R2 (2026-12-01) | 2 |
| Q2 | 2 |
| A5 + messages | 1 |
| D7 and A5 | 1 |
| the runner | 1 |
