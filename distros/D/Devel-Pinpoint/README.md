[![Actions Status](https://github.com/kfly8/Devel-Pinpoint/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/kfly8/Devel-Pinpoint/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/Devel-Pinpoint.svg)](https://metacpan.org/release/Devel-Pinpoint)
# NAME

Devel::Pinpoint - Point at the value that a warning or an error is about

# SYNOPSIS

    % cat app.pl
    use warnings;

    my $user = { name => 'Kay' };
    print "Hello $user->{name}, your plan is $user->{plan}.\n";

    % perl -MDevel::Pinpoint app.pl
    Use of uninitialized value in concatenation (.) or string at app.pl line 4.
      4 | print "Hello $user->{name}, your plan is $user->{plan}.\n";
        |                                          ^^^^^^^^^^^^^ undef

# DESCRIPTION

Perl tells you the line of a warning or an error, but often not which value in it is wrong. Devel::Pinpoint shows the line, and points at
the value.

The message of Perl stays as it is, so you can look it up in [perldiag](https://metacpan.org/pod/perldiag).

# MESSAGES

## Undefined values

In operators, in strings, in functions such as `join`, `say` and `sprintf`, and in front of `=~`:

    Use of uninitialized value in addition (+) at app.pl line 10.
      10 | my $total = $order->{price} + $order->{shipping};
         |                               ^^^^^^^^^^^^^^^^^^ undef

    Use of uninitialized value in concatenation (.) or string at app.pl line 11.
      11 | my $hello = "Hello $user->{name} of $user->{city}";
         |                                     ^^^^^^^^^^^^^ undef

    Use of uninitialized value in join or string at app.pl line 12.
      12 | my $address = join ', ', $user->{name}, $user->{city};
         |                                         ^^^^^^^^^^^^^ undef

    Use of uninitialized value in pattern match (m//) at app.pl line 13.
      13 | my $is_near = $user->{city} =~ /^Kyoto/;
         |               ^^^^^^^^^^^^^ undef

## Values that are not numbers

    Argument "3 pieces" isn't numeric in multiplication (*) at app.pl line 14.
      14 | my $sum = $order->{price} * $order->{count};
         |                             ^^^^^^^^^^^^^^^ "3 pieces"

    Argument "3 pieces" isn't numeric in sprintf at app.pl line 15.
      15 | my $number = sprintf '%05d', $order->{count};
         |                              ^^^^^^^^^^^^^^^ "3 pieces"

## Method calls

    Can't call method "name" on an undefined value at app.pl line 16.
      16 | $order->{customer}->name;
         | ^^^^^^^^^^^^^^^^^^ undef

    Can't call method "first" on unblessed reference at app.pl line 17.
      17 | $order->{items}->first;
         | ^^^^^^^^^^^^^^^ ARRAY reference

    Can't call method "send" without a package or object reference at app.pl line 18.
      18 | $user->{email}->send;
         | ^^^^^^^^^^^^^^ ""

    Can't locate object method "year" via package "Shop::Date" at app.pl line 19.
      19 | $order->{date}->year;
         | ^^^^^^^^^^^^^^ Shop::Date object

## Dereferences

In a chain such as `$order->{items}[0]{price}`, the mark ends where the chain breaks:

    Can't use an undefined value as an ARRAY reference at app.pl line 20.
      20 | my @notes = @{ $order->{notes} };
         |                ^^^^^^^^^^^^^^^ undef

    Not a HASH reference at app.pl line 21.
      21 | my $first = $order->{items}{first};
         |             ^^^^^^^^^^^^^^^ ARRAY reference

    Can't use string ("Kay") as a HASH ref while "strict refs" in use at app.pl line 22.
      22 | my $family = $user->{name}{family};
         |              ^^^^^^^^^^^^^ "Kay"

    Can't use an undefined value as a subroutine reference at app.pl line 23.
      23 | $order->{on_change}->();
         | ^^^^^^^^^^^^^^^^^^^ undef

The same goes for `Not an ARRAY reference`, `Not a CODE reference` and `Not a SCALAR reference`.

## Numbers

    Illegal division by zero at app.pl line 24.
      24 | my $each = $order->{price} / $order->{people};
         |                              ^^^^^^^^^^^^^^^^ 0

    Illegal modulus zero at app.pl line 25.
      25 | my $rest = $order->{price} % $order->{people};
         |                              ^^^^^^^^^^^^^^^^ 0

    Can't take sqrt of -4 at app.pl line 26.
      26 | my $side = sqrt $order->{change};
         |                 ^^^^^^^^^^^^^^^^ -4

    Can't take log of 0 at app.pl line 27.
      27 | my $scale = log $order->{people};
         |                 ^^^^^^^^^^^^^^^^ 0

    Invalid negative number (-4) in chr at app.pl line 28.
      28 | my $letter = chr $order->{change};
         |                  ^^^^^^^^^^^^^^^^ -4

    Illegal hexadecimal digit '#' ignored at app.pl line 29.
      29 | my $color = hex $user->{color};
         |                 ^^^^^^^^^^^^^^ "#ff0000"

    Negative repeat count does nothing at app.pl line 30.
      30 | my $space = ' ' x ($width - length $user->{name});
         |                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ -1

The same goes for `Illegal octal digit`, `Illegal binary digit`, `Integer overflow in hexadecimal number`,
`Hexadecimal number > 0xffffffff non-portable`, `Non-finite repeat count does nothing` and `Cannot chr Inf`.

## Texts and formats

    Wide character in say at app.pl line 31.
      31 | say $user->{title};
         |     ^^^^^^^^^^^^^^ has U+4F1A

    substr outside of string at app.pl line 32.
      32 | my $end = substr $user->{name}, $start;
         |                  ^^^^^^^^^^^^^ 3 characters
         |                                 ^^^^^^ 5

    Missing argument in sprintf at app.pl line 33.
      33 | my $row = sprintf '%s: %s', $user->{name};
         |                   ^^^^^^^^ needs 2 values, gets 1

    Redundant argument in sprintf at app.pl line 34.
      34 | my $cell = sprintf '%s', $user->{name}, $order->{price};
         |                                         ^^^^^^^^^^^^^^^ not used

The same goes for `Wide character in print`, `Wide character in hex` and `Missing argument in printf`.

# MODULES AND TESTS

    % perl -Ilib -MDevel::Pinpoint app.pl
    % PERL5OPT=-MDevel::Pinpoint prove -l

Devel::Pinpoint points into the program, and into the modules in `lib`, in `t/lib`, and in the directories of `-I`. It leaves out
installed modules, and directories that `use lib` adds later. It also leaves out `-I.`, as this could be your whole home directory.

In a program, `use Devel::Pinpoint;` does the same for all that comes after it.

# LIMITATIONS

Run it with Perl 5.38 or later. Your program can still support older versions.

These messages have no mark:

- about the key of a hash, as in `$count{ $user->{plan} }`, and about a string with only a variable, as in `"$plan"`
- from functions such as `sort`, `split` and `mkdir`
- from a dereference in a string, from a `BEGIN` block, from a string `eval`, and from a thread

A program can notice the mark:

- `$@` contains it, so a test that compares all of `$@` fails.
- A `$SIG{__DIE__}` that was set before gets it, too, and has one more `caller`.
- A `$SIG{__WARN__}` or `$SIG{__DIE__}` that the program sets later replaces the one of this module, and there are no marks.

# SEE ALSO

- [perldiag](https://metacpan.org/pod/perldiag) explains the messages of Perl.
- [B::SourceMap](https://metacpan.org/pod/B%3A%3ASourceMap) tells where an operator is in the source. This module is built on it, as described in `docs/design.md`.

# LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

# AUTHOR

kobaken <kentafly88@gmail.com>
