[![Actions Status](https://github.com/kfly8/Test2-Mutation/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/kfly8/Test2-Mutation/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/Test2-Mutation.svg)](https://metacpan.org/release/Test2-Mutation)
# NAME

Test2::Mutation - Fast mutation testing for Perl

# SYNOPSIS

```
# Test all modules in lib with all tests in t
test2-mutation

# Only one module
test2-mutation lib/Price.pm

# Only the lines that a branch has changed
git diff --merge-base main | test2-mutation --in-diff -

# With four processes
test2-mutation -j 4
```

See [test2-mutation](https://metacpan.org/pod/test2-mutation) for all options.

# DESCRIPTION

Test2::Mutation is a mutation testing tool. It finds code that your tests run, but do not check. Code coverage cannot
tell you this.

It makes a small change to your code, and runs your tests. The changed code is called a _mutant_. When a test fails, the
mutant is _killed_. When all tests pass, it has _survived_, and you know what your tests miss.

Test2::Mutation works with tests that use [Test::More](https://metacpan.org/pod/Test%3A%3AMore) or [Test2::V0](https://metacpan.org/pod/Test2%3A%3AV0), and never modifies your files.

For example, here is a module:

```perl
package Price;
use v5.38;

sub shipping ($total) {
    return $total >= 5000 ? 0 : 500;
}
```

Its tests run all of the code, and pass:

```
is Price::shipping(9000), 0,   'free for a big order';
is Price::shipping(1000), 500, 'not for a small one';
```

`test2-mutation -v` makes three mutants of it. Without `-v`, it does not show the killed ones:

```
lib/Price.pm:5:19: survived
-       return $total >= 5000 ? 0 : 500;
+       return $total > 5000 ? 0 : 500;

lib/Price.pm:5:19: killed
-       return $total >= 5000 ? 0 : 500;
+       return $total < 5000 ? 0 : 500;

lib/Price.pm:5:27: killed
-       return $total >= 5000 ? 0 : 500;
+       return !($total >= 5000) ? 0 : 500;

3 mutants: 2 killed, 1 survived. Mutation score: 67%
```

No test has an order of exactly 5000, so none fails when `>=` is replaced with `>`. This one kills the mutant:

```
is Price::shipping(5000), 0, 'free from 5000 on';
```

# HOW IT WORKS

Most tools run your tests from the start for every mutant. Test2::Mutation forks in the middle of a test instead:

1. A test file runs as usual, up to the first operator where a mutation makes a difference.
2. There, the process forks. The child continues with the mutated operator, and the parent waits for the result.
3. The parent continues without the mutation, up to the next one.

So perl does not start and compile your modules again for every mutant.
See [docs/design.md](https://github.com/kfly8/Test2-Mutation/blob/main/docs/design.md) for the details.

# PERFORMANCE

This is the time for the tests of some well-known distributions, alone and with all mutants:

<div>
    <p><a href="https://github.com/kfly8/Test2-Mutation/tree/benchmark"><img src="https://raw.githubusercontent.com/kfly8/Test2-Mutation/benchmark/speed.svg" alt="The time for the tests alone, and with all mutants, by distribution" width="760"></a></p>
</div>

This table compares it with other tools, one mutant at a time. All of them get the same small library for dates, in Perl
or in JavaScript, with the same tests:

```
                             Tests alone   Mutants   Killed   Time
Test2::Mutation              0.08 s        157       96%      1.0 s
StrykerJS 10.2.0             0.32 s        143       96%      1.7 s
Devel::Mutator 0.03          0.08 s        104       97%      16 s
App::Test::Generator 0.57    0.08 s        90        96%      20 s
```

StrykerJS is set to make only the kinds of mutations that Test2::Mutation has. The times do not include waiting for mutants
that never end: 50 seconds for Devel::Mutator, and 110 for App::Test::Generator. The table is from GitHub Actions, in
December 2026. The [benchmark page](https://github.com/kfly8/Test2-Mutation/tree/benchmark) has the latest results.

# MUTATIONS

These operators and conditions are mutated:

```
Code                            Mutation                         Example
==  !=  eq  ne                  the opposite                     ==  to  !=
<  <=  >  >=  lt  le  gt  ge    the boundary, and the opposite   >=  to  >  and  <
+  -  *  /  %  **  +=  -=  ...  another operator                 +   to  -
&&  ||  and  or  &&=  ||=       the other one                    &&  to  ||
//  //=                         &&  and  &&=                     //  to  &&
if  unless  elsif  ?:           the opposite condition           if  to  unless
while  until  for (;;)          the loop ends at once            ($x)  to  ($x) and 0
```

# CAVEATS

**Mutants really run.** When a mutation changes the condition around code that deletes files or calls a server, that code
runs, even if your tests never do this. Use a container for such code. A mutant can also use a lot of memory before it is
stopped.

A mutant uses the same files, databases and servers as the test that it comes from. When this makes the test fail, the
test is reported and not used.

This module is experimental. Its output and its methods may change.

# LIMITATIONS

- Run `test2-mutation` with Perl 5.38 or later. Your modules can still support older versions.
- `fork` is required. Windows is not supported.
- Only code in subs is mutated.
- `!`, `++`, constants and code in a string `eval` are not mutated.
- Operators added by other modules are not mutated.
- A mutant may do the same as the original code. No test can kill it.
- When a subtest depends on an earlier one, `--exact` is needed.
- A test that checks how long something really takes may fail, because the mutants run in the meantime. Replace the clock in it.

# METHODS

The command [test2-mutation](https://metacpan.org/pod/test2-mutation) uses these.

## new

```perl
my $mutation = Test2::Mutation->new(
    files   => ['lib/Price.pm'],    # to mutate, by default all modules in lib
    tests   => ['t/price.t'],       # by default all tests in t
    include => ['lib'],             # where the modules are
    in_diff => $diff,               # only mutate the lines of this unified diff
    jobs    => 1,                   # how many processes run at the same time
    timeout => 5,                   # how many seconds a mutant may wait
    exact   => 0,                   # see --exact of the command
);
```

## run

```perl
my $result = $mutation->run;

$result->{mutants};    # [{ path, line, column, text, replacement, status, test }, ...]
$result->{broken};     # [{ test, reason, output }, ...], the tests that cannot be used
$result->{unused};     # ['lib/Other.pm', ...], the modules that no test loads
```

`column` starts from 0. ["OUTPUT" in test2-mutation](https://metacpan.org/pod/test2-mutation#OUTPUT) explains each `status`.

# SEE ALSO

- [Test2::Tools::FastCheck](https://metacpan.org/pod/Test2%3A%3ATools%3A%3AFastCheck) - Property-based testing, which finds inputs that break your code
- [Devel::Mutator](https://metacpan.org/pod/Devel%3A%3AMutator), [App::Test::Generator](https://metacpan.org/pod/App%3A%3ATest%3A%3AGenerator) - Other tools for mutation testing in Perl
- [B::SourceMap](https://metacpan.org/pod/B%3A%3ASourceMap) - Finds the operators for this module

# LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

# AUTHOR

kobaken <kentafly88@gmail.com>
