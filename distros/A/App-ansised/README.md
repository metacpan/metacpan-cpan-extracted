[![Actions Status](https://github.com/tecolicom/App-ansised/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/tecolicom/App-ansised/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/App-ansised.svg)](https://metacpan.org/release/App-ansised)
# NAME

ansised - ANSI sequence aware stream editor

# SYNOPSIS

ansised \[ -n \] -e 's/pattern/replacement/flags' ... \[ file ... \]

ansised \[ -n \] 's/pattern/replacement/flags' \[ file ... \]

ansised -E \[ -n \] 's/pattern/replacement/flags' \[ file ... \]

    -e --expression=script   add the script
    -E --regexp-extended     use sed -E notation, by grapheme
    -n --quiet               suppress automatic printing
    -h --help                show help
    -v --version             show version

# VERSION

Version 0.01

# DESCRIPTION

**ansised** is a [sed(1)](http://man.he.net/man1/sed)-like stream editor for colored text.  It
edits the output of commands such as `git`, `grep` and `jq` run
with color, keeping the colors.  It currently supports only the
substitute command `s///`, with Perl regular expressions.

## Why not sed

Colored text has ANSI terminal sequences between the characters, and
[sed(1)](http://man.he.net/man1/sed) sees them as part of the text.  This causes three kinds of
problems.

- A pattern does not match

    In `git log --decorate`, `HEAD` and `->` are colored
    separately, so `HEAD -> ` is not in the text as it is.

        $ git log --oneline --decorate --color=always | sed 's/HEAD -> //'
        c1aaa8f (HEAD -> main) second

        $ git log --oneline --decorate --color=always | ansised 's/HEAD -> //'
        c1aaa8f (main) second

- An anchor does not work

    Each line of `grep --color=always` starts with a sequence, so `^`
    is not followed by the line number.

        $ grep -n --color=always foo file | sed 's/^[0-9]*://'
        1:foo
        2:bar foo

        $ grep -n --color=always foo file | ansised 's/^\d+://'
        foo
        bar foo

- Sequences are broken

    A pattern also matches inside the sequences.  Replacing `0` in the
    output of `jq -C` changes `^[[0m` to `^[[Xm`, which is not a color
    any more, and garbage is shown (ESC is shown as `^[` below).

        $ echo '{"id":10}' | jq -C -c . | sed 's/0/X/g' | cat -v
        ^[[1;39m{^[[Xm^[[1;34m"id"^[[Xm^[[1;39m:^[[Xm^[[X;39m1X^[[Xm^[[1;39m}^[[Xm

        $ echo '{"id":10}' | jq -C -c . | ansised 's/0/X/g' | cat -v
        ^[[1;39m{^[[0m^[[1;34m"id"^[[0m^[[1;39m:^[[0m^[[0;39m1X^[[0m^[[1;39m}^[[0m

**ansised** matches the pattern against the text with the sequences
removed, so it matches text whose color changes in the middle, and it
never matches a part of a sequence.  The text outside the matched
range, including the sequences, is left unchanged.

    $ printf '\e[31m日本\e[m語\n' | ansised 's/日本語/X/'
    ^[[31mX^[[m

[sed(1)](http://man.he.net/man1/sed) has other problems with non-ASCII text, such as combining
characters and display width.  See ["PROBLEMS OF SED"](#problems-of-sed).

## Sequences around the matched text

Sequences inside the matched range are not removed.  They are put
right after the replacement, so that the color state after the range
stays the same as before.  A sequence at the start of the range is
put before the replacement, so the replacement is shown in the color
of the first matched character.

    $ printf '\e[31mfoo\e[m bar\n' | ansised 's/foo bar/X/'
    ^[[31mX^[[m

A zero-length match inserts the replacement before the sequences at
that position, except at the end of the text, where it is inserted
after them.

    $ printf '\e[31mfoo\e[m\n' | ansised 's/^/> /'
    > ^[[31mfoo^[[m

    $ printf '\e[31mfoo\e[m\n' | ansised 's/$/!/'
    ^[[31mfoo^[[m!

    $ printf '\e[31mfoo\e[m\n' | ansised 's/\b/|/g'
    |^[[31mfoo^[[m|

## Colors of the matched text

`$&` and `$1`, `$2` ... (`&` and `\1` ... with **-E**) keep the
colors of the text they hold.  Each of them is shown in its own
colors, and the rest of the replacement goes back to the color of the
first matched character.  So swapping colored fields keeps their
colors.

    $ printf '\e[35mfile.c\e[m:\e[32m12\e[m: text\n' |
        ansised 's/^(.*?):(\d+):/$2 $1:/'
    ^[[35m^[[m^[[32m12^[[m^[[35m file.c:^[[m text

When the replacement contains sequences, the colors at the end of the
matched range are given again after it, so the colors given in the
replacement do not change the text after it.  A color left open in the
replacement ends there.

    $ printf 'a\e[1mxb\e[m\n' | ansised 's/x/\e[7m$&\e[m/'
    a^[[1m^[[7mx^[[m^[[m^[[1mb^[[m

Named captures (`$+{name}`), `$+` and `$^N` are not colored.  With
the `e` flag, the captures are not colored either, so that they can
be used in an expression such as `length($1)`.  Neither are they when
the replacement converts case by `\U`, `\L`, `\u`, `\l`, `\F` or
quotes by `\Q`, which would change the sequences.

The sequences are recognized by the regular expressions of
[Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold): CSI sequences, such as SGR for color, and control
strings, such as OSC 8 hyperlinks.

## Characters and graphemes

As in Perl, `.` matches a single code point.  Use `\X` to match a
grapheme cluster, such as a character followed by combining characters
or an emoji ZWJ sequence.

    $ printf 'é\n' | ansised 's/^./$&$&/'
    eé

    $ printf 'é\nが\n' | ansised 's/^\X/$&$&/'
    éé
    がが

Other constructs, such as `[^ ]` and `\w`, also match a single code
point.  To handle every character as a grapheme cluster, use the **-E**
option described in ["EXTENDED REGULAR EXPRESSIONS"](#extended-regular-expressions).

# OPTIONS

- **-e** _script_, **--expression**=_script_

    Add the script.  This option can be repeated, and the scripts are
    applied to each line in the given order.  If no **-e** option is given,
    the first argument is taken as the script.

- **-E**, **--regexp-extended**

    Use the notation of `sed -E` instead of Perl, and match by grapheme
    cluster.  This option applies to all scripts.  See
    ["EXTENDED REGULAR EXPRESSIONS"](#extended-regular-expressions).

- **-n**, **--quiet**

    Do not print the line automatically.  Use with the `p` flag.

- **-h**, **--help**

    Show help.

- **-v**, **--version**

    Show version.

# SCRIPT

    s/pattern/replacement/flags

Any character other than alphanumerics, white spaces and backslash can
be used as the delimiter instead of `/`.  The delimiter can be
included in the pattern and the replacement by preceding it with a
backslash.  Bracketing delimiters like `s{...}{...}` are not
supported.

The pattern is a Perl regular expression.  The replacement is treated
as a Perl double-quoted string, so `$1`, `$&`, `\U` and `\e` can
be used in it.  Unlike [sed(1)](http://man.he.net/man1/sed), `\1` and `&` are not special.
Write `\$` and `\@` to include `$` and `@` literally; otherwise
they are interpolated as variables, and `s/a/user@host/` produces
`user`.

    $ echo foo bar | ansised 's/(\w+)/\U$1/g'
    FOO BAR

Flags are:

- `g`

    Replace all matches.

- `i`, `m`, `s`, `x`

    Same as Perl's regular expression modifiers.

- `e`

    Evaluate the replacement as a Perl expression.

- `p`

    Print the line when the substitution was made.

Input is processed line by line, and the text is decoded as UTF-8.  A
line which is not valid UTF-8 is printed as is without substitution,
with a warning.

# EXTENDED REGULAR EXPRESSIONS

With the **-E** option, the script is written in the notation of
`sed -E`, that is POSIX extended regular expressions, and a
character means a grapheme cluster.

    $ printf 'é\nが\n' | ansised -E 's/^./&&/'
    éé
    がが

    $ printf 'café!\n' | ansised -E 's/[[:alpha:]]+/<&>/'
    <café>!

A literal character matches only when it is not followed by
combining characters, so `e` does not match a part of "é".

    $ printf 'é\n' | ansised -E 's/e/X/'
    é

## Pattern

- `.`

    Any grapheme cluster.

- `[abc]`

    A grapheme cluster which is one of the listed characters.

- `[a-z]`, `[[:alpha:]]`

    A grapheme cluster whose first character is in the range or the
    class.  The 12 classes of POSIX are available.

- `[^...]`

    A grapheme cluster which does not match `[...]`.

- `\w \W \s \S`

    A grapheme cluster whose first character is (not) a word character, or
    a space.

- `\b \B \< \>`

    Word boundary, not a word boundary, start and end of a word.

- `^ $`

    Start and end of the line.

- `( ) | * + ? {n} {n,} {n,m} {,m}`

    Group, alternative and repetition.  `a*?` and `a++` are repetitions
    of a repetition, not Perl's non-greedy and possessive quantifiers.

- `\1` ... `\9`

    Back reference to a group closed before it.

- `\n \t`

    Newline and tab.

Other characters preceded by a backslash mean the character itself,
and a backslash followed by another alphanumeric character is an error.
In a bracket expression, a backslash is an ordinary character, except
for `\n` and `\t`.  The delimiter preceded by a backslash is
treated as the delimiter character, which may be special: in
`s|a\|b|X|`, `|` is an alternative, as in [sed(1)](http://man.he.net/man1/sed).  The delimiter
in a bracket expression is an ordinary character, so `s/[/]/X/`
replaces a slash.

## Replacement

- `&`, `\0`

    The matched text.

- `\1` ... `\9`

    The text matched by the group.

- `\U \L \u \l \E`

    Case conversion, as in GNU sed.

- `\n \t`

    Newline and tab.

Other characters preceded by a backslash mean the character itself.
`$` and `@` are ordinary characters.

    $ echo foo bar | ansised -E 's/(\w+) (\w+)/\2 \1/'
    bar foo

    $ echo user | ansised -E 's/.+/&@host/'
    user@host

## Flags

`g`, `i`, `I` and `p`.  `i` and `I` are the same.

## Differences from sed

- In alternatives, the first matching one is used, as in Perl, while
POSIX requires the longest match.
- A number flag like `s/a/b/2`, the `M` and `e` flags, and an empty
pattern meaning the last regular expression are not supported.
- Bracket expressions `[.ch.]` and `[=e=]` are not supported.

# PROBLEMS OF SED

This section summarizes how the standard [sed(1)](http://man.he.net/man1/sed) handles non-ASCII
text and ANSI terminal sequences.  The results were observed with the
following implementations in `ja_JP.UTF-8` locale.

- BSD sed (`/usr/bin/sed` on macOS)
- GNU sed 4.10 (installed as `gsed`)

Both implementations behave the same unless otherwise noted.

## A character is a code point, not a grapheme

In a UTF-8 locale, both implementations treat a multi-byte character
as a single character.  `.` matches one Japanese character, and the
`y` command and character ranges like `[ぁ-ん]` work as expected.

    $ echo 日本語テキスト | sed 's/./[&]/g'
    [日][本][語][テ][キ][ス][ト]

This depends on the locale.  In `C` locale, text is processed byte by
byte, and `.` matches a part of a multi-byte character.

    $ echo 日本語テキスト | LC_ALL=C sed 's/^.../X/'
    X本語テキスト

However, the unit of a character is a Unicode code point, not a
grapheme cluster which is perceived as a single character.  So a
character made of multiple code points is broken apart.

Combining characters are separated from their base characters.  The
input below is "e" + COMBINING ACUTE ACCENT, and "か" + COMBINING
KATAKANA-HIRAGANA VOICED SOUND MARK.

    $ printf 'é が\n' | sed 's/\([^ ]\)/[\1]/g'
    [e][́] [か][゙]

Duplicating the first character duplicates only the base character.
It would be "éé" and "がが" if processed by grapheme.

    $ printf 'é\nが\n' | sed 's/^./&&/'
    eé
    かが

Emoji ZWJ sequences, which join multiple emoji by ZERO WIDTH JOINER,
are broken into code points as well.

Modifier letters like ʰ (U+02B0) and ˈ (U+02C8) have no problem,
because they are independent characters.  They are included in
`[[:alpha:]]`.

## Normalization forms are distinguished

An accented character has a precomposed form (NFC) and a decomposed
form (NFD).  For example, "é" is a single code point U+00E9 in NFC,
and two code points "e" + U+0301 in NFD.  **sed** does not normalize,
so NFC and NFD do not match each other even if they look the same.

    $ printf 'café\n' | sed $'s/é/X/'
    café

In NFD text, `.` matches only the combining character, and
`[[:alpha:]]` does not include the combining character.

    $ printf 'café\n' | sed 's/.$/X/'
    cafeX

    $ printf 'café!\n' | sed 's/[[:alpha:]]*/<&>/'
    <cafe>́!

This can be a real problem, because the macOS file system may return
file names in NFD.

The POSIX equivalence class `[[=e=]]` did not match "é" in either
implementation in this environment.

    $ printf 'e é é\n' | sed 's/[[=e=]]/X/g'
    X é X́

Case-insensitive matching with the `I` flag works for non-ASCII
characters, in both NFC and NFD.

## No notion of display width

**sed** counts characters, not the width on the screen.  There is no
way to specify a position by screen column when the text contains wide
characters.  For example, `.{2}` means two characters, which may
occupy two to four columns.

    $ echo 日本語 | sed -E 's/.{2}$/X/'
    日X

## ANSI terminal sequences

**sed** does not know about ANSI terminal sequences, and treats them as
ordinary characters.  So a pattern does not match text interrupted by
a sequence (ESC is shown as `^[`).

    $ printf '\e[31m日本\e[m語\n' | sed 's/日本語/X/'
    ^[[31m日本^[[m語

And a pattern may match a part of a sequence and corrupt it.

    $ printf '\e[31m3\e[m\n' | sed 's/3/X/'
    ^[[X1m3^[[m

## Differences between implementations

- Invalid byte sequence

    BSD sed stops with an error when the input contains a byte sequence
    invalid in the current locale, even if the pattern does not touch it.
    GNU sed passes such bytes through, and `.` does not match them.

        $ printf 'a\xffb\n' | /usr/bin/sed 's/b/B/'
        sed: RE error: illegal byte sequence

        $ printf 'a\xffb\n' | gsed 's/b/B/' | od -c
        0000000    a 377   B  \n

    The same happens when Latin-1 encoded text is processed in a UTF-8
    locale.  With a matching locale like `LC_ALL=en_US.ISO8859-1`, both
    implementations treat each byte as a character.

- Case conversion

    GNU sed supports `\L`, `\U`, `\l` and `\u` in the replacement,
    and they work for non-ASCII characters (in NFD too).  BSD sed does
    not support them.

        $ echo 'ÄÖÜ Ω' | gsed 's/.*/\L&/'
        äöü ω

        $ echo 'ÄÖÜ Ω' | /usr/bin/sed 's/.*/\L&/'
        LÄÖÜ Ω

- `l` command

    The `l` command of BSD sed prints multi-byte characters as they are,
    while GNU sed prints them in octal escapes.

        $ echo 日本 | /usr/bin/sed -n l
        日本$

        $ echo 日本 | gsed -n l
        \346\227\245\346\234\254$

# BUGS

`\e(B`, which `tput sgr0` prints before `\e[m`, is not recognized
as a sequence, and is treated as ordinary characters.  So
`s/B/X/` corrupts it to `\e(X`.

Only the `s` command is implemented.

Each line is processed separately.  A color continued from the
previous line is not known, so it may be reset where the colors are
given again after a replacement with sequences.

# SEE ALSO

[sed(1)](http://man.he.net/man1/sed)

[Text::ANSI::Sed](https://metacpan.org/pod/Text%3A%3AANSI%3A%3ASed)

[Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold), [Text::ANSI::Fold::Util](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold%3A%3AUtil)

[App::ansicolumn](https://metacpan.org/pod/App%3A%3Aansicolumn), [App::ansifold](https://metacpan.org/pod/App%3A%3Aansifold)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
