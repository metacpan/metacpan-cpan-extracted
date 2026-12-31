[![Actions Status](https://github.com/tecolicom/App-nup/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/tecolicom/App-nup/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/App-nup.svg)](https://metacpan.org/release/App-nup)
# NAME

nup - n-up, multi-column paged output for commands and files

# VERSION

Version 2.08

# SYNOPSIS

    nup [ options ] file ...
    nup -e [ options ] command ...

     -h  --help             show help
         --version          show version
     -d  --debug            debug level (repeatable)
     -n  --dryrun           dry-run mode
     -e  --exec             execute command mode
         --alias=CMD=OPTS   set command alias
     -V  --[no-]parallel    each file in a column, the next one on the right
     -D  --document         document mode (default: on)
         --paginate         divide the columns of -V into pages
     -F  --no-paginate      disable page mode
     -A  --auto-paginate    auto disable page mode for single column
     -L  --lateral          each file in a row, the next one below
     -H  --filename[=path]  file name, or path, on border (default: on)
     -C  --pane=#[,#]       number of columns, and rows (e.g., 2,2)
     -1 .. -9               same as -C1 .. -C9
     -P  --page=#           page height in lines
     -S  --pane-width=#     pane width (default: 85)
     -w  --width=#          output width
    --ac --column-opts      options for ansicolumn
    --bs --border-style=#   border style (default: heavy-box)
    --ls --line-style=#     line style (none/truncate/wrap/wordwrap)
         --runin=#          run-in width for line breaking
         --runout=#         run-out width for line breaking
         --runlen=#         set both run-in and run-out
         --boundary=#       fold boundary: word, space or none
    --cm --colormap=#       color mapping (LABEL=COLOR)
         --[no-]page-number page number on border (default: on)
         --textconv[=EXT]   textconv for non-text files
    --hi --highlight[=#]    syntax highlight of files (default: on)
         --no-highlight     disable syntax highlight (--no-hi)
         --pager=#          pager command (empty to disable)
         --no-pager         disable pager
     -T  --device=#         output device: tty, pdf, or a paper for PDF
                            (e.g., a4, a4p, a3l)
     -o  --output=FILE      output file (PDF when it ends with .pdf)
         --pdf-opts=#       options for ansi2pdf (e.g., "-l 80")
         --geometry         print the size of the device and the panes
         --white-board      black on white board
         --black-board      white on black board
         --green-board      white on green board
         --slate-board      white on dark slate board

# DESCRIPTION

**N-up** (command: `nup`) is a multi-column paged output tool.
It provides a convenient way to view files or run commands in
n-up layout using the [App::optex::up](https://metacpan.org/pod/App%3A%3Aoptex%3A%3Aup) module through `optex`.

<div>
    <p><img width="1000" src="https://raw.githubusercontent.com/tecolicom/App-nup/main/images/nup.png"></p>
</div>

`nup` automatically detects the mode based on the first argument:
if it is an existing file, n-up file view mode is used; if it is an
executable command, n-up command mode is used.  Use `-e` option to
force command mode when needed.

In file view mode, the options of `nup` can be given after the file
names as well as before them:

    nup file1.txt file2.txt -C2

Options of [ansicolumn](https://metacpan.org/pod/ansicolumn) that `nup` does not provide are given by
`--ac` (`--column-opts`), which works in command mode too:

    nup -C2 --ac --tabstop 4 -- file1.txt file2.txt

In command mode, the arguments after the command name are those of the
command, and `nup` does not look at them.

Up to version 1.x, the arguments after the first file name were given
to `ansicolumn` as they were; give them by `--ac` now.

# LAYOUT

There are three ways to lay out the files.  The number of files makes no
difference: one file, the standard input and the output of a command are
laid out as each of the files is.

## Pages

A file is divided into pages, which fill the width of the screen and go
on below.  The next file starts below it, on a new row.

    nup a b c

        a1 a2
        a3
        b1 b2
        c1 c2
        c3

## A row for each file: -L

With `-L` (`--lateral`), all the pages of a file are in one row, as
high as the screen.  Scroll sideways to read on.  The next file is
below.

    nup -L a b c

        a1 a2 a3 ->
        b1 b2
        c1 c2 c3 ->

With the number of rows, as `-C3,2`, the screen shows as many files,
one above another, and they are scrolled sideways together: a text and its
translation, or two versions of a book, can be read on one screen.

    nup -L -C3,2 alice.en.txt alice.ja.txt

## A column for each file: -V

With `-V` (`--parallel`), a file is one column, as long as the file,
not divided into pages.  Scroll down to read on.  The next file is on the
right.  It is good for comparing files, as a text and its translation.

    nup -V a b c

        a  b  c  ->
        |  |  |
        v  v  v

With `--paginate`, the columns are divided into pages, as high as the
screen, and it is `-L` with the rows and the columns exchanged.

    nup -V --paginate a b c

        a1 b1 c1 ->
        a2 b2 c2
        a3    c3

## The names and the numbers

The name of the file is at the left of the top border, when there is more
than one, and the page number at the right.  A triangle on each side
tells where there is more: those of the name are for above and below,
and those of the number for the left and the right.  It is filled when
there is a page or a file in that direction, and open at the end.

    ▴ file ▿              ◂ 2/12 ▸

Without pages (`-V`), the number is that of the file.

## The keys of less

`j` and `k` move down and up, and `h` and `l` to the left and the right,
by a page or a file.  See ["Keys"](#keys) for all.

# OPTIONS

## General Options

- **-h**, **--help**

    Show help message.

- **--version**

    Show version.

- **-d**, **--debug**

    Show what is decided, on stderr, as `debug: key=value ...`, and the
    elements of a list one a line, as `up_opts: '...'`.  It can be
    repeated for the level.  At level 1, `nup` tells the arguments after
    `NUP_OPTS` and the startup file, the mode and why, the files or the
    command and its alias, textconv, the highlighter and whether its
    command is found, the layout of the files and the pages, `LESS`, and
    the options for [App::optex::up](https://metacpan.org/pod/App%3A%3Aoptex%3A%3Aup); and [App::optex::up](https://metacpan.org/pod/App%3A%3Aoptex%3A%3Aup) tells the
    size of the screen and where it comes from, the panes, the pages, the
    pager and the keys for `less`, the style of the highlight for the
    background, and the options for `ansicolumn`.  At level 2 (`-dd`),
    the command lines too.

- **-n**, **--dryrun**

    Print the command, quoted for the shell, without running it.  With
    `-d` (`-dn`), the pipeline which [App::optex::up](https://metacpan.org/pod/App%3A%3Aoptex%3A%3Aup) makes, one
    command a line, is printed after it, with what both decide, and
    nothing else is run.

- **-e**, **--exec**

    Force command execution mode. Normally the mode is auto-detected,
    but use this option when you want to execute a file as a command.

- **--alias**=_NAME_=_CMD_ _OPTS_...

    Define command alias. When a command matches _NAME_, it is replaced
    by _CMD_ with specified _OPTS_.  This can be used to add default
    options or to substitute a different command.
    Multiple `--alias` options can be specified.

    Default aliases:

        bat     bat --style=plain --color=always
        batcat  batcat --style=plain --color=always
        mdcat   mdcat --ansi
        rg      rg --color=always
        tree    tree -C

    Example:

        nup --alias='grep=ggrep --color=always' grep pattern file

- **-V**, **--**\[**no-**\]**parallel**

    Show each file in a column of its own, and the next one on the right.
    See ["LAYOUT"](#layout).

    The screen shows as many columns as fit, but no more than the files, or
    the number given by `-C`, and the others are seen by scrolling sideways.
    The files are not divided into pages, unless `--paginate` is given.
    `-L` makes no difference.

    With `-o` and `-T`, which are not scrolled, the files which do not fit
    are below.

    `--no-parallel` turns it off when it is in `NUP_OPTS`:

        export NUP_OPTS=-V

- **-D**, **--document**

    Enable document mode for ansicolumn.  This mode is optimized for
    viewing documents with n-up page-based layout.  Enabled by default.
    Use `--no-document` to disable.

- **-F**, **--**\[**no-**\]**paginate**

    `-F` or `--no-paginate` disables page mode: the entire content is split
    evenly across columns.  Page mode is the default, but for `-V`, whose
    columns are divided into pages by `--paginate`.

- **-A**, **--auto-paginate**

    Automatically disable page mode when only one column fits the
    terminal.  This is useful when using `nup` as `MANPAGER`,
    where single-column page splitting wastes space.  Pages with rows
    (`-C1,2`) are kept.  The border is not drawn
    then (`none`), unless `--bs` is given, and the text takes the whole width.

    It does nothing for more than one file: the border, which has the name
    of each file, is kept, and so are the pages.

- **-L**, **--lateral**

    Put all the pages of a file in one row, however wide it becomes, and the
    next file below.  See ["LAYOUT"](#layout).

    The screen shows the same number of panes as without this option:
    as many as fit, or the number given by `-C`.  With `-C4`, four
    pages are on the screen at a time, each a quarter of it wide.

    The triangles on the sides of the page number are the `%L` and `%R` of the `--label` option
    of `ansicolumn`; give other marks by its `--mark`
    (`--ac --mark RIGHT=>> --mark RIGHT_END= --`).

    When the pager is `less`, `nup` adds
    `-S --shift=_N_ --rscroll=-` to it, where _N_ is the width of
    a pane: the lines are not wrapped, and the right and left arrow keys
    move by one page.  See ["Keys"](#keys) for the keys.

    The options are added to `NUP_PAGER`, `NUP_PAGE_PAGER` and
    `--pager` as well when the command is `less`; another pager is used
    as it is, and has to be told not to wrap the lines.

    See ["LESS INTEGRATION"](#less-integration) for what works with the versions of
    `less`, and for the build of `less` in tecolicom/tap, with which
    the screens are the same as without `-L`.

        nup -L man perlfunc
        nup -L -C4 README.md
        nup -L -C3,2 alice.en.txt alice.ja.txt

    With rows (`-R`, `-C3,2`, `-G`), a row is as high as the screen
    divided by the number of them, and the screen shows as many files.
    One file takes one of them.

    With `--no-paginate` and one input, which has nothing to put on the
    right, and with `-o`, which writes the pages as without it, this
    option is ignored.  It cannot be used with PDF output (`-T`).
    With `-A`, when only one column fits and no rows are given, it is turned off, and the
    page mode as well (`MANPAGER='nup -A -L'`).  The pages are laid out
    once, for the height of the terminal at that time.

- **-H**, **--**\[**no-**\]**filename**\[=**name**|**path**\]

    Show the name of each file at the left of the top border, when there is
    more than one: once for a page, or on each pane with `-V` and `-L`.  It is the name without the directories; `--filename=path`
    shows the path as it is given.  Enabled by default.  Use
    `--no-filename` to disable.

    With a border style without the top line, as `frame:bc`, the paths are
    in a line above the files side by side, and not shown otherwise.

    The triangles on the sides of the name are for the pages and the files
    above and below.  They are the `%U` and `%D`
    of the `--label` option of `ansicolumn`; give other marks by its
    `--mark`.  They are not put with `-o` and `-T`.

## Layout Options

- **-C** _C_\[,_R_\], **--pane**=_C_\[,_R_\]

    Set the number of columns (panes), and the number of rows when it is
    given after a comma.  For example, `-C2` creates 2 columns, and
    `-C2,3` creates 2 columns and 3 rows.

- **-1** .. **-9**

    Same as `-C1` .. `-C9`: `-2` creates 2 columns, as `pr -2` does.

- **-R** _N_, **--row**=_N_

    Set the number of rows.
    This option is kept for compatibility and may be removed in the
    future.

- **-G** _CxR_, **--grid**=_CxR_

    Set grid layout.  `-G2x3` is equivalent to `-C2,3`.
    This option is kept for compatibility and may be removed in the
    future.

- **-P** _N_, **--page**=_N_

    Set the page height in lines.  With `-V`, it is used with
    `--paginate`.

- **-S** _N_, **--pane-width**=_N_

    Set the pane width in characters. Default is 85.

- **-w** _N_, **--width**=_N_

    Set the width of the output in characters, in place of that of the
    terminal: the panes are made in it as in the terminal, and with `-L`,
    a pane is this width divided by the number of panes.  The pager
    still scrolls by the screen of the terminal.  When no terminal is
    available, the `COLUMNS` environment variable gives the width as
    well; see ["Terminal Size"](#terminal-size).

- **--ac** _OPTIONS_ ... **--**, **--column-opts** _OPTIONS_ ... **--**

    Give other options to [ansicolumn](https://metacpan.org/pod/ansicolumn).  The arguments up to `--` are
    taken as they are, and the `--` is removed:

        nup --column-opts --tabstop 4 -s : -- file
        nup --column-opts --tabstop 4 -- man nup

    The options after the `--` are those of `nup` again.  To end the
    options there, give another `--`.  A single option can be given
    without `--` as `--column-opts=--tabstop=4`.

## Style Options

- **--bs**=_STYLE_, **--border-style**=_STYLE_

    Set the border style. Default is `heavy-box`, and `none` with
    `-A` in one column.  A style may be followed by the parts to draw,
    as `frame:bc` (the bottom line and the lines between the panes); see [ansicolumn(1)](https://metacpan.org/pod/App%3A%3Aansicolumn).
    The margin between the border and the text is not a part of the style:
    give `--inset` to **ansicolumn**, as `--ac=--inset=0` for no margin.

- **--ls**=_STYLE_, **--line-style**=_STYLE_

    Set the line style. Available: `none`, `truncate`, `wrap`, `wordwrap`.

- **--runin**=_N_, **--runout**=_N_, **--runlen**=_N_

    Set the run-in and run-out widths that [ansicolumn](https://metacpan.org/pod/ansicolumn) uses for line
    breaking (kinsoku) when it folds long lines.  `--runlen` sets both.
    They are given to ansicolumn after the values in `~/.ansicolumnrc`,
    so they take precedence.  Without them, ansicolumn uses the values in
    `~/.ansicolumnrc`, or 2.

- **--boundary**=`word`|`space`|`none`

    Set where [ansicolumn](https://metacpan.org/pod/ansicolumn) may break a line when it folds long lines, as
    its `--boundary` option: `word` does not break inside an
    alphanumeric word, `space` not inside a sequence of non-space
    characters, and `none` breaks anywhere.  Like `--runin`, it is
    given to ansicolumn after `~/.ansicolumnrc`.  Without it, ansicolumn
    uses the value in the rc file, or `word` in document mode.

- **--cm**=_SPEC_, **--colormap**=_SPEC_

    Set color mapping. Specify as `LABEL=COLOR` (e.g., `--cm=BORDER=R`).
    Available labels: `TEXT`, `BORDER`.

- **--**\[**no-**\]**page-number**

    Show page number on the top border of each column, at the right, with
    the number of all the pages, as `3/12`.  With a border style without
    the top line, as `frame:bc`, it is in the middle of the bottom line.
    Enabled by default.  Use
    `--no-page-number` to disable.

- **--white-board**, **--black-board**, **--green-board**, **--slate-board**

    Predefined color schemes for board-style display.

## Text Conversion

- **--textconv**\[=_EXT,..._\]

    Enable text conversion for non-text files using
    [App::optex::textconv](https://metacpan.org/pod/App%3A%3Aoptex%3A%3Atextconv).  When any of the specified file extensions
    are found in the arguments, the `textconv` module is loaded to
    convert them to text before display.

    Default extensions:
    `pdf,docx,docm,pptx,pptm,xlsx,xlsm,jpg,jpeg`.

    Use `--textconv=none` to disable.

- **--hi**, **--highlight**\[=_NAME_\], **--no-highlight**

    Color the source files by their syntax in file view mode.  Enabled
    by default, and done when the command of the highlighter and
    [Text::ANSI::Highlight::IO](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AHighlight%3A%3AIO) are installed; nothing changes without
    them.
    `ansicolumn` reads each file through the highlighter, with the language
    told from the name of the file, or from the first line of a script.
    In a Markdown file, the code in a fence is colored by the language of
    the fence.
    A file whose language is not known is shown as it is, and so is a
    file which has ANSI sequences already.  The file names in the headers
    are not changed.

    _NAME_ is the highlighter:

        pandoc                 pandoc, by its ansi writer (default)
        sourcehighlight, gnu   source-highlight of GNU Source-highlight,
                               the colors of less
        skylighting, sky       the skylighting command

        brew install pandoc
        brew install source-highlight
        brew install skylighting

    A style of the highlighter can be given after the name and a colon,
    a name of its own or a file: `--highlight=pandoc:haddock`,
    `--hi=gnu:esc256`.  Without it, the style is that of
    [Text::ANSI::Highlight](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AHighlight) for the background: `ajisai` on a light
    one, and `hydrangea`, `ajisai` in light colors, on a dark one, which
    is told by `TERM_BGCOLOR`.  See ["STYLES" in Text::ANSI::Highlight](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AHighlight#STYLES).

    Set the one to use in `NUP_OPTS`:

        export NUP_OPTS=--highlight=sourcehighlight

    Use `--no-highlight` to disable.  `--hi` is the short name of the
    option, and `sky` and `gnu` are those of the highlighters:
    `--hi=gnu`, `--no-hi`.

## Pager Options

- **--pager**=_COMMAND_

    Set the pager command. Default is `NUP_PAGER` or `less +Gg`.
    When page mode is active, `NUP_PAGE_PAGER` takes precedence over
    `NUP_PAGER`.
    It is not active with `-V`, unless `--paginate` is given.
    The `PAGER` variable is not used to avoid an infinite loop when
    `PAGER` is set to `nup`.
    `+Gg` makes `less` read all input before displaying, so that the
    percentage works; see ["LESS INTEGRATION"](#less-integration) for the settings of
    `less`.

    `less` stays until `q` is typed, also when the output fits on one
    screen.  Give it `-F` (`--quit-if-one-screen`) to end then:

        export NUP_PAGER="less -F +Gg"

    Use `--pager=` (empty) or `--no-pager` to disable pager.

- **--no-pager**

    Disable pager.

## PDF Output

- **-T** _DEVICE_, **--device**=_DEVICE_

    Set the device to show the output on.  The default is `tty`, the
    terminal.  Any other device is a paper, and the output is printed to
    PDF by `ansi2pdf`, instead of being shown on the terminal.

    The name of a paper is the one for the `-p` option of `ansi2pdf`,
    such as `a4`, `a3`, `b5` or `letter`.  A paper is used in
    landscape orientation.  The letter `p` or `l` after the name gives
    the orientation: `a4p` is A4 in portrait, and `a4l` is A4 in
    landscape.  The device `pdf` is the default paper of `ansi2pdf`, A4.

        nup -T a4 man nup > nup.pdf     # A4, landscape
        nup -T a4p -C1 man nup | lpr    # A4, portrait

    A sheet of paper takes the place of the terminal, and `ansi2pdf`
    takes the place of the pager.  The size of a sheet in columns and
    lines is asked to `ansi2pdf`, the output is formatted for that size
    in the same way as for a terminal, and each screen is printed on a
    sheet as it is.  The default is a landscape A4 sheet of 60 lines,
    which has room for two panes of the default width.

- **-o** _FILE_, **--output**=_FILE_

    Write the output to _FILE_.  When the name ends with `.pdf`, the
    output is PDF without `-T` as well.

        nup -o nup.pdf man nup          # A4, landscape
        nup -T a3 -o nup.pdf man nup    # A3, landscape

    Otherwise, what is shown on the terminal is written to the file as it
    is, with the ANSI sequences and in the size of the terminal, and the
    pager is not used.  `-T tty` does so for a name ending with `.pdf`
    as well.

        nup -o nup.txt man nup          # the same as --no-pager > nup.txt

- **--geometry**

    Print the kind and the size of the device, and the panes and the
    border in them, as `key=value` separated by spaces, and exit.  No
    file is read and no command is run.

        $ nup -T a4p --geometry
        device=pdf width=100 lines=60 panes=1 top=1 bottom=1 left=1 center=2 right=1 inset=1,1 span=96 height=60
        $ nup -o nup.pdf -P 80 --geometry
        device=pdf width=275 lines=80 panes=3 top=1 bottom=1 left=1 center=2 right=1 inset=1,1 span=87 height=80

    `device` is `tty` or `pdf`, and `width` and `lines` are the size
    of the device in columns and lines.  `panes` is the number of the
    panes in a row.  The rest are told by **ansicolumn --ask-geometry**
    (see [ansicolumn(1)](https://metacpan.org/pod/App%3A%3Aansicolumn)), with the options which **nup**
    gives to it: the lines of the top and the bottom of the border
    (`top`, `bottom`), the columns of the lines on its left and right
    edges and between the panes (`left`, `right`, `center`), the margin
    on the left and the right of the text (`inset`), the width of a pane
    inside them (`span`) and the height of a page (`height`).
    They are not printed with an **ansicolumn** without the option.

    For a paper, the size is that of a sheet, which follows `-T`, `-o`,
    `-P`, `-w`, the number of rows and `--pdf-opts`.  For the terminal,
    it is the size of the terminal, or the width given by `-w`, and in
    herdr, with **less** on the alternate screen, the column more which
    **nup** uses there: it is the size for the output to the terminal.  This
    is for a program that formats text before giving it to `nup`, as
    [mdee(1)](https://metacpan.org/pod/App%3A%3Amdee) does.

- **--pdf-opts**=_OPTIONS_

    Give other options to `ansi2pdf`, such as the number of lines on a
    sheet, the margin and the fonts.  They are given after the paper, so
    they take precedence.

        nup -o nup.pdf --pdf-opts='-l 80 -m 15' man nup

The `-P` option sets the number of lines of a page for PDF as well:
a sheet has that many lines for each row.  The `-w` option sets the
number of columns of a sheet.  The font size follows them, and the one
that is not given is decided to fill the sheet.  With neither of them, a
sheet has 60 lines.

    nup -o nup.pdf -P 80 man nup         # 80 lines on a sheet
    nup -o nup.pdf -C2,2 -P 40 man nup   # 2x2 pages of 40 lines
    nup -o nup.pdf -C3 -w 300 file       # 300 columns on a sheet

## Terminal Size

The terminal size is taken from the controlling terminal
(`/dev/tty`).  When it is not available, as when `nup` is run
without a terminal, the `COLUMNS` environment variable gives the
width (default 80), and `LINES` gives the height (default 24) used
to split the screen when the number of rows is set, as in `-C2,2`:

    COLUMNS=170 nup -C2 file1.txt file2.txt

The `-w` option gives the width in place of the terminal.

In a pane of [herdr](https://herdr.dev) (`HERDR_PANE_ID` is set),
the last column is kept for the scroll bar of herdr, but not on the
alternate screen, where the pane is one column wider than the terminal
tells.  When the output goes to `less` on the alternate screen, which
is not the case with `-X` (`--no-init`) or `-F`
(`--quit-if-one-screen`) in the pager command or in `LESS`, `nup`
asks `herdr pane layout` for the width of the pane, and makes the
output a column wider, to the right end of the pane.

# LESS INTEGRATION

`nup` is made to be used with `less`.  It sets environment
variables for `less` (see ["ENVIRONMENT"](#environment)), and adds options to it
for `-L`.  Some of them need a recent version, and a patched build
of `less` does more for the pages of `nup`.

## Keys

`nup` gives these keys to `less` 661 or later.  The arrow keys do the
same as `h`, `j`, `k` and `l`.

                      pages       -L          -V          -V --paginate
    j d ^D return     screen      next file   as usual    next page
    k u ^U            screen      prev file   as usual    prev page
    h ,               as usual    prev page   prev file   prev file
    l .               as usual    next page   next file   next file
    space f           as usual    right by    as usual    as usual
    b                 as usual    left by     as usual    as usual
    < H               as usual    left end    left end    left end
    > L               as usual    right end   right end   right end
    g                 as usual    left end    as usual    as usual
    G                 as usual    right end   as usual    as usual
    J                 last page   last file   as usual    last page
    K                 first page  first file  as usual    first page

With `-L`, space and `b` move by all the pages on the screen.  The keys
to go down and up keep the place in the row: a file with fewer pages may
have none there, and `H` goes back to the left end.  With rows (`-C3,2`),
they move by one file.  When all the files are on the screen, there is
nothing to go down to, and they do nothing.

The help of `less` on `h` and `H` is then on no key, and `g` and
`G` no longer go to the first and the last line; `K` and `J` do.
A count before `.` is taken for a decimal point of the number by
`less`; give it to the right arrow instead, as `3` and the right
arrow.

The pages fill the screen and go on below, and a line down would show
them cut in the middle.  So `j`, `k` and the like move by the screen, as space and `b`
do.  `e` and `y` are left to move by the line.  With rows (`-C2,2`), they move
by the height of a pane, so that the lower pages come to the top.
`LESS_LINES` is set, unless it is set already, when the rows leave some
lines of the screen, so that the pages stay in place.

The keys are put in the `LESSKEY_CONTENT` environment variable.  When
it is set, they are added after it, in a `#command` section, so that
they win over the same keys there and in `~/.lesskey`; the other keys
stay as they are.

`NUP_LESSKEY` gives the keys in place of those of `nup`, in the
same way, and they do not change with the panes or the `less`.  Set
it empty not to add any keys, and `LESSKEY_CONTENT` is left as it
is:

    export NUP_LESSKEY=

To write your own, these are the actions `nup` uses, with three panes
on the screen:

    left-scroll           one page to the left
    right-scroll          one page to the right
    noaction \e)\e)\e)    the next screen
    noaction \e(\e(\e(    the previous screen
    no-scroll             the left end of the row
    end-scroll            the right end of the row

`noaction` does nothing and then types the keys after it, here
ESC-) or ESC-( three times.  It cannot type the arrow keys, so ESC-)
and ESC-( are given the same actions as the right and left arrow.
With `less` 710 or later, `right-limit-scroll`, which stops at the
right end, is used in place of `right-scroll`.  The keys are written
in one line, joined by `;`, as `h left-scroll;l right-scroll;...`,
and space is written `\ `, a backslash and a space.

`NUP_LESSKEY` is for the row of `-L` and `-V`; when it is set, the keys
of the pages without them are not added either.

## Versions

- `less` 590

    `--file-size` makes `less` read all input before displaying, as
    `+Gg` of the default pager does.  The `less` 581 of macOS does not
    have it, so `+Gg` is the default.  Set `NUP_PAGER` to use it:

        export NUP_PAGER="less --file-size"

- `less` 661

    `LESSKEY_CONTENT` is read, which `-L` uses to put its keys:
    `h`, `l`, `,`, `.`, the arrow keys, ESC-( and ESC-), `H`, `L`, `g`, `G`,
    `<`, `>`, space, `f`, `b`, `j`, `k`, `d`, `u`, `^D`, `^U`,
    the return key, `J` and `K`.
    Without `-L`, the keys are `j`, `k`, the down and up arrows, `d`,
    `u`, `^D`, `^U`, the return key, `J` and `K`.
    An older `less` ignores it.

- `less` 710

    `right-limit-scroll` stops at the right end of the lines.  `-L`
    puts it on `l`, `.`, the right arrow and ESC-), in place of `right-scroll`,
    which goes on past the end.

`nup` runs `less` with `--version` and the options below to see its
version, and whether it has them.

## The Build in tecolicom/tap

[tecolicom/tap](https://github.com/tecolicom/homebrew-tap) has a build
of `less` with patches for the pages of `nup`
([kaz-utashiro/less](https://github.com/kaz-utashiro/less)).  It adds
two options:

- **--align-record**=_N_

    A search shows the whole record (page) that has the match from the
    top of the screen, instead of the matching line, so that the pages
    stay in place.  _N_ is the lines of a record; `-1` is the height
    of the screen less the prompt line, which is the height of the pages
    of `nup`.  A repeated search goes on from the next record.
    `nup` adds `--align-record=-1` when the output has pages and the
    `less` has it, unless the option is given in the pager command or in
    `LESS`.

- **--align-shift**

    The horizontal shift stays at a multiple of the `--shift` amount, the
    width of a pane with `-L`, so that the panes are always at the edge
    of the screen.  `-L` adds this option when the `less` has it, and
    the screens are then the same as without `-L`: space, `b`, `G` and
    `>` move by the screens, the last screen shows the last pages
    and the rest of it is blank, and `n` and `N` skip the matches on
    the screen and move by the screens to the next page that has one.
    `l`, `.` and the right arrow go on until the last page is at the left
    edge.  For this, the keys of `-L` are given a count instead of being repeated:
    with three panes, space and `b` are
    `3` ESC-) and `3` ESC-(, and
    `G` and `>` are `3L`, while `L` shows the end of the row at
    the right edge of the screen.

`app-nup` of the tap has it inside, and `nup` of `app-nup` runs it.
It is put apart from the commands of Homebrew, so the `less` of
Homebrew itself stays as it is.  To use it as `less` outside of
`nup`, install it on its own; it cannot be installed together with
the `less` of Homebrew, which has the same command name:

    brew install tecolicom/tap/less

With either, `--file-size` can be used in place of `+Gg`:

    export NUP_PAGER="less --file-size"

# STARTUP FILE

`nup` reads the startup file of [Getopt::EX](https://metacpan.org/pod/Getopt%3A%3AEX), when the [getoptex](https://metacpan.org/pod/getoptex)
command is installed with it:

    ~/.config/nup/nuprc

When it does not exist, `~/.config/nuprc` or `~/.nuprc` is read
instead, the first one found.  `~/.config` is `$XDG_CONFIG_HOME`
when it is set and not empty.  Options always given and options of
your own are written there:

    option default -L
    option --wide -C3 -S100

The default options go before `NUP_OPTS` and the command line, so
that those win.  Options defined there are expanded up to the first
`--`, in command mode as well; to leave the arguments of a command as
they are, put `--` before the command name (`nup -- ls --wide`).
They are not expanded after the `--` which ends `--ac`; in
`option default` and `NUP_OPTS`, which go before the command line,
give options of `ansicolumn` with `=` and without `--`, as
`--ac=--tabstop=4`.  Set `GETOPTEX_NO_USER_SETTINGS` to `nup` not
to read the file.

The file is read by `getoptex` in its own process: the section after
`__PERL5__` runs there, and functions defined in it are not used by
`nup`.  See ["RC FILE" in getoptex](https://metacpan.org/pod/getoptex#RC-FILE) for how to write the file.

# ENVIRONMENT

## Read by `nup`

- `NUP_OPTS`

    Options given before those on the command line, separated by spaces,
    so that the options on the command line take precedence.  The default
    options of the startup file go before them.  Give options of
    `ansicolumn` here as `--ac=--tabstop=4`: a `--` here would stop the
    expansion by the startup file (see ["STARTUP FILE"](#startup-file)).  This is useful when
    `nup` is called by another command, as `MANPAGER`:

        NUP_OPTS=-L man perlfunc

- `NUP_PAGER`

    The pager command, used when `--pager` is not given.  Default:
    `less +Gg`.  See `--pager` in ["Pager Options"](#pager-options).

- `NUP_PAGE_PAGER`

    The pager command in page mode, used in place of `NUP_PAGER`.  See
    `--pager` in ["Pager Options"](#pager-options).

- `NUP_LESSKEY`

    The keys that `-L` and `-V` give to `less`, in place of those of `nup`.
    Empty for no keys.  See ["Keys"](#keys).

- `COLUMNS`, `LINES`

    The width and the height of the terminal when `/dev/tty` is not
    available.  See ["Terminal Size"](#terminal-size).

`PAGER` is not read, so that it can be set to `nup`.

## Set by `nup`

These are set for `less`, when they are not set already:

- `LESS`

    Default: `-R`.  Required for ANSI color sequences.

- `LESSANSIENDCHARS`

    Default: `mK`.  Recognizes SGR (`m`) and erase line (`K`)
    sequences.

- `LESSUTFCHARDEF`

    Default: `E000-F8FF:p,F0000-FFFFD:p,100000-10FFFD:p`.  Shows the
    characters of the Private Use Area, such as the Apple logo at the end
    of `man` of macOS, as they are, which `less` shows as `<U+F8FF>`
    and breaks the border.  If you set `LESSUTFCHARDEF` yourself, it is
    used instead, so include these ranges in it.  `less` requires the
    definitions in ascending order of the codepoints, as in
    `200D:c,E000-F8FF:p,F0000-FFFFD:p,100000-10FFFD:p`.

- `ANSICOLOR_NO_RESET_EL`

    Default: `1`, when the output goes to a pager.  It is for the colors
    of the output, not for `less`: the erase line (`ESC[K`) after the
    end of a color, which [Term::ANSIColor::Concise](https://metacpan.org/pod/Term%3A%3AANSIColor%3A%3AConcise) puts by default,
    takes away the character in the last column of the screen, as the
    right side of the border, when `less` wraps the lines (without
    `-L`).  The lines of `nup` are as wide as the screen, and do not
    need it.  See RESET SEQUENCE in [Term::ANSIColor::Concise](https://metacpan.org/pod/Term%3A%3AANSIColor%3A%3AConcise).

`-L` adds its keys to `LESSKEY_CONTENT`, after those already in
it.  See `-L` in ["General Options"](#general-options).

# EXAMPLES

Typical n-up usage:

    nup man nup                # view manual in n-up layout
    nup -C2 man perl           # 2 columns
    nup -C2,2 man perl         # 2x2 grid (4-up layout)
    nup -F man perl            # no pagination
    nup -L man perl            # one row of pages, scrolled sideways
    nup -L -C4 man perl        # four pages on the screen at a time
    nup file1.txt file2.txt    # view files one after another
    nup -V file1.txt file2.txt # view files side by side
    nup -V --paginate *.txt    # ... divided into pages
    nup -C2 -w 170 file.txt    # 2 columns, width 170
    nup -e ./script.sh         # force command mode for a file
    nup -o nup.pdf man nup     # print to PDF (requires ansi2pdf)
    nup -T a4p -C1 file | lpr  # print on A4 in portrait

Using `nup` as a `MANPAGER`:

    export MANPAGER="nup -A"

# INSTALLATION

## Homebrew

Use [tecolicom/tap](https://github.com/tecolicom/homebrew-tap):

    brew tap tecolicom/tap
    brew install app-nup

It comes with the build of `less` in the same tap, which `nup` runs;
see ["LESS INTEGRATION"](#less-integration).

## CPAN

Using [cpanminus](https://metacpan.org/pod/App::cpanminus):

    cpanm -n App::nup

# DIAGNOSTICS

Both stdout and stderr of the command are merged and passed through
the n-up output filter.  Error messages will appear in the paged output.

# EXIT STATUS

The exit status of the executed command is not preserved because
the output is passed through a filter pipeline.

# SEE ALSO

[App::optex::up](https://metacpan.org/pod/App%3A%3Aoptex%3A%3Aup) (bundled), [optex](https://metacpan.org/pod/optex), [getoptex](https://metacpan.org/pod/getoptex), [Getopt::EX](https://metacpan.org/pod/Getopt%3A%3AEX)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2025-2026 Kazumasa Utashiro.

This software is released under the MIT License.
[https://opensource.org/licenses/MIT](https://opensource.org/licenses/MIT)
