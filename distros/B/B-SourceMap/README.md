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

- string

    ```perl
    { line => 5, column => 16 }
    ```

    For the concatenation that makes a string such as `"$x and $y"`: where the string starts, or the
    `<<END` of a here-document.

- multiconcat

    ```
    [ 4363052136, 4363052200 ]
    ```

    For a `concat`. The optimizer of perl makes a single op, a `multiconcat`, of all of `$x . '-' . $y` or
    `"$x and $y"`, after this module has seen the ops. It has one of these addresses of the outermost `concat`.

## dereferences

```perl
my $operators    = B::SourceMap->record($path, $code);
my $dereferences = B::SourceMap->dereferences;
```

Returns a reference to an array of what is dereferenced, or has a method called on it, in the last recording: `$user` and
`$user->{plan}` in `$user->{plan}->name`. Each one is a hash. Those whose place is not known are left out, such as
what is in a quote, and the `${$x}` of `@${$x}`.

- op, address, file

    As for an operator. The op is a `rv2hv`, `rv2av`, `rv2sv`, `rv2cv`, or one of the `method` ones.

- operand

    ```perl
    { line => 5, column => 16, end_line => 5, end_column => 28 }
    ```

    Where it is, without the braces of `@{ ... }`.

- innermost, level

    For a `rv2hv` and a `rv2av`. The optimizer of perl makes a single op, a `multideref`, of all of `$x->{a}[0]{b}`, after
    this module has seen the ops. Its first child is the innermost op, which has this address. The level is the number of
    dereferences inside of this one: 0 for `$x`, and 2 for `$x->{a}[0]`. When the first child is a `rv2hv` or a `rv2av` itself,
    as in `f()->{a}[0]`, the `multideref` starts with that one.

## functions

```perl
my $operators = B::SourceMap->record($path, $code);
my $functions = B::SourceMap->functions;
```

Returns a reference to an array of the functions of Perl that were called in the last recording, with their operands:
`"Hello "` and `$user->{name}` in `say "Hello ", $user->{name}`. These are the ones that give a warning when an operand is not
defined: `print`, `printf`, `say`, `sprintf`, `join`, `pack`, `die`, `warn`, `substr`, `index`, `rindex`, `lc`, `uc`,
`lcfirst`, `ucfirst`, `fc`, `quotemeta`, `chr`, `ord`, `hex`, `oct`, `int`, `abs`, `sqrt`, `sin`, `cos`, `exp`, `log`,
and the signs `-` and `~` in front of an operand. So is what a pattern is matched against: `$name` in `$name =~ /a/`, with
`match`, `subst`, `trans` or `transr` as the op, and `=~` or `!~` as the text.

Each one is a hash. Those whose operands are not known one by one are left out, and those about `$_` that do not name it.

- op, address, file, line, column, text

    As for an operator. The text is the name of the function.

- operands

    ```perl
    [ { line => 5, column => 8, end_line => 5, end_column => 16, is_single => 1 }, ... ]
    ```

    Where each one is. The handle of `print $handle ...` is none of them. With `is_single`, it always is one value when the function
    is called, and not a list such as `@names`. There is no line or column when the place is not known.

- multiconcat

    For a `sprintf`, as for a `concat`: the optimizer makes a `multiconcat` of `sprintf '%s-%s', $x, $y`.

## start, stop

```perl
B::SourceMap->start(@paths);
...
my $operators = B::SourceMap->stop;
```

The two halves of `record`, for when the code that loads the files is not yours to call, as in the
`require__before` hook of ["%{^HOOK}" in perlvar](https://metacpan.org/pod/perlvar#HOOK).

A module can also record the program that uses it, from the next statement on:

```perl
sub import { B::SourceMap->start($0) }
INIT { $operators = B::SourceMap->stop }
```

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
