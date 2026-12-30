# SQL::Abstract::XS Design

Notes for whoever maintains this, human or not. The POD says what the module does, this says why it is built the way
it is and what has to stay true.

## Goals

1. Generate the SQL of `SQL::Abstract::Pg` 1.01 on `SQL::Abstract` 2.000004, byte for byte, for everything both accept.
2. Be so fast that generating SQL stops being a cost.
3. Never crash, hang, leak or run code, whatever the input is.
4. Keep working for a very long time without maintenance.

There is no fifth goal. No expansion hooks, no plugins, no options beyond the ones in the POD. Every one of those would
cost speed or add ways to break, and the module this replaces already has them. The one addition are dialects, because
the same feature is not written the same way in every database. The first goal is about the default dialect, `Pg`.

## Layout

    XS.xs       typemaps for the arguments and return values, nothing else
    sqlaxs.h    the state of one statement, and what XS.xs calls
    sqlaxs.c    everything else, in the order: output, input, bind values, names, operators, expressions,
                clauses, objects and statements
    ppport.h    Devel::PPPort, for perls older than the one this was written with

All logic is in `sqlaxs.c` so that `gcov` measures it. Most functions are a port of one method of the two original
modules, named in the comment above them. When behaviour is in question, that method is the specification.

A string that comes from the input, a hash key or the buffer of a scalar, is passed around as a `slice`: pointer,
length and UTF-8 flag in one struct. An operator that has been normalized is a `slice` too.

## One pass, no tree

SQL::Abstract expands its arguments into a tree and renders the tree. We walk the arguments once and write SQL as we
go, into the buffer of the scalar that is returned. That is where the speed comes from, and it has two consequences.

**A function may find out late that it has nothing to say.** The original drops empty parts (`-and => []`), and
whether parentheses are needed depends on how many parts are left. So every function that generates an expression
returns what it did:

- `R_UNDEF`: nothing, and the original would not count it as a part either
- `R_EMPTY`: nothing, but it counts as a part
- `R_SQL`: it wrote SQL

and it guarantees that the buffer is unchanged unless it returns `R_SQL`. Callers remember `c->cur` and set it back.
Groups over a hash with more than one key write `( ` first and take it back if nothing follows (`hash_group`). Groups
over an array only get parentheses for more than one part, which they cannot know up front, so they move what they
wrote to make room for the `( ` (`array_group`).

**The original expands some operands twice**, both sides of a `BETWEEN`. An expression with an empty part does not
survive that (`{-or => {}, -lower => 'x'}` works in a `WHERE` and dies there). `c->whole` is set for those operands
and turns an empty part into an error (`operand_whole`). Random testing found this, not reading the code, which is the
reason to run `xt/random.t` with new seeds after every change.

**Values of `INSERT` and `UPDATE` are data** (`push_data`). Arrays and hashes are bind values and nobody looks inside
of them, so a decoded JSON document cannot become SQL. This is what SQL::Abstract does since 2.000004 (CVE-2026-121265
and CVE-2026-159183), and here it cannot be turned off. The only hashes that are taken apart have exactly one key,
`-json` or `-value`. Do not add more: every key that means something there is one that data from outside can use.

**Positions in the buffer are remembered everywhere.** So the buffer never changes its encoding once something has
been written to it. See "Bytes and characters".

## Options

`new` parses the options into a `sqlaxs_opts` struct, a plain block of bytes with no pointers in it. It lives in the
string buffer of a scalar that is attached to the object with extension magic (`PERL_MAGIC_ext` and our own vtable).
That gives us three things for free: Perl code cannot read, change or forge it, new threads get their own copy, and it
is freed with the object. There is no `DESTROY` and no `CLONE`.

Everything that can be worked out once is worked out in `new`: quote strings, the rendered comparison operator, what it
does with `undef`, and `simple`, the flag for the quoting fast path (one quote character that escapes itself).

## Dialects

**A dialect changes how something is written, never whether it is allowed.** It is only consulted where a database has
another notation for the same thing. Everything else is generated as always, and the database says if it does not have
it. Switching features off would mean to keep track of what every version of every database can do, and we do not know
the version. Quoting stays an option of its own, so a dialect never changes anything but what is listed under
"DIALECTS" in the POD.

Dialects have the names of the DBI drivers. An unknown one is an error, so new ones can be added at any time:

1. Generate all statements of `xt/corpus.pl` and give them to the real database. What it does not understand is either
   something it has another notation for, or belongs into the table in the POD as "no".
2. Branch on the dialect at the one place that writes the SQL in question, and only once it is known to be needed, so
   that statements without it cost nothing.
3. Add options with the dialect to `@dialects` in `xt/corpus.pl` and what it writes differently to `xt/dialects.t`,
   which tests that nothing else is different.
4. Add a column to the table under "DIALECTS" in the POD, and check every cell with the real database.

## Bind values

Values are collected in a C array, 16 of them in the state struct on the C stack, more in the buffer of a mortal. They
are mortal copies, so the caller never gets an alias to its own data. Returning the originals would save about 0.03
microseconds per statement and was not worth it.

## Bytes and characters

A statement is bytes until something with the UTF-8 flag is written to it, then it is characters, and everything
written afterwards without the flag is upgraded first (`RECODE`). If the statement so far is ASCII, switching is free.
If it already contains bytes above 127, upgrading it would move everything behind them, and the positions callers
remember would be wrong. That case sets `c->restart`, lets the walk finish, and `finish` tells the entry point to
generate the statement again as characters from the start. Generation has no side effects, so this is safe, and it
happens at most once.

Hash keys are sorted the way `sort keys` does it, by character, which is not the same as by byte when only some keys
have the UTF-8 flag (`key_cmp`).

## Rules that keep it safe

Following Perl and XS best practice comes before being defensive. A rule here must not be the reason for code that
reinvents what `perlapi` or XS already provide, and it does not have to hold against a caller that sabotages itself.

Each of these has tests in `t/20-hardening.t` unless another file is named. Do not weaken one without replacing what
it protects against.

1. **No Perl code runs while a statement is generated.** The typemaps in `XS.xs` run get-magic on the arguments
   (`sqlaxs_self`, `FETCHED`), before a statement is started. After that:
   - a value with get-magic is an error (`check_magic`), taint magic excepted
   - an array or hash with magic is an error (`check_container`), unless it is weak reference bookkeeping or data
     an XS module attached, which nothing we call looks at. Arrays are only read with `AvARRAY` and `AvFILLp`,
     because `AvFILL` asks magic for the length and believes the answer
   - `undef` is never stringified, so no warning and no `__WARN__` handler
   - references are never stringified, so no overloading, and objects are only ever bind values
   - nothing is ever freed that could run `DESTROY`: we only make copies and mortals
   - no function is called on input that can warn, because a `__WARN__` handler is Perl code. That is why keys are
     compared with our own `key_cmp` and not with `bytes_cmp_utf8`, which warns about malformed UTF-8. It is one
     order for all keys, valid or not, because `qsort` needs one

   Because of this, nothing can change a hash or array while we walk it, and pointers into them stay valid.
2. **Nesting is limited** to `MAX_DEPTH` (100). Every recursive function counts (`DEEPER`), and circular structures
   end there instead of in a stack overflow. Size is limited to what PostgreSQL takes, `MAX_BINDS` (65535) and
   `MAX_SQL` (1 GiB). Data that uses the same array in many places is small and not circular, but can ask for a
   statement of any size, and ends there instead of when memory runs out. If it turns into no SQL at all, neither
   limit ends it, so work is limited too: `DEEPER` also counts to `MAX_STEPS` (16 million expressions). The bytes of
   a name that is checked and not written (`check_ident`) count as steps as well.
3. **Errors are `croak` and nothing needs cleaning up.** Everything allocated is a mortal or owned by one. No
   `malloc`, no `SAVEDESTRUCTOR`. Every hash is left with its iterator reset, the way `keys` leaves it, so an `each`
   in the caller's code works afterwards. That includes a `croak` inside an iteration.
4. **The Perl stack is only touched in `XS.xs`**, with what XS provides for it: typemaps, default values, `RETVAL`
   and `PPCODE`. Perl does not count references for what is on the stack, so like every XSUB this relies on the
   caller: a tied argument that frees another argument while it is fetched is not guarded against.
5. **All writes go through `put` or follow a `NEED`**, and `grow` checks for overflow.
6. **Strict input.** Unknown options, wrong types, empty or `NUL`-containing names, operators that are not printable
   ASCII or too long: all errors that name the offending part. Names in messages are shortened and cleaned (`show`).
   Errors are pinned in the generated tests.
7. **The injection guard of SQL::Abstract** applies to operators, function names and unquoted names (`guard`), and
   quote characters in names are always escaped (`quote_part`).
8. **Taint** goes from names, literal SQL and the options that end up in statements to the statement
   (`t/21-taint.t`).
9. **No global state.** Threads only share constants (`t/22-threads.t`).

## Rules that keep it working

- Plain `ExtUtils::MakeMaker` with static metadata. No probing, no generated code, no environment switches.
- Core modules only, for configuring, running and testing. SQL::Abstract is never a dependency, only the author tests
  in `xt/` use it.
- C89, and from the C library only `mem*`, `str*` and `qsort`. No compiler extensions. It also has to compile as C++,
  which perl itself can be built with: no `or`, `not`, `new` or `class` as names. CI checks that.
- Only documented functions and macros from `perlapi`, with `ppport.h` for old perls. No custom ops, no call checkers,
  no interpreter internals. Run `perl ppport.h --compat-version=5.16.0 XS.xs sqlaxs.c sqlaxs.h` after adding a call.
- No warning flags in the build, they belong in CI. A new compiler must not break an install.
- Tests use fixed seeds and their own random numbers, no timing, no network, nothing that depends on hash order.
- The documentation cannot go stale: `t/30-pod-examples.t` runs every example and compares its result with the
  comment above it.

## When to reject input

For everything SQL::Abstract::Pg accepts there are three possible answers:

1. **Generate the same.** The default, and the only answer for anything a reasonable program would write.
2. **Reject it**, if what the original generates is not valid SQL, not what was asked for, or depends on something
   accidental. `{name => {}}` silently becoming no condition at all is the typical case.
3. **Generate something else**, only when the original is plainly broken and the right answer is obvious. There are
   very few of these, and all are listed under "DIFFERENCES" in the POD.

That a database does not have a feature is no reason to reject it, see "Dialects".

Never generate different SQL for something that works in the original. Rejecting is always safe, because the user
finds out immediately. Different SQL is found out in production.

## Testing

`xt/corpus.pl` is the list of statements everything else is built from, about 700 of them, as Perl code.

- `xt/differential.t` runs each with every set of options through both modules. The results have to be identical, or
  both have to reject it, or the line is marked `## strict` (we reject) or `## fixed` (we differ on purpose).
  Both tests read `{-json => ...}` and `{json => ...}` as the same bind value, because SQL::Abstract::Pg 1.01 does not
  get to see `-json` in values with SQL::Abstract 2.000004. That can go once SQL::Abstract::Pg handles it again.
- `xt/pin.pl` writes the results to `t/01` to `t/09` as literal SQL, so the distribution tests the same statements
  without needing the original. Run it after `xt/differential.t` has passed, and read the diff.
- `xt/random.t` generates random statements (`xt/lib/SQLAXSFuzz.pm`) and compares the two modules. A failure prints the
  statement, repeat it with `perl -Mblib xt/random.t <seed> <statements>`. `TEST_SEEDS` and `TEST_STATEMENTS` run
  more.
- `xt/dialects.t` compares the dialects with each other, for the corpus and for random statements. What is different on
  purpose is listed there, everything else has to be identical to `Pg`, errors too.
- `xt/upstream.t` runs the test suite of SQL::Abstract itself with a shim that compares every statement it generates.
- `xt/parens.t` compares how parentheses around literal SQL for `IN` are removed, for every short string and random
  longer ones. The original looks for the closing parenthesis again for every pair, we match all of them in one pass.
- `xt/fuzz.t` is the random test without the original: no crash, as many placeholders as values, same result twice.
  It is not in `t/` on purpose: what runs when the module is installed tests specific statements, and nothing that
  can fail for a reason that is not a bug.
- `xt/leak.t` runs the corpus a few hundred times and checks that memory does not grow.
- `xt/bench.pl` and `xt/bench-pg.pl` are where the numbers in the POD come from.

Two things to know before running random or hostile input:

- **SQL::Abstract follows circular data until memory runs out.** Never give it any. The generator in
  `xt/lib/SQLAXSFuzz.pm` cannot produce it, and the tests for circular input (`t/20-hardening.t`) do not involve the
  original.
- `xt/random.t` and `xt/upstream.t` run their work in child processes under `xt/guard.sh`, which kills them when they
  use too much memory or time. Keep it that way.

Before a release, also build with `-fsanitize=address,undefined` and with `--coverage`, and run `t/` and `xt/` with
both. Coverage of `sqlaxs.c` was 100% of lines for 1.00. `xt/leak.t` is also the workload for a leak checker:
`valgrind --leak-check=full perl -Mblib xt/leak.t`, or on macOS `leaks --atExit -- perl -Mblib xt/leak.t` with a copy
of perl that is signed with the `get-task-allow` entitlement. `TEST_ROUNDS=3` keeps that short.

## Adding a feature

1. Add statements for it to `xt/corpus.pl`, including the ways to get it wrong.
2. Port the code from the original, with the method name in the comment.
3. `prove -b xt/differential.t` until there are no differences. Decide what to do with the rest according to "When to
   reject input".
4. Add it to the generator in `xt/lib/SQLAXSFuzz.pm` and run `xt/random.t` with new seeds.
5. `perl -Mblib xt/pin.pl`, read the diff of `t/`.
6. Add an example to the tutorial with `# ?` above it, and run `TEST_FILL_EXAMPLES=1 perl -Iblib/arch -Ilib
   t/30-pod-examples.t`.
7. `xt/bench.pl` before and after.
