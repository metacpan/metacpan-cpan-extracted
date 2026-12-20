[![Actions Status](https://github.com/tecolicom/App-ansisubstr/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/tecolicom/App-ansisubstr/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/App-ansisubstr.svg)](https://metacpan.org/release/App-ansisubstr)
# NAME

ansisubstr - substr command handling ANSI terminal sequences

# SYNOPSIS

    ansisubstr [ options ] OFFSET [ LENGTH [ REPLACEMENT ] ]
    ansisubstr [ options ] OFFSET LENGTH REPLACEMENT [ OFFSET LENGTH REPLACEMENT ... ]

    -c SPEC               color of the next REPLACEMENT
    -p, --pad             pad a short line with spaces up to OFFSET
        --splitwide=XY    characters for the halves of a split wide
                          character (default: ◖◗), or unicode names,
                          never not to split
    -h, --help
    -v, --version

# VERSION

Version 0.02

# DESCRIPTION

**ansisubstr** reads the standard input, and applies Perl's `substr`
to each line by the columns on the screen.  ANSI terminal sequences
take no columns and wide characters take two, and the colors of the
text are kept.

Without _REPLACEMENT_, the part of the line in the range is printed.
With _REPLACEMENT_, the line with the range replaced is printed, as
if a string was assigned to `substr`.  A _LENGTH_ of 0 inserts the
string.

    $ ansisubstr 4 0 X      insert X at column 4
    $ ansisubstr 4 2 X      replace columns 4 and 5 by X
    $ ansisubstr 4 2 ''     remove columns 4 and 5
    $ ansisubstr -10        the last 10 columns
    $ ansisubstr 0 -1       all but the last column

Extracting and removing columns are also done by [ansicut(1)](http://man.he.net/man1/ansicut) and
[ansicolrm(1)](http://man.he.net/man1/ansicolrm).  What is new here is inserting and replacing, and
counting columns from the end of the line.

The command takes no file argument, as [colrm(1)](http://man.he.net/man1/colrm) does not.

## Columns

Columns are counted from 0, following the rules of Perl's `substr`.

- A negative _OFFSET_ counts from the end of the line.
- Without _LENGTH_, or with an empty _LENGTH_ as `''`, the range
goes to the end of the line.  A negative _LENGTH_ leaves that many
columns at the end.

        $ echo abcdefgh | ansisubstr 5 '' XYZ
        abcdeXYZ

- If a part of the range is outside of the line, the part inside is
used.  If the whole range is outside, the line is printed as it is
when there is a _REPLACEMENT_, and an empty line is printed when
there is not.  With the **--pad** option, a line shorter than
_OFFSET_ is filled with spaces first.

A _REPLACEMENT_ beginning with `-` is put after `--`, as in
`ansisubstr 0 0 -- -x`.  Options may come before or after the
arguments.

## Multiple replacements

More than three arguments are taken as repeated sets of _OFFSET_,
_LENGTH_ and _REPLACEMENT_, and all of them replace.  Give `''` as
_REPLACEMENT_ to remove the range.

All the columns are counted in the original line.  The sets are
applied from the one starting at the rightmost column, so that a
replacement does not move the columns of the others.  Sets starting at
the same column are applied in the given order, so that the string
inserted later comes first; their order is up to the user.  A set
outside of the line is ignored.

    $ echo あいうえおかきくけこ | ansisubstr 4 0 '[' 8 0 ']'
    あい[うえ]おかきくけこ

    $ echo abcdefgh | ansisubstr 4 2 X 4 0 A
    abcdAXgh

## Wide characters

When an end of the range falls in the middle of a wide character, the
character is split into the left and right half, shown by `◖` (LEFT
HALF BLACK CIRCLE) and `◗` (RIGHT HALF BLACK CIRCLE), with the color
of the character.  The columns of the text outside of the range never
move, except by the difference in width of the replacement.
Use `--splitwide=never` not to split them.

    $ echo あいうえお | ansisubstr 5 3 XYZ
    あい◖XYZお

## Colors

The colors of the text, and other sequences such as OSC 8 hyperlinks,
are kept in the output.

- An extracted part begins with the colors in effect at the start of the
range, and ends with a reset.
- A _REPLACEMENT_ takes the colors of the text: the colors at the start
of the range, or for an insertion, the colors of the character before
it.  This is the same as [ansised(1)](http://man.he.net/man1/ansised).  The original colors are given
again after it.  Hyperlinks are not inherited.
- To color a _REPLACEMENT_, put **-c** _SPEC_ before it, or include
the sequences in it, for example by [ansiecho(1)](http://man.he.net/man1/ansiecho).  The color is
added to the inherited colors, so a red string put in a bold text is
bold and red.  Begin the spec with `Z` (reset), as `-c ZR`, to drop
the inherited colors.

        $ ansisubstr 4 0 -c R '>>'
        $ ansisubstr 4 0 "$(ansiecho -c R '>>')"

- The spaces filled by **--pad** have no color.

# OPTIONS

- **-c** _SPEC_

    Color the next _REPLACEMENT_ by _SPEC_, as the option of
    [ansiecho(1)](http://man.he.net/man1/ansiecho).  It is given for each _REPLACEMENT_, and is an error
    before other arguments.  See [Term::ANSIColor::Concise](https://metacpan.org/pod/Term%3A%3AANSIColor%3A%3AConcise) for the spec.

        $ ansisubstr 0 0 -c R '[' 4 0 -c B ']'

- **-p**, **--pad**

    If the line is shorter than a positive _OFFSET_, fill it with spaces
    up to _OFFSET_ before processing.

- **--splitwide**=_XY_

    Use the characters _X_ and _Y_ for the left and right half of a
    split wide character.  A single character is used for both.  This is
    the same as the option of [ansifold(1)](http://man.he.net/man1/ansifold).

    A value longer than two characters is evaluated as unicode names.
    Two names are separated by a comma.  A NO-BREAK SPACE, which looks
    like a space but is not removed by tools that trim spaces, is given
    as `--splitwide=NBSP`.

        --splitwide=NBSP
        --splitwide='LEFT HALF BLACK CIRCLE,RIGHT HALF BLACK CIRCLE'

    The value `never`, or an empty value as `--splitwide ''`, does not
    split wide characters.  A wide character on a boundary goes to the part after it, or to the
    part before it if that part has no other character, as by
    [ansicolrm(1)](http://man.he.net/man1/ansicolrm) without **--splitwide**.  The range moves by a column
    then.

        $ echo あいう | ansisubstr --splitwide=never 3 2 X
        あXう

- **-h**, **--help**
- **-v**, **--version**

# INSTALL

    $ cpanm App::ansisubstr

# BUGS

Each line is processed separately.  A color continued from the
previous line is not known, so a replacement in it is not colored.

A carriage return in the middle of a line is not handled.  The columns
after it are counted wrong, and the text around the range may be lost.

When a wide character with a modifier, as an emoji with a skin tone,
is split at an end of the range, the modifier is lost.

# SEE ALSO

[App::ansisubstr](https://github.com/tecolicom/App-ansisubstr)

[ansifold(1)](http://man.he.net/man1/ansifold), [ansicut(1)](http://man.he.net/man1/ansicut), [ansicolrm(1)](http://man.he.net/man1/ansicolrm), [ansiecho(1)](http://man.he.net/man1/ansiecho), [ansised(1)](http://man.he.net/man1/ansised)

[Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold), [Term::ANSIColor::Concise](https://metacpan.org/pod/Term%3A%3AANSIColor%3A%3AConcise)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright ©︎ 2026 Kazumasa Utashiro

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
