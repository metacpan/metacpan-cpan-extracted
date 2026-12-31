[![Actions Status](https://github.com/tecolicom/App-ansicolumn/actions/workflows/test.yml/badge.svg?branch=master)](https://github.com/tecolicom/App-ansicolumn/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/App-ansicolumn.svg)](https://metacpan.org/release/App-ansicolumn)
# NAME

ansicolumn - ANSI terminal sequence aware column command

# SYNOPSIS

ansicolumn \[options\] \[file ...\]

    -w#, -c#             output width (fit table width in -t mode)
    -s#                  separator string
    -l#                  maximum number of table columns
    -x                   exchange rows and columns
    -o#                  output separator

    -P[#], --page=#      page mode, with optional page length
           --no-page     disable page mode
    -U[#], --up=#        show in N-up format (-WC# --linestyle=wrap)
    --2up .. --9up       same as -U2 .. -U9
    -D,  --document      document mode
    -V,  --parallel      parallel view mode
    -H,  --filename      print filename header in parallel view mode
    --filename-format=#  filename header format (default ": %s")
    -I,  --ignore-empty  ignore empty files
    -X#, --cell=#        text width of files (parallel) or columns (table)
    -C#, --pane=#        number of panes
    -S#, --pane-width=#  pane width
    -W,  --widen         widen to terminal width
    -p,  --paragraph     paragraph mode
    -r,  --regex-sep     treat separator string as regex

    -B,  --border[=#]    print border with optional style
         --no-border     same as --border=none
    -F,  --fillup[=#]    fill-up unit (pane|page|none)
         --fillup-str=#  fill-up string (default empty)

    --height=#           page height
    --column-unit=#      column unit (default 8)
    --margin=#           column margin width (default 1)
    --linestyle=#        folding style (none|truncate|wrap|wordwrap)
    --boundary=#         line-end boundary
    --linebreak=#        line-break mode (none|all|runin|runout)
    --runin=#            run-in width
    --runout=#           run-out width
    --runlen=#           set both run-in and run-out width
    --[no-]pagebreak     allow page break
    --intact             keep lines joined by US as they are,
                         and those joined by GS in one pane
    --pane-osc           mark the start of each pane by an OSC
    --ask-geometry       print the sizes of the border and the panes
    --border-style=#     border style
    --inset=#[,#]        margin between the border and the text (default 1)
    --label X=Y          pane border label
    --page-label X=Y     page border label
    --mark X=Y           mark of %L %R %U %D in labels (LEFT=<)
    --[no-]ignore-space  ignore space in table output
    --[no-]white-space   allow white spaces at the top of each pane
    --[no-]isolation     page-end isolated line
    --tabstop=#          set tab width
    --tabhead=#          tab-head character
    --tabspace=#         tab-space character
    --tabstyle=#         tab style
    --ambiguous=#        ambiguous character width (narrow|wide)
    --pages              split file by formfeed
    --colormap=#         color mapping (LABEL=COLOR)
    --highlight[=#]      syntax highlight (pandoc|gnu|sky), --hi
    --no-highlight       disable syntax highlight, --no-hi

Table style options:

    -t,  --table           table style output
    -A,  --table-align     align table output to column unit
    -T,  --table-tabs      align items by tabs
    -TT                    reformat tab aligned text
    -R#, --table-right=#   right adjust table columns
         --table-center=#  center table columns
    -K#, --table-remove=#  discard specified columns
         --item-format=#   apply sprintf format to each cell
         --table-wrap-mark=# mark continuation lines of wrapped cells
         --table-cell-mark=# mark the first line of cells in wrapped columns
         --table-head=#     header rows, not marked by --table-cell-mark
         --table-group     join the lines of a row by GS, for --intact
         --table-squeeze   remove all-empty columns
         --no-table-tight  keep the last spaces of the table fit in -w
         --padding         pad last column to full width

Default alias options:

    --board-color FG BG    board style pages with FG and BG colors
    --white-board          black on white board
    --black-board          white on black board
    --green-board          white on green board
    --slate-board          white on dark slategray board

# VERSION

Version 2.04

# DESCRIPTION

**ansicolumn** is a [column(1)](http://man.he.net/man1/column) command clone that can handle ANSI
terminal sequences, backspaces, and Asian wide characters.  It
supports traditional options, some of the Linux extended options, and
many of its own original options.

<div>
    <p><img width="750" src="https://raw.githubusercontent.com/tecolicom/App-ansicolumn/master/images/ac-grep.png">
</div>

In addition to normal operation, table style output (`-t`) is
supported as well.

<div>
    <p><img width="750" src="https://raw.githubusercontent.com/tecolicom/App-ansicolumn/master/images/ac-table.png">
</div>

In contrast to the original [column(1)](http://man.he.net/man1/column) command which handles mainly
short item lists, and the Linux variant which has been expanded to have
rich table style output, **ansicolumn(1)** has been expanded to show
text files in a multi-column view.  Combined with pagination and a
document-friendly folding mechanism, it can be used as a document
viewing preprocessor for a pager program.

<div>
    <p><img width="750" src="https://raw.githubusercontent.com/tecolicom/App-ansicolumn/master/images/ac-man.png">
</div>

To accurately display file contents, blank lines that were ignored by
the original [column(1)](http://man.he.net/man1/column) command are preserved.

When multiple files are given as arguments, it enters parallel
view mode and shows all files in parallel.  This is convenient for viewing
multiple files side-by-side.

<div>
    <p><img width="750" src="https://raw.githubusercontent.com/tecolicom/App-ansicolumn/master/images/ac-cell.png">
</div>

## COMPATIBLE OPTIONS

The column utility formats its input into multiple columns.  Rows are
filled before columns.  Input is taken from _file_ operands, or, by
default, from the standard input.

- **-w**#, **-c**#, **--width**=#, **--output-width**=#

    Output is formatted for a display _#_ columns wide.  See ["CALCULATION"](#calculation)
    section.

    In table mode (`-t`), the table is fit into this width by wrapping
    cells of over-wide columns.  See the `-t` option.

    Accepts `-c` for compatibility, but `-w` is more popular.

- **-s**#, **--separator**=#

    Specify a set of characters to be used to delimit columns for the `-t`
    option.  When used with the `--regex-sep` or `-r` option, it is
    treated as a regex rather than a character set.

- **-t**, **--table**

    Determine the number of columns the input contains and create a
    table.  Columns are delimited with whitespace, by default, or
    with the characters supplied using the `-s` option.  Useful for
    pretty-printing displays.

    Unlike the original [column(1)](http://man.he.net/man1/column) command, empty fields are not ignored.

    A LINE SEPARATOR character (U+2028) in a cell breaks the cell into
    lines: the row is printed on as many lines as its tallest cell, and
    the width of a column is that of its widest line.  It does not end
    the row as a newline does.  A program that makes a table can use it
    for a line break in a cell, as for the `<br>` of a Markdown
    table.  Outside the table mode, a LINE SEPARATOR ends a line.

        $ printf 'item|first\342\200\250second\nnext|third\n' | ansicolumn -t -s '|'
        item  first
              second
        next  third

    When the `-w` option is given, the table is fit into that width.
    A table that already fits is left alone.  Otherwise the table is
    narrowed by wrapping the cells of its wide columns: short columns
    keep their width, long columns are cut to about the same width as
    each other, and width that wrapping leaves unused is passed on to
    the other columns, the room kept for run-in characters
    (`--runin`) too when none goes there, so that the table is as wide
    as it may be.  Cells are wrapped at word boundaries, with
    line-break (kinsoku) rules, and tokens longer than the column are
    split.  A wrapped column is at least 4 columns wide with the room for
    run-in characters.  When the table does not fit so, it is fit without
    that room, the widest columns cut first, down to 2 columns; if even
    that does not fit, the table overflows.  Per-column widths can be set
    with the `--cell` option.  Fitting is ignored with `-A` and `-T`.

        $ ansicolumn -t -s '|' -w80 table.txt

    Options to align, format and mark the table are described in
    ["TABLE OPTIONS"](#table-options).

- **-l**#, **--table-columns-limit**=#

    Specify the maximum number of input columns.  The last column will
    contain all remaining line data if the limit is smaller than the
    number of columns in the input data.

    If the value is negative (default is -1), trailing empty fields are
    preserved.  This is useful when processing tables with empty cells
    at the end of rows.  Set to 0 to ignore trailing empty fields.

- **-x**, **--fillrows**

    Fill columns before filling rows.

- **-o**#, **--output-separator**=#

    When the `--table` or `-t` option is used, columns are joined by two
    space characters (' ') by default.  This option changes the separator.

- **-R**#, **--table-right**=#

    Right align text in the specified columns.  See **--table-right** in
    ["TABLE OPTIONS"](#table-options).

## EXTENDED OPTIONS

- **-P**\[#\], **--page**\[=#\], **--no-page**

    Enable page mode.  Sets the following options:

        --height=# or 1-
        --linestyle=wrap
        --border
        --fillup

    If an optional number is given, it is used as the page height unless
    the `--height` option is also specified.  Otherwise, the page height
    is set to the terminal height minus one.

    Use `--no-page` to disable page mode.

- **-U**#, **--up**=#, **--2up** .. **--9up**

    Show in N-up format.  Almost the same as `-P` but does not set page
    height.  This is convenient when you want multi-column output without
    page control.

- **-D**, **--**\[**no-**\]**document**

    Document mode.  Sets the following options:

        --widen
        --linebreak=all
        --linestyle=wrap
        --boundary=word
        --no-white-space
        --no-isolation

    The following command displays DOCX text in 3-up format using
    [App::optex::textconv](https://metacpan.org/pod/App%3A%3Aoptex%3A%3Atextconv).

        optex -Mtextconv ansicolumn -DPC3 foo.docx | less

- **-V**, **--**\[**no-**\]**parallel**

    Parallel view mode.  Implicitly enabled when multiple files are
    specified.  Use `--no-parallel` to disable.

    Sets the following options:

        --widen
        --linestyle=wrap
        --border

    Each file is a column, which is not divided into pages.  With the
    `-P` option, it is divided into pages of that height, which go on
    below, and form feeds and the options for the layout of pages work as
    they do without this option:

        ansicolumn -V a b c          ansicolumn -V -P a b c

            a  b  c                      a1 b1 c1
            |  |  |                      a2    c2
            |     |                      a3    c3

    The labels are then those of the pages of each file: `%n` is the
    number of the page in the file and `%N` that of all its pages, and
    `%U` and `%D` are for the pages above and below.  `%L` and `%R`
    are for the files at the left and the right.

    By default, all files are displayed in parallel.  In other words,
    the number of panes is set to the number of files.  You can use the `-C` option
    to specify the number of files displayed simultaneously.

    This option can be combined with the `-D` option to view document files.

    If you want to display multiple parts in a single stream in parallel,
    use the `--pages` option. It will split the data by form feed
    characters and treat each part as a separate file.

- **-H**, **--filename**
- **--filename-format**=_format_ (DEFAULT: `: %s`)

    Print a filename header before contents.  Currently, this option is
    effective only in `--parallel` mode.  Filenames are truncated to fit
    within each pane width.

    This option is convenient to look over many small files at once.

        ansicolumn -VHC1 *.txt | less

    Filenames are printed in the format specified by the `--filename-format` option.
    The default is `: %s`, which makes it easy to move to the next file using `^:`
    pattern search.

- **-I**, **--**\[**no-**\]**ignore-empty**

    Ignore empty files.  Default false.

- **-X**#, **--cell**=#

    Sets the display width of each file in parallel view mode, or of
    each column in table mode (see below).  For example, if you are
    displaying three files and want the first file to be displayed in 80
    columns and the remaining files in 40 columns, specify it like this:

        --cell 80,40,40

    This is the same as

        --cell 80,40

    since the last value specified is repeated.

    You can also specify values relative to the default width.  For
    example, to display the first column 20 columns more and the remaining
    columns 10 columns less, use

        --cell +20,-10

    To return to the default display width for the fourth and subsequent
    files, use

        --cell +20,-10,-10,+0

    If `=` is specified as the value, it is set to the width of the
    longest line in the file.

        -X=

    Then all specified files will be displayed with the width of the
    longest line they contain. `=` may be followed by a maximum value.

        -X=80

    will set the cell width to the length of the longest line if it is less
    than 80, or to 80 if it is greater than 80.  `<` may be used instead
    of `=`.

    In table mode (`-t`), the same notation sets the content width of
    each column, and cells wider than that are wrapped.  _N_ fixes the
    column to _N_ columns (padding it when the content is shorter),
    `<N` caps it at _N_, `+N` and `-N` are relative to the
    natural width of the column, and `0` leaves the column to the
    automatic allocation.  As in parallel view mode, the last value is
    repeated for the remaining columns.

        --cell '<30'      # no column wider than 30
        --cell 0,0,20     # only the third column is limited

    When combined with `-w`, columns set by `--cell` are taken out of
    the budget and the remaining width is shared by the other columns.

        -X'<80'

    The correspondence between file and display width remains the same 
    even when the number of columns to be displayed simultaneously is 
    specified with the `-C` option.

- **-C**#, **--pane**=#

    Output is formatted in the specified number of panes.  Setting the number
    of panes implies the `--widen` option is enabled.  See ["CALCULATION"](#calculation)
    section.

- **-S**#, **--pane-width**=#, **--pw**=#

    Specify the span of each pane.  This includes the border and its margin
    (see **--inset**).  See
    ["CALCULATION"](#calculation) section.

- **-W**, **--widen**

    Use the full width of the terminal.  Each pane is expanded to fill the
    terminal width, unless `--pane-width` is specified.

- **-p**, **--paragraph**

    Insert an empty line between every pair of successive non-empty lines.

- **-B**, **--border**\[=_style_\] (DEFAULT: `box`)

    Print border.  Automatically enabled by the `--page` option.  If the
    optional _style_ is given, it is used as the border style and takes
    precedence over the `--border-style` option.  Use `--border=none` to
    draw no line, with `--inset=0` to leave no margin, either.

    The border style is specified by the `--border-style` option.

- **--no-border**

    Shortcut for `--border=none`.

- **-F**, **--fillup**\[=`pane`|`page`|`none`\]

    Fill up the final pane or page with empty lines.  The parameter is optional and
    defaults to 'pane'.  Automatically set by the `--page` option.
    Use `--fillup=none` to explicitly disable it.

    Option `-F` is a shortcut for `--fillup=pane`.

- **--fillup-str**=_string_

    Set the string used for filling up space.  Default is empty.

    Use `--fillup-str='~'` to fill up the area after EOF with the `~`
    character, like [vi(1)](http://man.he.net/man1/vi) or [more(1)](http://man.he.net/man1/more).

- **--height**=#

    Set page height and enable page mode.  See ["CALCULATION"](#calculation) section.

- **--column-unit**=#, **--cu**=# (DEFAULT: 8)

    Each column is placed at a unit of 8 by default.  This option
    changes the unit size.

- **--margin**=#

    Each column has at least a single character margin on the right side so
    that they are not placed back-to-back.  This option specifies the
    margin width.  With the border, the space between the panes is made by
    the border style and `--inset`, and this option has no effect unless
    both take no column.

- **--linestyle**=`none`|`truncate`|`wrap`|`wordwrap`, **--ls**=`...`

    Set the style of treatment for longer lines.
    Default is `none`.

    Option `--linestyle=wordwrap` sets `--linestyle=wrap` and
    `--boundary=word` at once.

- **--boundary**=`none`|`word`|`space`

    Set text wrap boundary.  If set to `word`, text is not wrapped in
    the middle of an alphanumeric word, and with `space`, not in the
    middle of a non-space sequence.  With `none`, a line is wrapped
    wherever the width is reached, subject to the line break rules.
    By default the boundary is not set, which works as `none`; the
    `--document` option and table cell wrapping (`-t -w`) then use
    `word`, unless `none` is given explicitly.  See [Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold)
    for details.

- **--linebreak**=`none`|`all`|`runin`|`runout`, **--lb**=...

    Set the linebreak mode.

- **--runin**=#, **--runout**=#, **--runlen**=#

    Set the number of runin/runout columns.  `--runlen` sets both.
    The default is 2 for both.

    For Japanese text, only one character can be moved with the default
    value.  A larger value allows more flexible arrangement but makes the text
    area shorter.  The author uses the command with a custom `~/.ansicolumnrc`
    like this:

        option default --runin=4 --runout=4

- **--intact**

    Keep lines as they are: a line which fits the pane is not folded,
    even into the room kept for run-in characters (`--runin`), and a
    wider one is cut at the pane width, as a terminal does with a long
    line, with no word boundary (`--boundary`) and no line-break rules
    (`--linebreak`) applied.  The lines to be kept are given joined into
    one line by UNIT SEPARATOR characters (US, 0x1F) for now; the line
    is divided at them.  A program which makes lines that fit the pane
    width, such as a table, can send them this way, so that they are
    laid out as they are, while lines of text are folded leaving the
    run-in room.  The width of the panes is that of
    the widest of the lines.  This is not done in the table mode (`-t`),
    where US can be a separator.

        $ printf '| a | b |\037| c | d |\n' | ansicolumn -C1 --intact
        | a | b |
        | c | d |

    Lines joined by GROUP SEPARATOR characters (GS, 0x1D) instead are a
    group: they are kept as they are, and kept in one pane.  A group
    which would go over the bottom of a pane goes to the top of the next,
    and leaves empty lines behind; one higher than a pane is laid out as
    lines.  The rows of an image which a program draws with characters
    can be sent this way.  In the parallel view (`-V`), where the files
    are not laid out in panes, the lines of a group are only lines.

    Both can be in one line: it is divided at US first, and a part with
    GS is a group.  The rows of a table made with `--table-group` are
    sent this way, joined by US, so that a pane may end between two rows
    but not inside one.

        $ printf 'head\035rule\035row 1\037row 2\037row 3a\035row 3b\n' | ansicolumn --intact

- **--pane-osc**

    Put a private OSC, which terminals ignore, where the text of each
    pane starts, on the first line of the pane:

        ESC ] 7772 ; ESC \

    A program which reads the output, as **ansi2pdf**, knows the panes
    from where the OSCs are, and can put the text in the order of the
    panes, so that the text of a pane is selected and copied as a whole
    from a PDF.  **nup** gives this option when it makes a PDF.

- **--ask-geometry**

    Print the sizes of the border and the panes in one line, and exit
    without reading the input.  The line is of `key=value`, separated by
    spaces, so that a program in any language can read it, to fold the
    text to the width of the pane before giving it to **ansicolumn**.

        $ ansicolumn -DBP20 -w80 -C2 --bs=heavy-box --ask-geometry
        top=1 bottom=1 left=1 center=2 right=1 inset=1,1 width=80 panes=2 span=36 height=20

    `top` and `bottom` are the lines of the top and the bottom of the
    border (0 or 1), and `left`, `center` and `right` are the columns
    of the lines on the left and the right edges and between the panes, with
    the parts of the border style (see **--border-style**).  `inset` is the
    margin on the left and the right of the text (see **--inset**), which
    is not counted in them.  They are all 0 without the border.  `width`
    is the width of the output.

    `panes` and `span`, the number of the panes and the width of each,
    are printed only when they do not depend on the input: when the
    number of the panes is given with **--widen** (which **-D**, **-P** and
    **-U** set), or the width of the pane is given with **-S**.
    `height`, the height of the page, is printed when it is given.

- **--**\[**no-**\]**pagebreak**

    Move to the next pane when a form feed character is found.
    Default is true.

    The text is divided at form feeds, and each part is read as a file
    is.  The text before a form feed ends a pane, and what follows it
    begins the next one: when a newline follows, the pane begins with an
    empty line, which `--no-white-space` removes.  Put the form feed at
    the top of the first line of the next part to have no such line.

    A part without a line is an empty page and takes a pane: two form
    feeds one after another make one, and so does a form feed at the top
    of the file.  Nothing follows a form feed at the end of the file.

    The colors just before a form feed, and a reset just after it, go with
    the form feed.  A color is not carried over a form feed.  This is not
    done with `--parallel` and `--table`, where a form feed is left in
    the text.

- **-r**, **--regex-sep**

    Treat the separator option as a regex pattern.  The following example specifies a
    space character just before `(` as a separator.

        gem list | ansicolumn -trs ' (?=\()'

- **--border-style**=_style_, **--bs**=...

    Set the border style.  The default style is `box`, which encloses
    each pane with box-drawing characters.  The special style `random`
    chooses a random style.  A style has the lines only: the margin between
    the lines and the text is given by the `--inset` option.

    Sample styles:
    none,
    space,
    vbar, heavy-vbar, fat-vbar,
    line, heavy-line,
    hline, heavy-hline,
    bottom-line, heavy-bottom-line,
    stick, heavy-stick,
    ascii-frame,
    ascii-box,
    c-box,
    box, heavy-box, fat-box, very-fat-box,
    dash-box, heavy-dash-box, fat-dash-box,
    round-box,
    inner-box, outer-box,
    frame, heavy-frame, fat-frame, very-fat-frame,
    ladder, heavy-ladder,
    dash-frame, heavy-dash-frame, fat-dash-frame,
    page-frame, heavy-page-frame,
    zebra-frame,
    checker-box, checker-frame,
    shadow, shin-shadow,
    shadow-box, shin-shadow-box, heavy-shadow-box,
    comb, heavy-comb,
    rake, heavy-rake,
    mesh, heavy-mesh,
    dumbbell, heavy-dumbbell,
    ribbon, heavy-ribbon,
    round-ribbon,
    double-ribbon,
    corner, crop, paren,
    etc.

    These are experimental and subject to change, and this document is not
    always up-to-date.  See \`perldoc -m App::ansicolumn::Border\` for
    actual data.

    A style may be followed by `:` and the parts of it to draw: `t`,
    `b`, `l`, `r` and `c` for the top line, the bottom line, the left
    and right edges at both ends, and the center between the panes
    (`n`, `s`, `w`, `e` may be used for `t`, `b`, `l`, `r`).
    The parts not given are closed up: the top and bottom lines are not
    drawn, and the panes get the columns of the edges and the center.
    After another `:`, the parts to leave blank may be given: a blank
    top or bottom line is a line of spaces, where labels are still shown,
    and a blank edge or center keeps its width.  With `-` at the start,
    the letters before the second colon name the parts not to draw.
    Without the letters, the parts not left blank are drawn: `frame:`,
    `frame::` and `frame` are the same, `frame::c` leaves only the
    center blank, and `frame:-tblrc` draws nothing.
    Labels are shown only on a line which is drawn or left blank.

    A number at the end of the parts, or in place of them, gives each pane
    lines of its own and that number of spaces between the panes: the
    center is made of the right edge, the spaces and the left edge of the
    style.  `box:1` has a space between the boxes, `frame:0` is the same
    as `box`, and `frame:bc1` draws the bottom line and the two lines
    between the panes, a space apart.  The spaces are taken from the width
    of the panes.  The number has no effect on a style without the edges,
    as `line`.

    Only a line between the panes, to give the width to the text:

        --border=frame:c

    The same with a line at the bottom, for the page numbers:

        --border=frame:bc --label S=' %n/%N '

    The page numbers without the line, the bottom left blank for them:

        --border=frame:c:b --label S=%n

    A line at the top, for the names of files side by side:

        ansicolumn -V --no-filename --border=frame:tc --label NW=' %F ' old.txt new.txt

    Boxes a space apart from each other:

        --border=box:1

    One box around all the panes, with no line between them:

        --border=box:-c

    Styles joined by `+` are put together: each part is taken from the
    last style which draws it or leaves it blank, a style without the
    parts giving all of them, and the parts given by none are closed up.
    An edge or the center of a style without the top or bottom line goes
    through the row of the line of another style.  The corners are not
    joined.

        --border=heavy-frame:b+frame:c    a heavy line at the bottom, thin ones between
        --border=heavy-frame:t+frame:bc   a heavy line at the top, thin ones elsewhere

    You can define your own style in a module or startup file.  For
    example, put the following lines in your `$HOME/.ansicolumnrc` file.

        option default --border-style myheart
        __PERL__
        App::ansicolumn::Border->add_style(
            myheart  => {
            left   => [ "\N{WHITE HEART SUIT}", "\N{BLACK HEART SUIT}" ],
            center => [ "\N{WHITE HEART SUIT}", "\N{BLACK HEART SUIT}" ],
            right  => [ "\N{WHITE HEART SUIT}" , "\N{BLACK HEART SUIT}"  ],
        },
        );

- **--inset**=_left_\[,_right_\] (DEFAULT: `1`)

    Set the margin between the lines of the border and the text, on the
    left and the right side of each pane.  A single number is for both
    sides: `--inset=1` is `--inset=1,1`.

    The margin does not depend on the border style.  It is there with
    `--border=none` (and `--no-border`), and for a part of the style
    closed up, too; use `--inset=0` to use these columns for the text.
    On the rows of the top and bottom lines, the margin is a part of the
    line.  This option has no effect when the border is not enabled.

- **--label** _position_=_string_

    Place a label string on the border of each pane.  Requires `--border`
    to be active.  The _position_ specifies where on the border the label
    appears:

        NW ------ N ------ NE
        |                   |
        SW ------ S ------ SE

    Position names are case-insensitive.  This option can be specified
    multiple times to set labels at different positions.

        --label NW=Title --label SE=%n

    The following placeholders are expanded:

        %n    sequential pane number (1-based, across pages)
        %N    number of all the panes
        %p    page number (1-based)
        %P    number of all the pages
        %f    filename (basename only)
        %F    filename (path as given)
        %L    mark of a pane on the left in the row
        %R    mark of a pane on the right in the row
        %U    mark of a page above, or a file above
        %D    mark of a page below, or a file below

    A name for which a label does not fit in the pane, with the other labels
    of the line, is shortened with `…`: `%f` at its end, `%F` at its start.

    Next command shows the number of the pane with the number of all:

        seq 100 | ansicolumn -P --label S=' %n/%N ' --2up

    The marks tell that there is more in that direction: they are `<`,
    `>`, `^` and `v`, and nothing where there is no pane or page
    there.  A label which they leave with no text is not shown.  They are
    for a row or pages which go on out of the screen, as a row wider than
    the screen which is scrolled sideways:

        seq 100 | ansicolumn -P10 -w 1000 -S 20 --border \
            --label NW=' %L ' --label NE=' %R ' | less -S

    Use `--mark` to change the marks.

    By default, left labels (`NW`, `SW`) start just inside the fill
    region, and right labels (`NE`, `SE`) end at the right edge of it.
    Append `@`_N_ to the string to set an explicit offset from the
    border corner.  `@0` places the label directly on the corner
    character.

        --label NW='Title@0'    # overwrite corner character
        --label SE='%n@3'       # 3 columns from corner

    Example with page mode:

        seq 100 | ansicolumn -P --label SE=%n --2up

    Use `--cm BORDER_LABEL=`_color_ to colorize labels:

        seq 100 | ansicolumn -P --label SE=%n --cm BORDER_LABEL=RD --2up

- **--mark** _name_=_string_

    Set the mark which `%L`, `%R`, `%U` and `%D` of `--label` and
    `--page-label` give.  The _name_ is `LEFT`, `RIGHT`, `UP` or
    `DOWN`, case-insensitive.

        --mark RIGHT='>>' --mark LEFT='<<'

    `LEFT_END`, `RIGHT_END`, `UP_END` and `DOWN_END` are the marks of
    the ends, where there is nothing in that direction.  They are empty by
    default.  Next labels are `[ 1 >` on the first pane of a row and
    `< 9 ]` on the last.

        --label S=' %L %n %R ' --mark LEFT_END='[' --mark RIGHT_END=']'

- **--page-label** _position_=_string_

    Place a label string on the border of the entire page.  Unlike
    `--label` which places labels on individual panes, this option places
    a single label spanning the full-width border line.  Positions,
    placeholders, and `@`_N_ offset syntax are the same as `--label`.

    When both `--label` and `--page-label` are specified, pane labels
    are applied first, then page labels are overlaid on top.

        seq 100 | ansicolumn -P --label NW=Title --page-label SE=%p --2up

- **--colormap**=_spec_, **--cm**=_spec_

    Specify color mapping.  This option can be used multiple times.
    The _spec_ is in the form of `LABEL=COLOR`.  Available labels are:

        TEXT          text color
        BORDER        border color
        BORDER_LABEL  border label color

    For example, to set the border color to red:

        --cm=BORDER=R

    To set the border label color:

        --cm=BORDER_LABEL=RD

    See [Getopt::EX::Colormap](https://metacpan.org/pod/Getopt%3A%3AEX%3A%3AColormap) for color specification details.

- **--**\[**no-**\]**ignore-space**, **--**\[**no-**\]**is**

    When the `-t` option is used, leading spaces are ignored by default.  Use the
    `--no-ignore-space` option to disable this.

- **--**\[**no-**\]**white-space**

    Allow white spaces at the top of each pane, or clean them up.  Default
    true.  Negated by the `--document` option.

- **--**\[**no-**\]**isolation**

    Allow the first line of a paragraph (continuous non-blank lines) to be
    isolated at the bottom of a pane.  Default true.  If false, move it to
    the top of the next pane.  A paragraph of one line is not moved.  A
    program which makes the input can keep a title with the text after it;
    see ["CONTROL SEQUENCE"](#control-sequence).  Negated by the `--document` option.

- **--tabstop**=# (DEFAULT: 8)

    Set tab width.

- **--tabhead**=#
- **--tabspace**=#

    Set the head and following space characters.  Both are space by default.
    If the option value is longer than a single character, it is evaluated
    as a Unicode name.

- **--tabstyle**, **--ts**
- **--tabstyle**=_style_, **--ts**=...
- **--tabstyle**=_head-style_,_space-style_ **--ts**=...

    Set how tabs are expanded.  Select `symbol` or `shade` for
    example.  If two style names are combined, like
    `squat-arrow,middle-dot`, use `squat-arrow` for tabhead and
    `middle-dot` for tabspace.

    Shows the available style list if called without a parameter.  Styles
    are defined in the [Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold) library.

- **--ambiguous**=`wide`|`narrow` (DEFAULT: `narrow`)

    Specifies how to treat Unicode ambiguous width characters.  Takes a
    value of `narrow` or `wide`.  Default is `narrow`.

- **--pages**

    Split file content by formfeed characters, and treat each part as an
    individual file.  Use with the `--parallel` option.

    The content is divided as with `--pagebreak`.  A part without a line
    is a file without a line: it keeps its place in the parallel view,
    and gives nothing otherwise, as an empty file does.  No part is made
    after the last form feed.

- **--hi**, **--highlight**\[=_name_\]
- **--no-hi**, **--no-highlight**

    Show source files with syntax highlight.  The language is told from
    the name of the file, or from the first line of a script.  In a
    Markdown file, the code in a fence is colored by the language of the
    fence.  A file
    whose language is not known is shown as it is, and so is the text
    when the command of the highlighter is not installed.  The names of
    the files, shown by `--filename`, are not changed, and the standard
    input is shown as it is.

    _name_ is the highlighter, `pandoc` when it is not given:

        pandoc                 pandoc, by its ansi writer
        sourcehighlight, gnu   source-highlight of GNU Source-highlight,
                               the colors of less
        skylighting, sky       the skylighting command

        ansicolumn --highlight -PC2 *.c
        ansicolumn --hi=gnu -PC2 *.c

    `--no-highlight` turns it off, when `--highlight` is given before
    it, as in `~/.ansicolumnrc`:

        option default --highlight=gnu

    The background of a style of the highlighter, as that of
    `breezedark` of pandoc, is not shown: the lines are of their own
    lengths, and it would end where each line does.  The colors of the
    text are those of the style.

    The highlighters are those of [Text::ANSI::Highlight](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AHighlight).  The files
    are read through [IO::Factotum](https://metacpan.org/pod/IO%3A%3AFactotum), to which
    [Text::ANSI::Highlight::IO](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AHighlight%3A%3AIO) gives the highlighter.

## TABLE OPTIONS

These options work with the `-t` option.

- **-A**, **--table-align**

    Align each field in the table output to the column unit.  If this option
    is specified, the `--output-separator` option is ignored.
    Implicitly enables the `--table` option.

- **-T**, **-TT**, **--table-tabs**

    This option enables the `--table` and `--table-align` options, and
    forces the use of tab characters between items.  The tab width uses the
    value of `--column-unit`.  The `--table-right` and `--table-center`
    options do not take effect.

    If the `-T` option is specified twice, the input separator is set to
    repeating tabs (same as `-rs '\t+'`).  Thus, the `-TT` option can be
    used to reformat tab-aligned text.

- **-R**#, **--table-right**=#

    Right align text in the specified columns.  Multiple columns are separated by
    commas.  Only numbers are supported.

    Parameters are parsed by the [Getopt::EX::Numbers](https://metacpan.org/pod/Getopt%3A%3AEX%3A%3ANumbers) module, so you can
    specify a range of numbers, as in `-R2:5` which is equivalent to
    `-R2,3,4,5`. Option `-R:` makes all fields right-aligned.

- **--table-center**=#

    Center text in the specified columns.  Column specification is the same
    as `--table-right`.  When the remaining space is odd, the extra space
    is placed on the right side (i.e., the text is shifted slightly to the
    left).

- **--item-format**=#

    Apply sprintf-style format to each cell content.  For example,
    `--item-format=' %s '` adds a space before and after each cell.
    This is applied before column width calculation, so the padding
    is included in the column width.

- **--table-wrap-mark**=_string_

    When a cell is wrapped by `-w` or `--cell`, put _string_ at the
    start of its second and later lines, so that a continuation line
    can be told from a new row.  A line which starts after a LINE
    SEPARATOR (see **--table**) is not a continuation, and gets no mark.  The mark takes the place of leading
    space from `--item-format` as far as it is wide; with
    `--item-format=' %s '` and a one-column mark such as `›` (U+203A), column
    widths do not change.

        $ ansicolumn -t -s '|' -w60 --item-format=' %s ' --table-wrap-mark=› table.txt

- **--table-cell-mark**=_string_

    When a cell of the table is wrapped, put _string_ at the start of
    the first line of every non-empty cell in the columns that have a
    wrapped cell, so that the lines where a row starts stand out from the
    continuation lines.  A cell broken into lines by LINE SEPARATORs (see
    **--table**) counts as a wrapped cell here.  Columns without a wrapped
    cell, and a table with no wrapped cell, are left as they are.  The mark takes the place of
    leading space in the same way as **--table-wrap-mark**.  Both can be
    used together.

        $ ansicolumn -t -s '|' -w60 --item-format=' %s ' --table-cell-mark=‣ table.txt

    The example uses `‣` (U+2023).

- **--table-head**=_N_

    Treat the first _N_ rows as a header: **--table-cell-mark** leaves
    them alone.  A row whose cell is wrapped still counts as one row.  A
    Markdown pipe table passed with its separator row is a header of two
    rows.

        $ ansicolumn -t -s '|' -w60 --item-format=' %s ' --table-cell-mark=‣ --table-head=2 table.md

- **--table-group**

    Join the lines of a row which has more than one line, by a wrapped
    cell or a line separator in a cell, into one by GROUP SEPARATOR
    characters (GS, 0x1D), so that `--intact` keeps them in one pane
    (see there).  The rows themselves are lines as usual.

- **-K**#, **--table-remove**=#

    Discard specified columns.  Column numbers are 1-based, and
    negative numbers count from the end (`-0` is the last column,
    `-1` is the second to last).  Multiple columns are separated by
    commas.  Ranges can be specified as `1:3`.

    For example, `--table-remove=1,-0` removes the first and last
    columns.  This is useful when processing pipe-delimited data with
    border characters where the leading and trailing delimiters create
    extra columns.

    Column numbers are parsed by the [Getopt::EX::Numbers](https://metacpan.org/pod/Getopt%3A%3AEX%3A%3ANumbers) module.

- **--table-squeeze**

    Remove columns where all items are empty.  This is useful when
    processing pipe-delimited data with border characters (e.g.,
    Markdown tables `| col1 | col2 |`, MySQL output), where the
    leading and trailing `|` create empty columns.

- **--no-table-tight**

    When the table is fit into the width given by `-w`, the spaces at
    the end of **--item-format** are not counted in the last column, and
    are left out when the table does not fit the width with them.  With
    `--item-format=' %s '`, the text of the last column can go up to the
    right end of the width, where a margin of the page usually follows.
    A table which fits the width with the spaces keeps them.

    **--no-table-tight** keeps the spaces in every case.

- **--padding**

    Pad the last column to its full width.  Normally the last column
    is not padded to avoid trailing whitespace, but this option forces
    all columns including the last to be padded to their calculated
    width.

# CONTROL SEQUENCE

A program which makes the input can tell what a line needs, by a
private OSC sequence at the start of the line:

    ESC ] 2674 ; need=N ESC \

- **need**=_N_

    The line needs _N_ lines in the pane, itself included, as `.ne` of
    [roff(7)](http://man.he.net/man7/roff) does.  When they are not left, the line goes to the top of
    the next pane, and empty lines are left behind.  A heading with
    `need=3` is followed by an empty line and a line of text in the same
    pane.

        $ printf '\033]2674;need=3\033\\Heading\n\ntext\ntext\n'

    When the last of the lines is moved to the next pane by
    `--no-isolation`, because it is the first line of a paragraph, the
    line goes with it.

    When the line is folded, the lines added by folding are needed as
    well.  It is ignored when all the rest of the text fits in the pane,
    and when _N_ is more than the height of a pane.

- **file**=_NAME_

    The name of the file which the text comes from, for `%f` and `%F` of
    a label and the header of `--filename`, in place of that of the command
    line.  It is given at the start of the text, or of each part of `--pages`,
    in a sequence of its own, ahead of the other.  _NAME_ is
    percent-encoded UTF-8: `%`, `;`, control characters and those not in
    ASCII are written as `%XX`.

        $ printf '\033]2674;file=a.txt\033\\a\n\f\033]2674;file=b.txt\033\\b\n' |
            ansicolumn --pages -P10 --label 'NW= %f '

The sequence has no width, and is not left in the output.  Fields are
separated by `;`, and unknown ones are ignored.

# DEFAULT ALIASES

The following options are defined in `App::ansicolumn::default.pm`.

- **--board-color** _fg-color_ _bg-color_

    This option is defined as follows:

        option --board-color \
               --bs=inner-box \
               --cm=BORDER=$<2>,TEXT=$<shift>/$<shift>

    The resulting text is displayed in an _fg-color_ font on an
    _bg-color_ panel.

- **--white-board**
- **--black-board**
- **--green-board**
- **--slate-board**

    Use the `--board-color` option to display text on white, black,
    green, or dark slate panels.

# CALCULATION

For the `--height`, `--width`, `--pane`, `--up` and `--pane-width`
options, besides giving numeric digits, you can calculate the number
using the terminal size.  If the expression contains a non-digit
character, it is evaluated as an RPN (Reverse Polish Notation)
expression with the terminal size pushed on the stack.  The initial
value for `--height` is the terminal height, and the terminal width
for others.

    OPTION              VALUE
    =================   =========================
    --height 1-         height - 1
    --height 2/         height / 2
    --height 1-2/       (height - 1) / 2
    --height dup2%-2/   (height - height % 2) / 2

Space and comma characters are ignored in the expression.  So `1-2/`
and `1 - 2 /` and `1,-,2,/` are all the same.  See `perldoc
Math::RPN` for details.

A `=` before the value is taken away, as [ansifold(1)](https://metacpan.org/pod/App%3A%3Aansifold)
takes the expression: `-w=2/` is the same as `-w 2/`.

The next example selects the number of panes by dividing the terminal
width by 85:

    ansicolumn --pane 85/

If you need to handle the case where the terminal width is less than 85:

    ansicolumn --pane 85/,DUP,1,GE,EXCH,1,IF

This RPN means `$width/85 >= 1 ? $width/85 : 1`.

# STARTUP

This command is implemented with the [Getopt::EX](https://metacpan.org/pod/Getopt%3A%3AEX) module, so the

    ~/.ansicolumnrc

file is read at startup.  If you always want to use
`--no-white-space`, put this line in your `~/.ansicolumnrc`:

    option default --no-white-space

The command can also be extended with custom modules using the `-M`
option.  See `perldoc Getopt::EX` for details.

# INSTALL

## CPANMINUS

    $ cpanm App::ansicolumn

To get the latest code, use this:

    $ cpanm https://github.com/tecolicom/App-ansicolumn.git

# EXAMPLES

[https://github.com/tecolicom/App-ansicolumn/tree/master/images](https://github.com/tecolicom/App-ansicolumn/tree/master/images)

# SEE ALSO

[https://github.com/tecolicom/ANSI-Tools](https://github.com/tecolicom/ANSI-Tools)

[column(1)](http://man.he.net/man1/column),
[https://man7.org/linux/man-pages/man1/column.1.html](https://man7.org/linux/man-pages/man1/column.1.html)

[App::ansicolumn](https://metacpan.org/pod/App%3A%3Aansicolumn),
[https://github.com/tecolicom/App-ansicolumn](https://github.com/tecolicom/App-ansicolumn)

[Text::ANSI::Printf](https://metacpan.org/pod/Text%3A%3AANSI%3A%3APrintf),
[https://github.com/tecolicom/Text-ANSI-Printf](https://github.com/tecolicom/Text-ANSI-Printf)

## Articles (in Japanese)

- [https://qiita.com/kaz-utashiro/items/345cd9abcd8e1f0d81a2](https://qiita.com/kaz-utashiro/items/345cd9abcd8e1f0d81a2)
- [https://qiita.com/kaz-utashiro/items/1cdd71d44eb11f3fb36e](https://qiita.com/kaz-utashiro/items/1cdd71d44eb11f3fb36e)
- [https://qiita.com/kaz-utashiro/items/32e1c2d4c42a80c42422](https://qiita.com/kaz-utashiro/items/32e1c2d4c42a80c42422)
- [https://qiita.com/kaz-utashiro/items/a347628da09638e633ed](https://qiita.com/kaz-utashiro/items/a347628da09638e633ed)

# RELATED WORKS

[https://github.com/LukeSavefrogs/column\_ansi](https://github.com/LukeSavefrogs/column_ansi)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2020-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
