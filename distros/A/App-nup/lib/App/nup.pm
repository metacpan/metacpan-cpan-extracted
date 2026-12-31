package App::nup;

our $VERSION = "2.08";

1;
=encoding utf-8

=head1 NAME

nup - n-up, multi-column paged output for commands and files

=head1 VERSION

Version 2.08

=head1 SYNOPSIS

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

=cut
=head1 DESCRIPTION

B<N-up> (command: C<nup>) is a multi-column paged output tool.
It provides a convenient way to view files or run commands in
n-up layout using the L<App::optex::up> module through C<optex>.

=begin html

<p><img width="1000" src="https://raw.githubusercontent.com/tecolicom/App-nup/main/images/nup.png"></p>

=end html

C<nup> automatically detects the mode based on the first argument:
if it is an existing file, n-up file view mode is used; if it is an
executable command, n-up command mode is used.  Use C<-e> option to
force command mode when needed.

In file view mode, the options of C<nup> can be given after the file
names as well as before them:

    nup file1.txt file2.txt -C2

Options of L<ansicolumn> that C<nup> does not provide are given by
C<--ac> (C<--column-opts>), which works in command mode too:

    nup -C2 --ac --tabstop 4 -- file1.txt file2.txt

In command mode, the arguments after the command name are those of the
command, and C<nup> does not look at them.

Up to version 1.x, the arguments after the first file name were given
to C<ansicolumn> as they were; give them by C<--ac> now.

=head1 LAYOUT

There are three ways to lay out the files.  The number of files makes no
difference: one file, the standard input and the output of a command are
laid out as each of the files is.

=head2 Pages

A file is divided into pages, which fill the width of the screen and go
on below.  The next file starts below it, on a new row.

    nup a b c

        a1 a2
        a3
        b1 b2
        c1 c2
        c3

=head2 A row for each file: -L

With C<-L> (C<--lateral>), all the pages of a file are in one row, as
high as the screen.  Scroll sideways to read on.  The next file is
below.

    nup -L a b c

        a1 a2 a3 ->
        b1 b2
        c1 c2 c3 ->

With the number of rows, as C<-C3,2>, the screen shows as many files,
one above another, and they are scrolled sideways together: a text and its
translation, or two versions of a book, can be read on one screen.

    nup -L -C3,2 alice.en.txt alice.ja.txt

=head2 A column for each file: -V

With C<-V> (C<--parallel>), a file is one column, as long as the file,
not divided into pages.  Scroll down to read on.  The next file is on the
right.  It is good for comparing files, as a text and its translation.

    nup -V a b c

        a  b  c  ->
        |  |  |
        v  v  v

With C<--paginate>, the columns are divided into pages, as high as the
screen, and it is C<-L> with the rows and the columns exchanged.

    nup -V --paginate a b c

        a1 b1 c1 ->
        a2 b2 c2
        a3    c3

=head2 The names and the numbers

The name of the file is at the left of the top border, when there is more
than one, and the page number at the right.  A triangle on each side
tells where there is more: those of the name are for above and below,
and those of the number for the left and the right.  It is filled when
there is a page or a file in that direction, and open at the end.

    ▴ file ▿              ◂ 2/12 ▸

Without pages (C<-V>), the number is that of the file.

=head2 The keys of less

C<j> and C<k> move down and up, and C<h> and C<l> to the left and the right,
by a page or a file.  See L</Keys> for all.

=head1 OPTIONS

=head2 General Options

=over 4

=item B<-h>, B<--help>

Show help message.

=item B<--version>

Show version.

=item B<-d>, B<--debug>

Show what is decided, on stderr, as C<debug: key=value ...>, and the
elements of a list one a line, as C<up_opts: '...'>.  It can be
repeated for the level.  At level 1, C<nup> tells the arguments after
C<NUP_OPTS> and the startup file, the mode and why, the files or the
command and its alias, textconv, the highlighter and whether its
command is found, the layout of the files and the pages, C<LESS>, and
the options for L<App::optex::up>; and L<App::optex::up> tells the
size of the screen and where it comes from, the panes, the pages, the
pager and the keys for C<less>, the style of the highlight for the
background, and the options for C<ansicolumn>.  At level 2 (C<-dd>),
the command lines too.

=item B<-n>, B<--dryrun>

Print the command, quoted for the shell, without running it.  With
C<-d> (C<-dn>), the pipeline which L<App::optex::up> makes, one
command a line, is printed after it, with what both decide, and
nothing else is run.

=item B<-e>, B<--exec>

Force command execution mode. Normally the mode is auto-detected,
but use this option when you want to execute a file as a command.

=item B<--alias>=I<NAME>=I<CMD> I<OPTS>...

Define command alias. When a command matches I<NAME>, it is replaced
by I<CMD> with specified I<OPTS>.  This can be used to add default
options or to substitute a different command.
Multiple C<--alias> options can be specified.

Default aliases:

    bat     bat --style=plain --color=always
    batcat  batcat --style=plain --color=always
    mdcat   mdcat --ansi
    rg      rg --color=always
    tree    tree -C

Example:

    nup --alias='grep=ggrep --color=always' grep pattern file

=item B<-V>, B<-->[B<no->]B<parallel>

Show each file in a column of its own, and the next one on the right.
See L</LAYOUT>.

The screen shows as many columns as fit, but no more than the files, or
the number given by C<-C>, and the others are seen by scrolling sideways.
The files are not divided into pages, unless C<--paginate> is given.
C<-L> makes no difference.

With C<-o> and C<-T>, which are not scrolled, the files which do not fit
are below.

C<--no-parallel> turns it off when it is in C<NUP_OPTS>:

    export NUP_OPTS=-V

=item B<-D>, B<--document>

Enable document mode for ansicolumn.  This mode is optimized for
viewing documents with n-up page-based layout.  Enabled by default.
Use C<--no-document> to disable.

=for comment
--fold is accepted as an undocumented alias for backward compatibility

=item B<-F>, B<-->[B<no->]B<paginate>

C<-F> or C<--no-paginate> disables page mode: the entire content is split
evenly across columns.  Page mode is the default, but for C<-V>, whose
columns are divided into pages by C<--paginate>.

=item B<-A>, B<--auto-paginate>

Automatically disable page mode when only one column fits the
terminal.  This is useful when using C<nup> as C<MANPAGER>,
where single-column page splitting wastes space.  Pages with rows
(C<-C1,2>) are kept.  The border is not drawn
then (C<none>), unless C<--bs> is given, and the text takes the whole width.

It does nothing for more than one file: the border, which has the name
of each file, is kept, and so are the pages.

=item B<-L>, B<--lateral>

Put all the pages of a file in one row, however wide it becomes, and the
next file below.  See L</LAYOUT>.

The screen shows the same number of panes as without this option:
as many as fit, or the number given by C<-C>.  With C<-C4>, four
pages are on the screen at a time, each a quarter of it wide.

The triangles on the sides of the page number are the C<%L> and C<%R> of the C<--label> option
of C<ansicolumn>; give other marks by its C<--mark>
(C<--ac --mark RIGHT=E<gt>E<gt> --mark RIGHT_END= -->).

When the pager is C<less>, C<nup> adds
C<< -S --shift=I<N> --rscroll=- >> to it, where I<N> is the width of
a pane: the lines are not wrapped, and the right and left arrow keys
move by one page.  See L</Keys> for the keys.

The options are added to C<NUP_PAGER>, C<NUP_PAGE_PAGER> and
C<--pager> as well when the command is C<less>; another pager is used
as it is, and has to be told not to wrap the lines.

See L</"LESS INTEGRATION"> for what works with the versions of
C<less>, and for the build of C<less> in tecolicom/tap, with which
the screens are the same as without C<-L>.

    nup -L man perlfunc
    nup -L -C4 README.md
    nup -L -C3,2 alice.en.txt alice.ja.txt

With rows (C<-R>, C<-C3,2>, C<-G>), a row is as high as the screen
divided by the number of them, and the screen shows as many files.
One file takes one of them.

With C<--no-paginate> and one input, which has nothing to put on the
right, and with C<-o>, which writes the pages as without it, this
option is ignored.  It cannot be used with PDF output (C<-T>).
With C<-A>, when only one column fits and no rows are given, it is turned off, and the
page mode as well (C<MANPAGER='nup -A -L'>).  The pages are laid out
once, for the height of the terminal at that time.

=item B<-H>, B<-->[B<no->]B<filename>[=B<name>|B<path>]

Show the name of each file at the left of the top border, when there is
more than one: once for a page, or on each pane with C<-V> and C<-L>.  It is the name without the directories; C<--filename=path>
shows the path as it is given.  Enabled by default.  Use
C<--no-filename> to disable.

With a border style without the top line, as C<frame:bc>, the paths are
in a line above the files side by side, and not shown otherwise.

The triangles on the sides of the name are for the pages and the files
above and below.  They are the C<%U> and C<%D>
of the C<--label> option of C<ansicolumn>; give other marks by its
C<--mark>.  They are not put with C<-o> and C<-T>.

=back

=head2 Layout Options

=over 4

=item B<-C> I<C>[,I<R>], B<--pane>=I<C>[,I<R>]

Set the number of columns (panes), and the number of rows when it is
given after a comma.  For example, C<-C2> creates 2 columns, and
C<-C2,3> creates 2 columns and 3 rows.

=item B<-1> .. B<-9>

Same as C<-C1> .. C<-C9>: C<-2> creates 2 columns, as C<pr -2> does.

=item B<-R> I<N>, B<--row>=I<N>

Set the number of rows.
This option is kept for compatibility and may be removed in the
future.

=item B<-G> I<CxR>, B<--grid>=I<CxR>

Set grid layout.  C<-G2x3> is equivalent to C<-C2,3>.
This option is kept for compatibility and may be removed in the
future.

=item B<-P> I<N>, B<--page>=I<N>

Set the page height in lines.  With C<-V>, it is used with
C<--paginate>.

=item B<-S> I<N>, B<--pane-width>=I<N>

Set the pane width in characters. Default is 85.

=item B<-w> I<N>, B<--width>=I<N>

Set the width of the output in characters, in place of that of the
terminal: the panes are made in it as in the terminal, and with C<-L>,
a pane is this width divided by the number of panes.  The pager
still scrolls by the screen of the terminal.  When no terminal is
available, the C<COLUMNS> environment variable gives the width as
well; see L</Terminal Size>.

=item B<--ac> I<OPTIONS> ... B<-->, B<--column-opts> I<OPTIONS> ... B<-->

Give other options to L<ansicolumn>.  The arguments up to C<--> are
taken as they are, and the C<--> is removed:

    nup --column-opts --tabstop 4 -s : -- file
    nup --column-opts --tabstop 4 -- man nup

The options after the C<--> are those of C<nup> again.  To end the
options there, give another C<-->.  A single option can be given
without C<--> as C<--column-opts=--tabstop=4>.

=back

=head2 Style Options

=over 4

=item B<--bs>=I<STYLE>, B<--border-style>=I<STYLE>

Set the border style. Default is C<heavy-box>, and C<none> with
C<-A> in one column.  A style may be followed by the parts to draw,
as C<frame:bc> (the bottom line and the lines between the panes); see L<ansicolumn(1)|App::ansicolumn>.
The margin between the border and the text is not a part of the style:
give C<--inset> to B<ansicolumn>, as C<--ac=--inset=0> for no margin.

=item B<--ls>=I<STYLE>, B<--line-style>=I<STYLE>

Set the line style. Available: C<none>, C<truncate>, C<wrap>, C<wordwrap>.

=item B<--runin>=I<N>, B<--runout>=I<N>, B<--runlen>=I<N>

Set the run-in and run-out widths that L<ansicolumn> uses for line
breaking (kinsoku) when it folds long lines.  C<--runlen> sets both.
They are given to ansicolumn after the values in F<~/.ansicolumnrc>,
so they take precedence.  Without them, ansicolumn uses the values in
F<~/.ansicolumnrc>, or 2.

=item B<--boundary>=C<word>|C<space>|C<none>

Set where L<ansicolumn> may break a line when it folds long lines, as
its C<--boundary> option: C<word> does not break inside an
alphanumeric word, C<space> not inside a sequence of non-space
characters, and C<none> breaks anywhere.  Like C<--runin>, it is
given to ansicolumn after F<~/.ansicolumnrc>.  Without it, ansicolumn
uses the value in the rc file, or C<word> in document mode.

=item B<--cm>=I<SPEC>, B<--colormap>=I<SPEC>

Set color mapping. Specify as C<LABEL=COLOR> (e.g., C<--cm=BORDER=R>).
Available labels: C<TEXT>, C<BORDER>.

=item B<-->[B<no->]B<page-number>

Show page number on the top border of each column, at the right, with
the number of all the pages, as C<3/12>.  With a border style without
the top line, as C<frame:bc>, it is in the middle of the bottom line.
Enabled by default.  Use
C<--no-page-number> to disable.

=item B<--white-board>, B<--black-board>, B<--green-board>, B<--slate-board>

Predefined color schemes for board-style display.

=back

=head2 Text Conversion

=over 4

=item B<--textconv>[=I<EXT,...>]

Enable text conversion for non-text files using
L<App::optex::textconv>.  When any of the specified file extensions
are found in the arguments, the C<textconv> module is loaded to
convert them to text before display.

Default extensions:
C<pdf,docx,docm,pptx,pptm,xlsx,xlsm,jpg,jpeg>.

Use C<--textconv=none> to disable.

=item B<--hi>, B<--highlight>[=I<NAME>], B<--no-highlight>

Color the source files by their syntax in file view mode.  Enabled
by default, and done when the command of the highlighter and
L<Text::ANSI::Highlight::IO> are installed; nothing changes without
them.
C<ansicolumn> reads each file through the highlighter, with the language
told from the name of the file, or from the first line of a script.
In a Markdown file, the code in a fence is colored by the language of
the fence.
A file whose language is not known is shown as it is, and so is a
file which has ANSI sequences already.  The file names in the headers
are not changed.

I<NAME> is the highlighter:

    pandoc                 pandoc, by its ansi writer (default)
    sourcehighlight, gnu   source-highlight of GNU Source-highlight,
                           the colors of less
    skylighting, sky       the skylighting command

    brew install pandoc
    brew install source-highlight
    brew install skylighting

A style of the highlighter can be given after the name and a colon,
a name of its own or a file: C<--highlight=pandoc:haddock>,
C<--hi=gnu:esc256>.  Without it, the style is that of
L<Text::ANSI::Highlight> for the background: C<ajisai> on a light
one, and C<hydrangea>, C<ajisai> in light colors, on a dark one, which
is told by C<TERM_BGCOLOR>.  See L<Text::ANSI::Highlight/STYLES>.

Set the one to use in C<NUP_OPTS>:

    export NUP_OPTS=--highlight=sourcehighlight

Use C<--no-highlight> to disable.  C<--hi> is the short name of the
option, and C<sky> and C<gnu> are those of the highlighters:
C<--hi=gnu>, C<--no-hi>.

=back

=head2 Pager Options

=over 4

=item B<--pager>=I<COMMAND>

Set the pager command. Default is C<NUP_PAGER> or C<less +Gg>.
When page mode is active, C<NUP_PAGE_PAGER> takes precedence over
C<NUP_PAGER>.
It is not active with C<-V>, unless C<--paginate> is given.
The C<PAGER> variable is not used to avoid an infinite loop when
C<PAGER> is set to C<nup>.
C<+Gg> makes C<less> read all input before displaying, so that the
percentage works; see L</"LESS INTEGRATION"> for the settings of
C<less>.

C<less> stays until C<q> is typed, also when the output fits on one
screen.  Give it C<-F> (C<--quit-if-one-screen>) to end then:

    export NUP_PAGER="less -F +Gg"

Use C<--pager=> (empty) or C<--no-pager> to disable pager.

=item B<--no-pager>

Disable pager.

=back

=head2 PDF Output

=over 4

=item B<-T> I<DEVICE>, B<--device>=I<DEVICE>

Set the device to show the output on.  The default is C<tty>, the
terminal.  Any other device is a paper, and the output is printed to
PDF by C<ansi2pdf>, instead of being shown on the terminal.

The name of a paper is the one for the C<-p> option of C<ansi2pdf>,
such as C<a4>, C<a3>, C<b5> or C<letter>.  A paper is used in
landscape orientation.  The letter C<p> or C<l> after the name gives
the orientation: C<a4p> is A4 in portrait, and C<a4l> is A4 in
landscape.  The device C<pdf> is the default paper of C<ansi2pdf>, A4.

    nup -T a4 man nup > nup.pdf     # A4, landscape
    nup -T a4p -C1 man nup | lpr    # A4, portrait

A sheet of paper takes the place of the terminal, and C<ansi2pdf>
takes the place of the pager.  The size of a sheet in columns and
lines is asked to C<ansi2pdf>, the output is formatted for that size
in the same way as for a terminal, and each screen is printed on a
sheet as it is.  The default is a landscape A4 sheet of 60 lines,
which has room for two panes of the default width.

=item B<-o> I<FILE>, B<--output>=I<FILE>

Write the output to I<FILE>.  When the name ends with C<.pdf>, the
output is PDF without C<-T> as well.

    nup -o nup.pdf man nup          # A4, landscape
    nup -T a3 -o nup.pdf man nup    # A3, landscape

Otherwise, what is shown on the terminal is written to the file as it
is, with the ANSI sequences and in the size of the terminal, and the
pager is not used.  C<-T tty> does so for a name ending with C<.pdf>
as well.

    nup -o nup.txt man nup          # the same as --no-pager > nup.txt

=item B<--geometry>

Print the kind and the size of the device, and the panes and the
border in them, as C<key=value> separated by spaces, and exit.  No
file is read and no command is run.

    $ nup -T a4p --geometry
    device=pdf width=100 lines=60 panes=1 top=1 bottom=1 left=1 center=2 right=1 inset=1,1 span=96 height=60
    $ nup -o nup.pdf -P 80 --geometry
    device=pdf width=275 lines=80 panes=3 top=1 bottom=1 left=1 center=2 right=1 inset=1,1 span=87 height=80

C<device> is C<tty> or C<pdf>, and C<width> and C<lines> are the size
of the device in columns and lines.  C<panes> is the number of the
panes in a row.  The rest are told by B<ansicolumn --ask-geometry>
(see L<ansicolumn(1)|App::ansicolumn>), with the options which B<nup>
gives to it: the lines of the top and the bottom of the border
(C<top>, C<bottom>), the columns of the lines on its left and right
edges and between the panes (C<left>, C<right>, C<center>), the margin
on the left and the right of the text (C<inset>), the width of a pane
inside them (C<span>) and the height of a page (C<height>).
They are not printed with an B<ansicolumn> without the option.

For a paper, the size is that of a sheet, which follows C<-T>, C<-o>,
C<-P>, C<-w>, the number of rows and C<--pdf-opts>.  For the terminal,
it is the size of the terminal, or the width given by C<-w>, and in
herdr, with B<less> on the alternate screen, the column more which
B<nup> uses there: it is the size for the output to the terminal.  This
is for a program that formats text before giving it to C<nup>, as
L<mdee(1)|App::mdee> does.

=item B<--pdf-opts>=I<OPTIONS>

Give other options to C<ansi2pdf>, such as the number of lines on a
sheet, the margin and the fonts.  They are given after the paper, so
they take precedence.

    nup -o nup.pdf --pdf-opts='-l 80 -m 15' man nup

=back

The C<-P> option sets the number of lines of a page for PDF as well:
a sheet has that many lines for each row.  The C<-w> option sets the
number of columns of a sheet.  The font size follows them, and the one
that is not given is decided to fill the sheet.  With neither of them, a
sheet has 60 lines.

    nup -o nup.pdf -P 80 man nup         # 80 lines on a sheet
    nup -o nup.pdf -C2,2 -P 40 man nup   # 2x2 pages of 40 lines
    nup -o nup.pdf -C3 -w 300 file       # 300 columns on a sheet

=head2 Terminal Size

The terminal size is taken from the controlling terminal
(C</dev/tty>).  When it is not available, as when C<nup> is run
without a terminal, the C<COLUMNS> environment variable gives the
width (default 80), and C<LINES> gives the height (default 24) used
to split the screen when the number of rows is set, as in C<-C2,2>:

    COLUMNS=170 nup -C2 file1.txt file2.txt

The C<-w> option gives the width in place of the terminal.

In a pane of L<herdr|https://herdr.dev> (C<HERDR_PANE_ID> is set),
the last column is kept for the scroll bar of herdr, but not on the
alternate screen, where the pane is one column wider than the terminal
tells.  When the output goes to C<less> on the alternate screen, which
is not the case with C<-X> (C<--no-init>) or C<-F>
(C<--quit-if-one-screen>) in the pager command or in C<LESS>, C<nup>
asks C<herdr pane layout> for the width of the pane, and makes the
output a column wider, to the right end of the pane.

=head1 LESS INTEGRATION

C<nup> is made to be used with C<less>.  It sets environment
variables for C<less> (see L</ENVIRONMENT>), and adds options to it
for C<-L>.  Some of them need a recent version, and a patched build
of C<less> does more for the pages of C<nup>.

=head2 Keys

C<nup> gives these keys to C<less> 661 or later.  The arrow keys do the
same as C<h>, C<j>, C<k> and C<l>.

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

With C<-L>, space and C<b> move by all the pages on the screen.  The keys
to go down and up keep the place in the row: a file with fewer pages may
have none there, and C<H> goes back to the left end.  With rows (C<-C3,2>),
they move by one file.  When all the files are on the screen, there is
nothing to go down to, and they do nothing.

The help of C<less> on C<h> and C<H> is then on no key, and C<g> and
C<G> no longer go to the first and the last line; C<K> and C<J> do.
A count before C<.> is taken for a decimal point of the number by
C<less>; give it to the right arrow instead, as C<3> and the right
arrow.

The pages fill the screen and go on below, and a line down would show
them cut in the middle.  So C<j>, C<k> and the like move by the screen, as space and C<b>
do.  C<e> and C<y> are left to move by the line.  With rows (C<-C2,2>), they move
by the height of a pane, so that the lower pages come to the top.
C<LESS_LINES> is set, unless it is set already, when the rows leave some
lines of the screen, so that the pages stay in place.

The keys are put in the C<LESSKEY_CONTENT> environment variable.  When
it is set, they are added after it, in a C<#command> section, so that
they win over the same keys there and in F<~/.lesskey>; the other keys
stay as they are.

C<NUP_LESSKEY> gives the keys in place of those of C<nup>, in the
same way, and they do not change with the panes or the C<less>.  Set
it empty not to add any keys, and C<LESSKEY_CONTENT> is left as it
is:

    export NUP_LESSKEY=

To write your own, these are the actions C<nup> uses, with three panes
on the screen:

    left-scroll           one page to the left
    right-scroll          one page to the right
    noaction \e)\e)\e)    the next screen
    noaction \e(\e(\e(    the previous screen
    no-scroll             the left end of the row
    end-scroll            the right end of the row

C<noaction> does nothing and then types the keys after it, here
ESC-) or ESC-( three times.  It cannot type the arrow keys, so ESC-)
and ESC-( are given the same actions as the right and left arrow.
With C<less> 710 or later, C<right-limit-scroll>, which stops at the
right end, is used in place of C<right-scroll>.  The keys are written
in one line, joined by C<;>, as C<h left-scroll;l right-scroll;...>,
and space is written C<\ >, a backslash and a space.

C<NUP_LESSKEY> is for the row of C<-L> and C<-V>; when it is set, the keys
of the pages without them are not added either.

=head2 Versions

=over 4

=item C<less> 590

C<--file-size> makes C<less> read all input before displaying, as
C<+Gg> of the default pager does.  The C<less> 581 of macOS does not
have it, so C<+Gg> is the default.  Set C<NUP_PAGER> to use it:

    export NUP_PAGER="less --file-size"

=item C<less> 661

C<LESSKEY_CONTENT> is read, which C<-L> uses to put its keys:
C<h>, C<l>, C<,>, C<.>, the arrow keys, ESC-( and ESC-), C<H>, C<L>, C<g>, C<G>,
C<E<lt>>, C<E<gt>>, space, C<f>, C<b>, C<j>, C<k>, C<d>, C<u>, C<^D>, C<^U>,
the return key, C<J> and C<K>.
Without C<-L>, the keys are C<j>, C<k>, the down and up arrows, C<d>,
C<u>, C<^D>, C<^U>, the return key, C<J> and C<K>.
An older C<less> ignores it.

=item C<less> 710

C<right-limit-scroll> stops at the right end of the lines.  C<-L>
puts it on C<l>, C<.>, the right arrow and ESC-), in place of C<right-scroll>,
which goes on past the end.

=back

C<nup> runs C<less> with C<--version> and the options below to see its
version, and whether it has them.

=head2 The Build in tecolicom/tap

L<tecolicom/tap|https://github.com/tecolicom/homebrew-tap> has a build
of C<less> with patches for the pages of C<nup>
(L<kaz-utashiro/less|https://github.com/kaz-utashiro/less>).  It adds
two options:

=over 4

=item B<--align-record>=I<N>

A search shows the whole record (page) that has the match from the
top of the screen, instead of the matching line, so that the pages
stay in place.  I<N> is the lines of a record; C<-1> is the height
of the screen less the prompt line, which is the height of the pages
of C<nup>.  A repeated search goes on from the next record.
C<nup> adds C<--align-record=-1> when the output has pages and the
C<less> has it, unless the option is given in the pager command or in
C<LESS>.

=item B<--align-shift>

The horizontal shift stays at a multiple of the C<--shift> amount, the
width of a pane with C<-L>, so that the panes are always at the edge
of the screen.  C<-L> adds this option when the C<less> has it, and
the screens are then the same as without C<-L>: space, C<b>, C<G> and
C<E<gt>> move by the screens, the last screen shows the last pages
and the rest of it is blank, and C<n> and C<N> skip the matches on
the screen and move by the screens to the next page that has one.
C<l>, C<.> and the right arrow go on until the last page is at the left
edge.  For this, the keys of C<-L> are given a count instead of being repeated:
with three panes, space and C<b> are
C<3> ESC-) and C<3> ESC-(, and
C<G> and C<E<gt>> are C<3L>, while C<L> shows the end of the row at
the right edge of the screen.

=back

C<app-nup> of the tap has it inside, and C<nup> of C<app-nup> runs it.
It is put apart from the commands of Homebrew, so the C<less> of
Homebrew itself stays as it is.  To use it as C<less> outside of
C<nup>, install it on its own; it cannot be installed together with
the C<less> of Homebrew, which has the same command name:

    brew install tecolicom/tap/less

With either, C<--file-size> can be used in place of C<+Gg>:

    export NUP_PAGER="less --file-size"

=head1 STARTUP FILE

C<nup> reads the startup file of L<Getopt::EX>, when the L<getoptex>
command is installed with it:

    ~/.config/nup/nuprc

When it does not exist, F<~/.config/nuprc> or F<~/.nuprc> is read
instead, the first one found.  F<~/.config> is C<$XDG_CONFIG_HOME>
when it is set and not empty.  Options always given and options of
your own are written there:

    option default -L
    option --wide -C3 -S100

The default options go before C<NUP_OPTS> and the command line, so
that those win.  Options defined there are expanded up to the first
C<-->, in command mode as well; to leave the arguments of a command as
they are, put C<--> before the command name (C<nup -- ls --wide>).
They are not expanded after the C<--> which ends C<--ac>; in
C<option default> and C<NUP_OPTS>, which go before the command line,
give options of C<ansicolumn> with C<=> and without C<-->, as
C<--ac=--tabstop=4>.  Set C<GETOPTEX_NO_USER_SETTINGS> to C<nup> not
to read the file.

The file is read by C<getoptex> in its own process: the section after
C<__PERL5__> runs there, and functions defined in it are not used by
C<nup>.  See L<getoptex/RC FILE> for how to write the file.

=head1 ENVIRONMENT

=head2 Read by C<nup>

=over 4

=item C<NUP_OPTS>

Options given before those on the command line, separated by spaces,
so that the options on the command line take precedence.  The default
options of the startup file go before them.  Give options of
C<ansicolumn> here as C<--ac=--tabstop=4>: a C<--> here would stop the
expansion by the startup file (see L</STARTUP FILE>).  This is useful when
C<nup> is called by another command, as C<MANPAGER>:

    NUP_OPTS=-L man perlfunc

=item C<NUP_PAGER>

The pager command, used when C<--pager> is not given.  Default:
C<less +Gg>.  See C<--pager> in L</"Pager Options">.

=item C<NUP_PAGE_PAGER>

The pager command in page mode, used in place of C<NUP_PAGER>.  See
C<--pager> in L</"Pager Options">.

=item C<NUP_LESSKEY>

The keys that C<-L> and C<-V> give to C<less>, in place of those of C<nup>.
Empty for no keys.  See L</Keys>.

=item C<COLUMNS>, C<LINES>

The width and the height of the terminal when C</dev/tty> is not
available.  See L</Terminal Size>.

=back

C<PAGER> is not read, so that it can be set to C<nup>.

=head2 Set by C<nup>

These are set for C<less>, when they are not set already:

=over 4

=item C<LESS>

Default: C<-R>.  Required for ANSI color sequences.

=item C<LESSANSIENDCHARS>

Default: C<mK>.  Recognizes SGR (C<m>) and erase line (C<K>)
sequences.

=item C<LESSUTFCHARDEF>

Default: C<E000-F8FF:p,F0000-FFFFD:p,100000-10FFFD:p>.  Shows the
characters of the Private Use Area, such as the Apple logo at the end
of C<man> of macOS, as they are, which C<less> shows as C<< <U+F8FF> >>
and breaks the border.  If you set C<LESSUTFCHARDEF> yourself, it is
used instead, so include these ranges in it.  C<less> requires the
definitions in ascending order of the codepoints, as in
C<200D:c,E000-F8FF:p,F0000-FFFFD:p,100000-10FFFD:p>.

=item C<ANSICOLOR_NO_RESET_EL>

Default: C<1>, when the output goes to a pager.  It is for the colors
of the output, not for C<less>: the erase line (C<ESC[K>) after the
end of a color, which L<Term::ANSIColor::Concise> puts by default,
takes away the character in the last column of the screen, as the
right side of the border, when C<less> wraps the lines (without
C<-L>).  The lines of C<nup> are as wide as the screen, and do not
need it.  See RESET SEQUENCE in L<Term::ANSIColor::Concise>.

=back

C<-L> adds its keys to C<LESSKEY_CONTENT>, after those already in
it.  See C<-L> in L</"General Options">.

=head1 EXAMPLES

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

Using C<nup> as a C<MANPAGER>:

    export MANPAGER="nup -A"

=head1 INSTALLATION

=head2 Homebrew

Use L<tecolicom/tap|https://github.com/tecolicom/homebrew-tap>:

    brew tap tecolicom/tap
    brew install app-nup

It comes with the build of C<less> in the same tap, which C<nup> runs;
see L</"LESS INTEGRATION">.

=head2 CPAN

Using L<cpanminus|https://metacpan.org/pod/App::cpanminus>:

    cpanm -n App::nup

=head1 DIAGNOSTICS

Both stdout and stderr of the command are merged and passed through
the n-up output filter.  Error messages will appear in the paged output.

=head1 EXIT STATUS

The exit status of the executed command is not preserved because
the output is passed through a filter pipeline.

=head1 SEE ALSO

L<App::optex::up> (bundled), L<optex>, L<getoptex>, L<Getopt::EX>

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright © 2025-2026 Kazumasa Utashiro.

This software is released under the MIT License.
L<https://opensource.org/licenses/MIT>

=cut
