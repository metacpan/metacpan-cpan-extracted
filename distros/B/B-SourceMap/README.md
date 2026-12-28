[![Actions Status](https://github.com/kfly8/B-SourceMap/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/kfly8/B-SourceMap/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/B-SourceMap.svg)](https://metacpan.org/release/B-SourceMap)
# NAME

B::SourceMap - Find where in the source each operator of the optree came from

# SYNOPSIS

With this `Price.pm`:

```perl
package Price;
use v5.38;

sub shipping ($total, $is_member) {
    return 0 if $is_member && $total >= 5000;
    return 500;
}
```

this program:

```perl
use v5.38;
use B::SourceMap;

my $operators = B::SourceMap->record('Price.pm', sub { require Price });

for my $operator (@$operators) {
    say "line $operator->{line}, column $operator->{column}: $operator->{text}";
}
```

prints:

```
line 5, column 13: if
line 5, column 27: &&
line 5, column 37: >=
```

# DESCRIPTION

Perl compiles the source into a tree of ops, the optree. An op does not know where it came
from: only the file and the line of its statement are kept. This module adds the missing part, the
exact place in the source, for operators such as `&&`, `==`, `+`, `? :` and `if`.

## Why not B?

[B](https://metacpan.org/pod/B) tells everything about the ops, and this module does not replace it. But for B, the `if` and
the `&&` above are the same thing: an `and`, on line 5. The two together, from `eg/with-b.pl`:

```
and      B: line 5   B::SourceMap: line 5, column 13: if
  and    B: line 5   B::SourceMap: line 5, column 27: &&
    ge   B: line 5   B::SourceMap: line 5, column 37: >=
```

- To look at the ops of a sub, use [B::Concise](https://metacpan.org/pod/B%3A%3AConcise).
- To get code from the ops, use [B::Deparse](https://metacpan.org/pod/B%3A%3ADeparse). It writes new code that does the same: here
`&&` becomes `and`, and comments are gone.
- When the line is enough, use [B](https://metacpan.org/pod/B).
- To point at an operator of the source, or to change that one and nothing else, use this module.

## What it is good for

A tool can change one operator and leave the rest of the source alone. This is what mutation testing
needs, to see whether the tests notice, as [Test2::Mutation](https://metacpan.org/pod/Test2%3A%3AMutation) does. From `eg/mutants.pl`:

```
return 0 unless $is_member && $total >= 5000;
return 0 if $is_member || $total >= 5000;
return 0 if $is_member && $total > 5000;
```

Others could tell which part of a condition the tests never made true, which operator gave a warning,
or draw the value of each operand below a failed assertion.

## What it finds

The operators are the infix ones for arithmetic, strings, comparisons, bits and logic, with their
assignments such as `+=` and `||=`; `? :`; and the keywords `if`, `unless`, `elsif`, `while`,
`until` and `for (;;)`. A plain `=` is not one of them, nor are `..`, `=~` and `,`.

It does not parse Perl. It listens while perl itself does, so new syntax does not break it.
`docs/design.md` explains how.

**This is an experiment.** The interface will change.

## record

```perl
my $operators = B::SourceMap->record($path, $code);
my $operators = B::SourceMap->record(\@paths, $code);
```

Runs the code, and returns a reference to an array of the operators compiled meanwhile from these
files. A path is a whole one, or only its end: `Price.pm` is also `/home/me/lib/Price.pm`. The files
must not be loaded yet. Each operator is a hash:

- op, address

    The name of the op, and its address, as `${ $op }` of a [B::OP](https://metacpan.org/pod/B%3A%3AOP). The address is valid as long
    as the sub exists. Perl frees the code outside of any sub as soon as it has run.

- file, line, column, text

    The place. The line starts at 1, and the column, in bytes, at 0. The text is what is written
    there, which is not always what the op does: perl compiles `return if !$x` into an `or`.

- condition

    ```perl
    { line => 5, column => 16, end_line => 5, end_column => 44 }
    ```

    Where the condition of a `? :` or of a keyword is, without the parentheses of `if (...)`. The end is
    the place after its last character. This is missing in the few cases when it is not sure, such as a
    comment at its end.

- expression

    The same for all of the operator with its operands, for the infix ones and `? :`. What is in front of the
    operator in there is the left operand, or the condition. Of a here-document, only the `<<END` is in the range.

- parent

    The index of the nearest operator around this one, if there is one.

- unknown

    Set when the place is not known, to the reason. There is no line, column or text then.
    `in a quote` is an operator that is not in the source, such as the concatenation in `"a $b"`,
    or that is inside a string or a pattern.

## start, stop

```perl
B::SourceMap->start(@paths);
...
my $operators = B::SourceMap->stop;
```

The two halves of `record`, for when the code that loads the files is not yours to call, as in the
`require__before` hook of ["%{^HOOK}" in perlvar](https://metacpan.org/pod/perlvar#HOOK).

# LIMITATIONS

- Compiling runs `BEGIN` blocks and `use`, as `perl -c` does. Do not use it on code you do not trust.
- What perl folds away at compile time, such as `60 * 5`, leaves no op.
- Code inside a string `eval` is skipped.
- Prefix operators, such as `!` and `++`, are not reported yet.
- Operators that a module adds, as with [XS::Parse::Infix](https://metacpan.org/pod/XS%3A%3AParse%3A%3AInfix), are not reported. The ones of Perl next to them are.
- In `$x < $y < $z`, the place of the second operator is unknown.
- In `field $x :param //= 1` of a `class`, the place of `//=` is unknown.
- With threads, only what the current one compiles is recorded.

# LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

# AUTHOR

kobaken <kentafly88@gmail.com>
