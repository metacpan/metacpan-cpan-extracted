# Design

## The question

Mutation testing is known to be slow: with 100 mutants, the tests run 100 times. Most of this time is
spent on the same things again and again: starting perl, compiling the modules, and running the part of the
test before the change matters.

So a mutant here is not a file. It is a process, forked from the test at the last moment.

## A run

`Test2::Mutation` runs each test file with `-MTest2::Mutation::Worker`. Up to the first change that makes a
difference, there is only the test. There the process forks. The child goes on without any change, up to the end of the
test, while the parent waits. Then the parent tries the mutants, from the same place. So perl starts, and compiles the
modules, only once.

A test that fails in the child is left out, once it has also failed on its own. The child records for each operator:

- whether a change would make a difference. When there is nothing left to try, the test does not run again.
- how often it is reached. A mutant that gets there 100 times as often, and 100000 times more, is taken for a loop
  that never ends. StrykerJS counts, too.
- the last subtest that reaches it, among the ones of the test file itself. A mutant that gets from there to the next
  test has survived: the rest would do the same as without the change. This is what other tools do, too, when they only
  run the test cases that cover a line. It is wrong when a subtest leaves something behind that another one looks at,
  so there is `--exact`.

The time it takes tells how long a mutant may compute.

A mutant that one test notices is not tried again, so it is better when a quick one does. When the child has needed more
than 0.1 seconds, the parent does not try anything. After all the other tests, the slow ones start a second time for
what is left, the quickest first.

The steps:

1. The `require__before` hook of Perl 5.38 notices when the test loads one of the files. Meanwhile
   `B::SourceMap` records the operators, and `PL_peepp` shows each sub that is compiled.
2. Each op that can be changed becomes a point: its `op_ppaddr` is `pp_point`, which does what the op
   does. Once the file is loaded, the points and the operators are put together by the address of the op, and
   `Test2::Mutation::Mutators` tells what to try.
3. When `pp_point` runs, it looks whether a change makes a difference with these operands. If so it
   forks, once more after the one that records. The child changes `op_type` and `op_ppaddr`, and goes on. The parent
   waits, and writes the result to a file.
4. When there is nothing left to try, `op_ppaddr` is the one of the op again. The rest of the test runs at
   full speed.

## Only some lines

`--in-diff` takes a unified diff, as cargo-mutants does. It does not call git, so the same option is good for a commit,
a pull request (`gh pr diff`) or `diff -u`. A list of files would be simpler, but some modules are one file with
thousands of lines.

Only the operators in the lines that the diff adds are given to the points. All tests still run once, as nobody knows
before which of them reach these lines. A diff that cannot be read, or that is about another version of the file, is an
error: otherwise it would look like a change that is well tested.

## Several at the same time

With `-j` several test files run at the same time. This does not change what happens in each of them, only the order.

One slow test file may have most of the work. When it starts again for its mutants, it does so in several processes, if
these mutants take much longer than the test itself. All of them run the whole test, and a mutant is for the first one that gets to it. So
nobody has to know before how long each mutant takes. It is as if the test ran several times at once: a parent that went
on while its mutants are running would change files, or remove them, under their eyes.

The processes share a file in memory (`Test2::Mutation::Marks`). Each test file has two rows, with a byte for each
mutant: whether it was taken, and whether it was noticed. A mutant that any test has noticed is left out at once.

- When one of the processes fails, nothing of that test counts, and it runs again in a single one. It may use a file or
  a port of which there is only one.
- When that fails as well, the test cannot be used, and its row of what was noticed is cleared. Another test may have
  left a mutant out because of that. Those tests start once more, for these mutants.
- With `-j` a test is also a slow one when its mutants would take more than 3 seconds, as in the first round every test
  has only one process.

## In the child that records

- It is not the process that the test has started in, but it should do the same. So Test2 sees the number of the parent
  there, as in a mutant, and it gets a copy of the files of `Test2::IPC`.
- A test may still notice. When it fails there, or does not end within 30 seconds, or a signal arrives at the parent that
  was meant for the child, the test starts again and is recorded without a second process.
- It may take something that the parent waits for later, such as the text in a pipe. So may a mutant. When nothing has
  happened for longer than the test and a mutant may take, the test is stopped.
- A test that checks something only when it can read from the pipe, or remove a file, passes without that, and so does
  each mutant. With `--exact` there is no such child, and perl starts twice.
- It ends as the test does, with the destructors. The processes that it leaves behind are killed.

## In a mutant

- The first failure ends it, through a listener on the hubs of Test2. The first hub may be made later than the mutant,
  and even Test2 may be loaded later.
- Test2 compares `$$` with the process in which a subtest or the test itself has started, and gives up when it is
  another one. So the code of Test2 sees the number of the parent there, and does all that it does at the end. Any
  other code sees the real one: it may send a signal to it, or remove a temporary file only in the process that has
  made it.
- With `Test2::IPC`, the events go through a directory. The mutant gets a copy, or it would remove the files that
  the parent is waiting for.
- When the test ends, the plan has to be complete. An `exit 0` in the middle is a failure. In a subtest, Test2 then still
  sends events to the first hub, which do not mean that the subtest has ended.
- It tells its parent through a pipe that the test has passed. An exit status is not enough: after an `exec` it
  is the one of another program.
- `_exit` ends it, without the destructors: the parent still uses what they would remove.

## Which changes are made

A change is only useful when a survivor tells something. `//` once became `||`, and in 18 modules 76 of 83 of these
survived, against 4% of all others: the two only differ for a defined value that is false, and most defaults are like
`$name // ''`. As `&&` only 3 survive, and each is a default that no test looks at. The price is that nothing asks for a test
with 0 in `$limit // 10`. StrykerJS does the same with `??`.

## What is shown

A mutant is another op, but it is shown as a change of the source. The `+` line has to do what the mutant does, so a new
text for the operator is not always enough:

- The first `&&` of `$x && $y && $z` becomes `($x || $y) && $z`. Without the parentheses, `||` would take `$y && $z`.
  Only `&&`, `||`, `and`, `or` and `**` become an operator that binds in another way.
- The condition of `? :`, `elsif` and loops gets `!(...)`, `(...) and 0` or `(...) or 1` around it.
- After the name of a function it is `+(`, as `print ($x * 2), "\n"` would not print the end of the line.
- `while (<$in>)` also assigns to `$_`, and `while ($line = <$in>)` looks whether that is defined. Both have to be there
  when more is in the condition.
- `length > 3` becomes `(length) <= 3`, as perl would take `length <` for the start of `length <$in>`.

`B::SourceMap` tells where the operands and the conditions are. When one of these places is not sure, the change is told
in words: a wrong line would be worse than none.

One case is left. `B::SourceMap` does not know the operators that other modules add. Next to one that binds like `||`, such as
`\\` of Syntax::Operator::ExistsOr, the `+` line may lack parentheses. The mutant itself is right.

## Traps

- In `$x && $y || $z` the optimizer lets a false `$x` jump over the `||`. This is only right as long as
  nobody changes the `||`. The points get their `op_next` back after the optimizer.
- The child shares the position of the open files, and may read them. The parent puts it back.
- Everything has to be flushed before a fork, or the child writes it again.
- `$SIG{CHLD}` of the test would see the end of the children. It is the default one meanwhile.
- A mutant is not the parent of the processes that the test has started before, so its `waitpid` would fail. As
  long as there are any, nothing is tried.
- A mutant may leave processes behind. It has a process group of its own, which is killed at the end.
- A comparison that is done twice gives its warnings twice, and calls the overloaded operators twice. So only
  defined numbers and strings are compared to know whether a change matters. For the others it forks at once.
- Perl reuses the addresses of the ops that it frees. The last op at an address is the one that counts.
- A loop that never ends may not get to the changed operator again. It uses the CPU, so `ITIMER_VIRTUAL` stops it:
  the clock of `alarm` belongs to the test. For one that waits, the parent has a clock too.
- Counting all operators, and not only the changed one, would not help much. Most of the other loops do so much each
  time that the clock is as quick, and some mutants get to an operator 80 times as often as before, and end.
- A process that the test starts from a mutant has the number of visits of the mutant, but nobody has counted in such
  a process without the change. So it is never taken for a loop that never ends.
- With a hook of `${^HOOK}{require__before}`, perl may leave what the hook returns in the list that `require` returns. Then
  `is require My, 1` fails. From Perl 5.40 on, this does not happen when the hook returns code, so it always does. With 5.38
  such a test cannot be used.

## How it is checked

- `t/02_like_the_source.t` writes each mutant of a module to a file, runs the test with it, and expects the
  same status.
- `t/03_random.t` makes expressions at random, and computes for each mutant whether the test can notice.
- `t/04_situations.t` has what may go wrong with processes, files, signals and modules loaded late.
- `t/06_less_work.t` has what is left out to be quick, and what `--exact` finds then.
- `t/08_jobs.t` runs several test files at the same time, and expects the same. `t/09_share.t` does that with one.
- `t/07_one_start.t` counts how often perl starts. Without that, starting again would hide what goes wrong in the
  child that records.
- `author/compare.pl` does the same as the first one for any distribution.

## Not done yet

- A comment to leave out a mutant that does the same as the original.
- Reports for other tools, such as the format of
  [mutation-testing-elements](https://github.com/stryker-mutator/mutation-testing-elements).
- More changes: `!`, `++`, constants, calls of functions. `B::SourceMap` has to find them first.
