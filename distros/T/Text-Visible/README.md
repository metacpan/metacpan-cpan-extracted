[![Actions Status](https://github.com/tecolicom/Text-Visible/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/tecolicom/Text-Visible/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/Text-Visible.svg)](https://metacpan.org/release/Text-Visible)
# NAME

Text::Visible - visible symbols for invisible characters

# SYNOPSIS

    use Text::Visible;

    my $v = Text::Visible->new;          # the defaults of the table
    $v->set(ht => 1, sp => 'm');         # name => value
    $v->load_params('ht=1,sp=1', 'nl=s');  # strings of --visible options
    $v->repeat(qw(nl np));               # keep the character after its symbol
    print $v->convert($text);

    my %map = $v->map;                   # character => string shown
    my $re  = $v->regex;                 # class of the characters in %map

    $v->define(nbsp => { s => "\x{2423}" });   # change the table
    $v->alias(idesp => 'fwsp');                # another name

# VERSION

Version 0.01

# DESCRIPTION

**Text::Visible** shows invisible characters, control characters and
special spaces, as visible symbols.  It holds the table of the
characters and the symbols, reads a specification of what to show and
how, and converts text.  It is used by **cat-v** and **cdif**, so that a
character looks the same in both.

A symbol takes as many columns as the character it stands for: the
ideographic space (U+3000, two columns) is shown as `〼` (MASU MARK,
two columns), and a tab is expanded to the next tab stop with a tab
style.  Zero width space is the exception, shown in one column.

# CHARACTERS

    NAME    CODE      s  m  DEFAULT
    nul     \x00      ␀  ∅  m
    soh     \x01      ␁     s
    ...     ...       ...   s        (all C0 controls, as cat-v)
    bel     \x07      ␇  ⍾  s
    ht      \x09      ␉     t        (expanded with a tab style)
    nl      \x0a      ␊  ⏎  m
    np      \x0c      ␌  ⎘  m
    esc     \x1b      ␛  ↰  0
    sp      \x20      ␠  ·  m
    del     \x7f      ␡  ⌫  m
    nbsp    \x{a0}    ⍽     s
    nnbsp   \x{202f}  ⍽     s
    ensp    \x{2002}  ⍽     s
    emsp    \x{2003}  ⍽     s
    thinsp  \x{2009}  ⍽     s
    hairsp  \x{200a}  ⍽     s
    zwsp    \x{200b}  ⍽     s
    fwsp    \x{3000}  〼    s

Every character also has the kind `e`, its escape form (`\t`,
`\x01`, `\x{3000}`).  Use the **table** method for the whole table.

# VALUES

A value given to a name by **set** is one of these.

- `0`

    Not converted.

- `1`

    The default kind of the character; `s` when the default is `0`.

- `s`, `m`, `e`, and other letters or digits

    That kind of symbol; a kind the character does not have falls back to
    its default kind, then to `s`.

- `c`

    `^X` form for C0 controls; other characters are not converted.

- `t`

    For `ht`, expand tabs with the tab style.

- a Unicode name

    Given to **set**, a string of two or more characters that is the name
    of a Unicode character, such as `OPEN BOX`, gives that character.

- any other string

    Shown as it is.

# METHODS

- **new**(_table_ => _\\%table_)

    Make an object with its own copy of the table of the module, or of the
    table given.  Changes made by an object are not seen by others, nor by
    the module.

- **set**(_name_ => _value_, ...)

    Set values.  A value of two or more characters that is the name of a
    Unicode character (loosely matched: `open box`) gives that character.
    An unknown name is an error.

- **load\_params**(_string_, ...)

    Set values by strings of the form of [Getopt::EX::LabeledParam](https://metacpan.org/pod/Getopt%3A%3AEX%3A%3ALabeledParam), as
    given to a `--visible` option: `ht=1,sp=1`, `ht=sp=1`, `*=0`.
    `all` stands for every name, and a string without a name is for all
    of them: `load_params('s', 'm')` sets all to `s`, then to `m`.  An
    unknown name is an error.  Unicode names are not read here, as
    the `-c` option of **cat-v** does not read them.

- **setting**(_name_)

    The current value of a name.

- **reset**

    Set every name to `0` and clear the repeat list.

- **repeat**(_name_, ...)

    Put the character itself after its symbol, for the names given, so
    that `nl` still ends a line.  Without arguments, returns the list.

- **escape\_backslash**(_bool_)

    Show a backslash as `\\`, for the `e` kind.

- **colorize**(_code_)

    A function called with each symbol shown, returning the string to
    show in its place.

- **tabstyle**(_name_), **tabstop**(_n_), **tabhead**(_char_), **tabspace**(_char_)

    The tab style (default `needle`) and tab stop (default 8) used to
    expand tabs, and the characters that override the style.  A string of
    two or more characters is a Unicode name.  See [Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold).

- **tabstyles**

    Names of the tab styles (a function).

- **convert**(_text_)

    Return the text converted: characters replaced, then tabs expanded,
    if `ht` is `t` or `1`, so that the symbols are counted in the width.

- **map**, **regex**

    The characters converted and what they are shown as, and a pattern of
    these characters, for a program that converts the text itself.  Tabs
    that are expanded are not included.

- **names**, **table**

    The names of the characters, and a copy of the table: name => {
    code, default, s, m, e, ... }.

- **define**(_name_ => _\\%fields_), **undefine**(_name_)

    Add a character, or change the fields given of one; remove one.

- **alias**(_alias_ => _name_)

    Make another name for a character.  An alias is not in **names**, nor
    taken by `all` or a wildcard.

- **kind\_of**(_name_, _kind_)

    The symbol of a kind for a name.

# SEE ALSO

[App::cat::v](https://metacpan.org/pod/App%3A%3Acat%3A%3Av), [App::sdif](https://metacpan.org/pod/App%3A%3Asdif), [Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold),
[Getopt::EX::LabeledParam](https://metacpan.org/pod/Getopt%3A%3AEX%3A%3ALabeledParam)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright ©︎ 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
