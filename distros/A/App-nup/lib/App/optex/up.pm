package App::optex::up;

our $VERSION = "2.08";

=encoding utf-8

=head1 NAME

up - optex module for multi-column paged output

=head1 SYNOPSIS

    optex -Mup command ...

    optex -Mup -C2 -- command ...

    optex -Mup -C2,2 -- command ...

=head1 DESCRIPTION

B<up> is a module for the B<optex> command that pipes the output
through L<App::ansicolumn> for multi-column formatting and a pager.
The name comes from the printing term "n-up" (2-up, 3-up, etc.) which
refers to printing multiple pages on a single sheet.

The module automatically calculates the number of columns based on the
terminal width divided by the pane width (default 85 characters).
The terminal size is taken from the controlling terminal (C</dev/tty>);
when it is not available, the C<COLUMNS> environment variable gives the
width (default 80), and C<LINES> gives the height (default 24) used
when the number of rows is set, as in C<-C2,2>.
The C<-w> (C<--width>) option of C<ansicolumn>, given to this
module or to C<ansicolumn>, gives the width in place of the
terminal: the panes are made in it, with C<--lateral> too.
In a pane of herdr, the output to C<less> on the alternate screen
is made a column wider than the terminal, to the right end of the
pane: see L<nup/Terminal Size>.

Both stdout and stderr are merged and passed through the filter, so
error messages are also displayed in the multi-column paged output.

The pager command is taken from the C<NUP_PAGER> environment variable
if set, otherwise defaults to C<less +Gg>.  When page mode is
active, the C<NUP_PAGE_PAGER> environment variable is consulted
first.
The environment variables are named after the L<nup> command, a
wrapper for this module.  The C<PAGER> variable is not used to avoid
an infinite loop when C<PAGER> is set to C<nup>.  Use the C<--pager>
option to specify a different pager on the command line.

C<+Gg> causes C<less> to read all input before displaying, which may
take time for large output, but prevents empty trailing pages from
being shown.
The C<--file-size> option of C<less> 590 (June 2021) and later does
the same as C<+Gg>; it is not the default because older versions,
such as the C<less> 581 that comes with macOS, do not have it and
print an error message for it.  Set C<NUP_PAGER> to use it:

    export NUP_PAGER="less --file-size"

=head1 OPTIONS

Module options must be specified before C<--> separator.

=over 4

=item B<-C> I<C>[,I<R>], B<--pane>=I<C>[,I<R>]

Set the number of columns (panes) directly, and the number of rows
when it is given after a comma.  For example, C<-C2> creates 2
columns, and C<-C2,3> creates a 2-column, 3-row layout (6-up).  The
page height is calculated by dividing the terminal height by the
number of rows.

=item B<-R> I<N>, B<--row>=I<N>

Set the number of rows.
This option is kept for compatibility and may be removed in the
future.

=item B<-G> I<CxR>, B<--grid>=I<CxR>

Set the grid layout.  C<--grid=2x3> or C<--grid=2,3> is equivalent to
C<-C2,3>.
This option is kept for compatibility and may be removed in the
future.

=item B<-S> I<N>, B<--pane-width>=I<N>

Set the pane width in characters.  Default is 85.  When B<--pane> is
not specified, the number of panes is calculated by dividing the
terminal width by this value.

=item B<--bs>=I<STYLE>, B<--border-style>=I<STYLE>

Set the border style for ansicolumn.  Default is C<heavy-box>, and
C<none> with C<-A> in one column.
See L<App::ansicolumn> for available styles.

=item B<--no-paginate>

Disable page mode.  Without pagination, the entire content is
split evenly across columns.  Page mode is the default.

Note that L<App::ansicolumn> puts multiple files side by side by itself.
The L<nup> command gives C<--no-parallel> without C<-V>, and this
option with it, unless C<--paginate> is given.

=item B<--name-label>=I<format>

Show the name of each file at the left of the top line of the border, by
the placeholders of C<--label> of L<App::ansicolumn>, C<%f> or C<%F>:
once for a page, or on each pane with C<--lateral> and C<-V>.  When the
border style has no top line, C<--filename> of B<ansicolumn> is used for
C<-V>.  The L<nup> command gives it.

=item B<--number-label>=I<format>

Show the number of each pane on the border, by the placeholders of
C<--label> of L<App::ansicolumn>, as C<%n/%N>.  It is at the right of the
top line, or in the middle of the bottom line when the border style has
no top line.  The L<nup> command gives it.

=item B<-A>, B<--auto-paginate>

Automatically disable page mode when only one column fits the
terminal.  The border is not drawn then (C<none>), unless
C<--bs> is given, and the text takes the whole width.  It does nothing
for more than one file (C<--no-parallel>, or C<-V> without C<--files=1>).

=item B<--files>=I<N>

The number of the files, for C<-V> of C<ansicolumn>, which makes each a
column: the screen has no more panes than that.  C<0> is for a number
not known.  The L<nup> command gives it.

=item B<-L>, B<-->[B<no->]B<lateral>

Put all the pages in one row, however wide it becomes.  The screen
shows as many panes as without this option, as many as fit or the
number given by C<-C>, and the row goes on to the right: the panes
are given to C<ansicolumn> by their width (C<-S>), the same as without
this option, in a very large output width.

When the pager is C<less>, C<< -S --shift=I<N> --rscroll=- >> is
added to it, where I<N> is the width of a pane, so that the lines are
not wrapped and the arrow keys move by one page.  Keys are added to
C<LESSKEY_CONTENT> (less 661 or later), after the keys of the user,
or those of C<NUP_LESSKEY> in their place, none when it is empty:
C<h> and C<l>, C<,> and C<.>, and ESC-( and ESC-), move by one page
as the arrow keys, C<H> and C<L> go to the left and the right end,
and so do C<g> and C<G>, C<E<lt>> and C<E<gt>>, and space, C<f> and C<b>
move to the right and to the left by the panes on the screen.  Each
file has a row of its own, and C<j> and C<k>, the down and up arrows,
C<d> and C<u>, C<^D> and C<^U>, and the return key move to the next and
the previous file, and C<J> and C<K> to the last and the first one,
without a shift; they do nothing with one file.  With less 710 or
later, C<l>, C<.>, the right arrow and ESC-) stop at the right end.
The build of less in tecolicom/tap does more; see
L<nup/"LESS INTEGRATION">.

With C<-V> of C<ansicolumn>, each file is a column of the row, and the
L<nup> command gives this option for it.  Only C<h>, C<l>, C<,>,
C<.>, the arrow keys, ESC-( and ESC-), C<H>, C<L>, C<E<lt>> and
C<E<gt>> are put in C<LESSKEY_CONTENT>, and, unless C<--no-paginate> is
given, the keys to go down and up, to move by the page.

With C<--no-paginate>, one input without C<-V> makes a column of each
line.

It is ignored with C<--output>, which writes the pages as without it.
With rows (C<-R>, C<-C2,2>, C<-G>), the screen shows as many files, one
above another.  It cannot be used with PDF output
(C<--device>).  With C<--auto-paginate>, when only one column fits
and no rows are given, it is turned off, and the page mode as well: one column has nothing
to put on the right.

Without this option, when the output has pages and the pager is
C<less>, C<j> and C<k>, the down and up arrows, C<d> and C<u>, C<^D>
and C<^U>, and the return key are put in C<LESSKEY_CONTENT> to move by the screen as space and C<b> do,
or by the height of a pane when the number of rows is set, and
C<J> and C<K> to go to the last and the first page, unless
C<NUP_LESSKEY> is set.

=item B<--pager>=I<COMMAND>

Set the pager command, overriding the environment variables.
Default is C<NUP_PAGE_PAGER> (page mode only), C<NUP_PAGER>, or
C<less +Gg>.

=item B<--no-pager>

Disable pager.  Output goes directly to stdout.

=item B<--device>=I<DEVICE>, B<-T> I<DEVICE>

Set the device to show the output on.  The default is C<tty>, the
terminal.  Any other device is a paper, and the output is printed to
PDF by C<ansi2pdf>.  The name of a paper is the one for the C<-p>
option of C<ansi2pdf>, as C<a4> or C<a3>, and C<p> or C<l> after it
gives the orientation, as C<a4p> for A4 in portrait.  A paper without
it is used in landscape.  The device C<pdf> is the default paper of
C<ansi2pdf>.

The size of a sheet of paper in columns and lines, which
C<ansi2pdf --geometry> tells, is used in place of the terminal size,
and C<ansi2pdf> is used in place of the pager.  Each screen is
printed on a sheet as it is.  The start of each pane is marked for
C<ansi2pdf> (C<ansicolumn --pane-osc>), which puts the text in the
PDF pane by pane, so that a pane is selected and copied as a whole.

=item B<--output>=I<FILE>, B<-o> I<FILE>

Write the output to I<FILE>.  When the name ends with C<.pdf>, the
output is PDF without C<--device> as well.  Otherwise, what is shown
on the terminal is written to the file as it is, with the ANSI
sequences, and the pager is not used.

The page height given by C<-P> (C<--page>) is the number of lines of
a page here too: a sheet has that many lines for each row.  The width
given by C<-w> (C<--width>) is the number of columns of a sheet.  The
font size follows them, and the one that is not given is decided to
fill the sheet.  The default is 60 lines on a sheet.

=item B<--geometry>

Print the kind of the device, C<tty> or C<pdf>, its size in columns
and lines, the number of the panes, and the border and the width of a
pane, as C<key=value> separated by spaces (see L<nup(1)|App::nup> for
the keys), and exit without running the command.  For a paper, the size is that of a sheet, which follows
C<--device>, C<--output>, C<--page>, C<--width>, the number of rows
and C<--pdf-opts>.  For the terminal, it is the size of the terminal,
or the width given by C<-w>, and in herdr, with B<less> on the
alternate screen, the column more which nup uses there: it is the
size for the output to the terminal.

=item B<--debug>=I<LEVEL>

Print what is decided to stderr, as C<debug: key=value ...>: the
device, the size of the screen or the sheet and where it comes from,
the panes, the pages, the pager and the keys for C<less>, the
highlighter and its style, and the options for C<ansicolumn>, one a
line as C<ac_opts: '...'>.  At level 2, the command line too.  The
style of the highlighter is told by L<Text::ANSI::Highlight>, which
is loaded only for this.  C<nup -d> gives it.

=item B<--dryrun>

Print the pipeline which would be run, quoted for the shell, one
command a line, and exit without running anything: the command and
C<ansicolumn>, or C<ansicolumn> with the files in file view, and the
pager.  With C<--geometry>, nothing is printed.  C<nup -dn> gives it.

=item B<--pdf-opts>=I<OPTIONS>

Give other options to C<ansi2pdf>, such as C<-l 80> for the number
of lines on a sheet and C<-m 15> for the margin.  They are given
after the paper, so they take precedence.

=item B<--highlight>=I<NAME>

When the command is C<ansicolumn>, give it the option
C<--highlight=>I<NAME>: the files are read through the highlighter of
the name, and shown with syntax highlight.  The highlighters are
those of L<Text::ANSI::Highlight>: C<pandoc>, C<sourcehighlight>
(C<gnu>) and C<skylighting> (C<sky>).  A style of the highlighter can
be after the name and a colon (C<pandoc:breezedark>).  Nothing is done
when L<Text::ANSI::Highlight::IO> is not installed.

=item Other options

Any unrecognized options are passed through to L<App::ansicolumn>.
For example, C<--cm> option can be used to set colormap:

    optex -Mup --cm=BORDER=R -- command

See L<App::ansicolumn> for available options.

=back

=head1 EXAMPLES

Display perldoc output in multiple columns:

    optex -Mup perldoc App::optex::up

=begin html

<p><img width="1000" src="https://raw.githubusercontent.com/tecolicom/App-nup/main/images/nup.png">

=end html

List files in multiple columns with pager:

    optex -Mup ls -l

Use 2 columns:

    optex -Mup -C2 -- ls -l

Set pane width to 100:

    optex -Mup -S100 -- ls -l

Use 2x2 grid (4-up):

    optex -Mup -C2,2 -- ls -l

No pagination:

    optex -Mup --no-paginate -- man perl

Use a different border style:

    optex -Mup --bs=round-box -- ls -l

Output without pager (useful for piping):

    optex -Mup --no-pager -C2 -- ls -l | head

Truncate long lines:

    optex -Mup --ls=truncate -- ps aux

=head1 INSTALL

=head2 Homebrew

Use L<tecolicom/tap|https://github.com/tecolicom/homebrew-tap>:

    brew tap tecolicom/tap
    brew install app-nup

=head2 CPANMINUS

    cpanm App::nup

=head1 SEE ALSO

L<App::nup>, L<https://github.com/tecolicom/App-nup>

L<App::optex>, L<https://github.com/kaz-utashiro/optex>

L<App::ansicolumn>

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright © 2025-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut

use v5.16;
use warnings;

use List::Util qw(max);
use Getopt::EX::Config;
use Term::ReadKey;

sub term_size {
    my @size;
    if (open my $tty, ">", "/dev/tty") {
        @size = GetTerminalSize $tty, $tty;
    }
    @size;
}

# herdr keeps the last column of a pane for its scroll bar, but not
# on the alternate screen, where the pane is one column wider than
# the terminal tells.  Return that width: the width of the pane in the
# layout of herdr, less its border of a column at each side, when it is
# one more than the width of the terminal; nothing otherwise, as when
# herdr cannot tell, or the border is not the one of a column.
sub herdr_alt_width {
    my $tty_width = shift;
    my $id = $ENV{HERDR_PANE_ID} or return;
    my $json = qx{herdr pane layout --pane @{[ shell_escape($id) ]} 2>/dev/null};
    return if $? or $json eq '';
    require JSON::PP;
    my $data = eval { JSON::PP::decode_json($json) } or return;
    my($pane) = grep { ($_->{pane_id} // '') eq $id }
        @{ $data->{result}{layout}{panes} // [] } or return;
    my $width = ($pane->{rect}{width} // 0) - 2;
    $width == $tty_width + 1 ? $width : ();
}

# Whether less shows the output on the alternate screen: not with -X
# (--no-init), nor with -F (--quit-if-one-screen), which does not
# switch the screen when the output is in one screen, as it is not
# known here.  The options are those of the command and of LESS, where
# the first ones may be written without "-".  A letter after "-" is
# taken for these options anywhere, in an argument too, so that the
# screen is not taken for alternate when it may not be.
sub less_alt_screen {
    my $pager = shift;
    for ($pager =~ s/^\s*\S+//r, ' -' . ($ENV{LESS} // '') =~ s/^\s*-?//r) {
        return 0 if /(?:^|\s)-[^-\s]*[XF]/ or /--(?:no-init|quit-if-one-screen)\b/;
    }
    1;
}

sub shell_escape {
    $_[0] =~ s/([<>&|;'"\$`\\ ])/\\$1/gr;
}

# Quote the words of a command for the shell, as mdee does: a word as
# it is when it has none but the safe characters, in '...' otherwise.
sub quote_args {
    join ' ', map {
        /\A[-A-Za-z0-9_.\/:=,+%@]+\z/ ? $_ : "'" . s/'/'\\''/gr . "'"
    } @_;
}

# Take the number given to an option (-X N, -XN, --name N, --name=N) out
# of the options for ansicolumn, and return it.
sub take_option {
    my($argv, $short, $long) = @_;
    my $value;
    for (my $i = 0; $i < @$argv; $i++) {
        if ($argv->[$i] =~ /^(?:-$short|--$long)$/
            and $i < $#$argv and $argv->[$i + 1] =~ /^\d+$/) {
            (undef, $value) = splice @$argv, $i--, 2;
        }
        elsif ($argv->[$i] =~ /^(?:-$short|--$long=)(\d+)$/) {
            $value = $1;
            splice @$argv, $i--, 1;
        }
    }
    $value;
}

my $config = Getopt::EX::Config->new(
    'grid'         => undef,
    'pane-width'   => 85,
    'pane'         => undef,
    'row'          => undef,
    'border-style' => undef,
    'paginate'     => 1,
    'auto-paginate' => undef,
    'lateral'      => undef,
    'pager'        => undef,
    'no-pager'     => undef,
    'device'       => undef,
    'output'       => undef,
    'pdf-opts'     => '',
    'geometry'     => undef,
    'highlight'    => undef,
    'number-label' => undef,
    'name-label'   => undef,
    'files'        => undef,
    'debug'        => 0,
    'dryrun'       => undef,
);

# --debug=N: the decisions on stderr, as "debug: key=value ...", for
# the level N and above.  The elements of an array go one a line, as
# "name: 'value'".
sub debug {
    my $level = shift;
    return if $config->{debug} < $level;
    print STDERR "debug: @_\n";
}

sub debug_list {
    my $name = shift;
    return if $config->{debug} < 1;
    print STDERR "$name: '$_'\n" for @_;
}

# The style of the highlighter NAME (NAME:STYLE gives it), and the
# background, by Text::ANSI::Highlight, which is loaded only for the
# debug: the default style of the highlighter for the background.
sub highlight_style {
    my($name, $style) = split /:/, shift, 2;
    my $mode = eval {
        require Text::ANSI::Highlight;
        Text::ANSI::Highlight::background_mode();
    } // return ('?', '?');
    return ($style, $mode) if defined $style and $style ne '';
    my $module = Text::ANSI::Highlight->highlighter($name) // return ('-', $mode);
    # pandoc takes the styles of skylighting
    $module = 'skylighting' if $module eq 'pandoc';
    my $package = "Text::ANSI::Highlight::$module";
    eval "require $package; 1" or return ('?', $mode);
    no strict 'refs';
    my $dark = ${"${package}::DEFAULT_DARK_STYLE"};
    (($mode eq 'dark' && $dark) || ${"${package}::DEFAULT_STYLE"} // '-', $mode);
}

# --dryrun: print the stages of the pipeline, as mdee -n does, and exit
# without running anything.  With --debug=2, the command is told too.
sub pipeline {
    my @stages = grep { defined and $_ ne '' } @_;
    debug 2, 'command: ' . join ' | ', @stages;
    if ($config->{dryrun}) {
        print join(" \\\n    | ", @stages), "\n";
        exit 0;
    }
}

# The number of panes that the row of --lateral has room for.
our $LATERAL_PANES = 10000;

# Add the keys to LESSKEY_CONTENT.  They go after those of the user,
# in a #command section of their own: the later of the same keys wins,
# and the keys of ~/.lesskey are read before LESSKEY_CONTENT.
sub add_lesskey {
    my $keys = shift;
    return if $keys eq '';
    debug 1, "lesskey=$keys";
    my $user = $ENV{LESSKEY_CONTENT} // '';
    $ENV{LESSKEY_CONTENT} = $user eq '' ? $keys : "$user\n#command\n$keys";
}

# What the less command knows: its version, and whether it has the
# --align-shift and --align-record options of the build in
# tecolicom/tap.  All are told by one run with --version, since an
# unknown option does not make less fail, but only gives a message.
sub less_features {
    my $less = shift;
    my $pid = open(my $fh, '-|') // return (0, 0, 0);
    if ($pid == 0) {
        open STDERR, '>&', \*STDOUT;
        open STDIN, '<', '/dev/null';
        exec $less, '--align-shift', '--align-record=-1', '--version' or exit 1;
    }
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    my($version) = $out =~ /^less (\d+)/m or return (0, 0, 0);
    ($version, map { $out !~ /There is no -*$_\b.* option/ } qw(align-shift align-record));
}

# Size of a sheet of paper in columns and lines, asked to ansi2pdf.
sub pdf_size {
    my $command = shift;
    my $geometry = qx($command --geometry) // '';
    $geometry =~ /^(\d+) (\d+)$/
        or die "Failed to get the page geometry from ansi2pdf.\n";
    ($1, $2);
}

# The border and the width of a pane, as ansicolumn tells them with the
# options (nothing by an older one).
sub ask_geometry {
    my $ask = join ' ', quote_args('ansicolumn', @_, '--ask-geometry');
    map { /^(\w+)=(.*)/ } split ' ', qx($ask </dev/null 2>/dev/null) // '';
}

# --label or --page-label at the position among the options of ansicolumn
sub has_label {
    my $pos = shift;
    join("\0", '', @_) =~ /\0--(?:page-)?label[=\0]\Q$pos\E=/i;
}

sub finalize {
    my($mod, $argv) = @_;
    $config->configure('pass_through')->deal_with($argv,
        'grid|G=s', 'pane-width|S=i', 'pane|C=s', 'row|R=i',
        'border-style|bs=s', 'paginate!',
        'auto-paginate|autopaginate|A',
        'lateral|L!',
        'pager:s', 'no-pager|nopager',
        'device|T=s', 'output|o=s',
        'pdf-opts=s', 'geometry', 'highlight=s', 'number-label=s',
        'name-label=s', 'files=i',
        'debug=i', 'dryrun');
    my @passthru = $config->argv;

    # -V: each file is a column.  --files is the number of them, 0 when
    # the caller does not know it.
    my $side_by_side = grep { $_ eq '-V' } @passthru;
    my $files = $config->{files} // 0;

    ##
    ## Panes and rows: -C C[,R] and -G CxR
    ##

    if (defined(my $pane = $config->{pane})) {
        my($c, $r) = $pane =~ /^(\d+)(?:,(\d+))?$/
            or die "Invalid pane format: $pane (expected C or C,R)\n";
        $config->{pane} = $c;
        $config->{row} //= $r;
    }

    if (my $grid = $config->{grid}) {
        my($c, $r) = $grid =~ /^(\d+)[x,](\d+)$/
            or die "Invalid grid format: $grid (expected CxR or C,R)\n";
        $config->{pane} //= $c;
        $config->{row}  //= $r;
    }

    for ([ pane => 'columns' ], [ row => 'rows' ]) {
        my($key, $name) = @$_;
        die "Invalid number of $name: $config->{$key}\n"
            if defined $config->{$key} and $config->{$key} < 1;
    }

    ##
    ## Device: -T and -o
    ##
    ## The device is the terminal (tty), or a paper (a4, a4p, ... or
    ## "pdf" for the default one).  For a paper, a sheet takes the
    ## place of the screen and ansi2pdf that of the pager.  A file
    ## name ending with .pdf chooses PDF by itself.
    ##

    my $device = $config->{device};
    my $output = $config->{output};
    $device //= 'pdf' if defined $output and $output =~ /\.pdf$/i;
    $device //= 'tty';

    # -o with the terminal: write what would be shown on it
    if (defined $output and $device eq 'tty' and not $config->{geometry}) {
        $config->{pager} = 'cat > ' . shell_escape($output);
        $config->{'no-pager'} = undef;
    }

    ##
    ## --lateral
    ##
    ## All the pages are in one row, scrolled sideways by the pager.
    ## With -V, each file is a column of the row.
    ## With the number of rows, the screen shows as many files, each
    ## in a row of its own.  There is no sheet of paper.
    ##

    # -o writes the pages as without it: the row out of the screen is
    # for the pager
    my $lateral = defined $output ? undef : $config->{lateral};
    if ($lateral) {
        die "--lateral cannot be used with PDF output (-T, -o).\n"
            if $device ne 'tty';
    }

    ##
    ## ansi2pdf command, for a paper
    ##

    # -w (columns of the screen or a sheet), and -P (lines of a page)
    # for a sheet, are among the options of this module, or among the
    # arguments of ansicolumn when it is run directly (optex -Mup
    # ansicolumn FILE -w 100); nup gives them before ansicolumn.  They
    # are taken out: the panes are made in the width, and ansicolumn
    # is given those of them.
    my @lists = (\@passthru,
                 @$argv && $argv->[0] eq 'ansicolumn' ? $argv : ());
    my($width) = grep defined, reverse map take_option($_, 'w', 'width'), @lists;

    my $ansi2pdf;
    if ($device ne 'tty') {
        $ansi2pdf = join ' ', 'ansi2pdf -C1 --no-border -L',
            ($device eq 'pdf' ? () : '-p ' . shell_escape($device)),
            $config->{'pdf-opts'};

        # -P and -w decide the size of a sheet; ansi2pdf decides the
        # one not given
        my($page) = grep defined, reverse map take_option($_, 'P', 'page'), @lists;
        $ansi2pdf .= ' -l ' . $page * ($config->{row} || 1) if $page;
        $ansi2pdf .= " -w $width" if $width;
    }
    debug 1, "device=$device output=" . ($output // '-')
        . " ansi2pdf=" . ($ansi2pdf // '-');

    ##
    ## Size of the screen or the sheet, and the layout in it
    ##
    ## -w is the width of the screen, in place of that of the terminal.
    ## The pager shows the terminal: $screen_width is its width.
    ##

    my($term_width, $term_height) = $ansi2pdf ? pdf_size($ansi2pdf) : term_size();
    my $source = $ansi2pdf ? 'ansi2pdf' : $term_width ? 'tty'
               : $ENV{COLUMNS} ? 'COLUMNS' : 'default';
    $term_width  ||= $ENV{COLUMNS} || 80;
    $term_height ||= $ENV{LINES}   || 24;
    my $screen_width = $term_width;
    $term_width = $width if $width and not $ansi2pdf;
    debug 1, "term=${screen_width}x$term_height ($source)"
        . " width=" . ($width // "-") . " layout_width=$term_width";

    my $pane_width   = $config->{'pane-width'};
    my $cols         = $config->{pane} // max(1, int($term_width / $pane_width));
    # no more columns than the files
    $cols = $files if $side_by_side and $files and !defined $config->{pane} and $files < $cols;
    my $rows         = $config->{row};
    my $height       = defined $rows ? int(($term_height - 1) / $rows) : undef;

    if ($ansi2pdf) {
        # a sheet has no line for the pager, and the pages fill it
        $height = int($term_height / ($rows || 1));
        my $lines = $height * ($rows || 1);
        $config->{pager} = "$ansi2pdf -w $term_width -l $lines"
            . (defined $output ? ' -o ' . shell_escape($output) : '');
        $config->{'no-pager'} = undef;
    }
    debug 1, "pane_width=$pane_width cols=$cols rows=" . ($rows // '-')
        . " height=" . ($height // '-');


    ##
    ## Pager
    ##

    # -A is not for more than one file (nup gives --no-parallel for those
    # one after another): the border has their names, and without it
    # nothing would tell where a file ends
    my $auto = $config->{'auto-paginate'}
        && !($side_by_side && $files != 1)
        && !grep { $_ eq '--no-parallel' } @passthru;

    # -A with --lateral: one column has nothing to put on the right, and
    # --lateral is turned off, so that -A takes the pages away.  The
    # marks of the ends of the row (%L and %R of a label) are taken
    # away as well (MANPAGER='nup -A -L').  Not with the number of rows,
    # which is for the pages.
    if ($lateral and $auto and $cols <= 1 and !defined $rows) {
        $lateral = undef;
        push @passthru, '--mark', 'LEFT_END=', '--mark', 'RIGHT_END=';
    }

    # -A with one column: no pages (unless the number of rows is given,
    # which is for the pages), and nothing for the border to part,
    # so it is not drawn (none), unless --bs is given, and its margin is
    # not taken (--inset=0), to use the whole width
    my $single       = $auto && $cols <= 1 && !$lateral
                       && !defined $rows;
    my $no_page      = !$config->{paginate} || $single;
    my @border       = defined $config->{'border-style'} ? "--bs=$config->{'border-style'}"
                     : $single ? ('--bs=none', '--inset=0') : '--bs=heavy-box';

    # +Gg makes less read all the input first, so that the
    # percentage works.  less 590 has --file-size for this, but the
    # less 581 of macOS does not: +Gg is the default.
    my $pager        = $config->{pager} //
        ((!$no_page && $ENV{NUP_PAGE_PAGER}) || $ENV{NUP_PAGER} || 'less +Gg');

    my($less) = $pager =~ m{^\s*((?:\S*/)?less)(?:\s|$)};
    my($version, $align_shift, $align_record) =
        $less && !$config->{'no-pager'} && ($lateral || !$no_page)
            ? less_features($less) : (0, 0, 0);

    ##
    ## herdr: less on the alternate screen has a column more
    ##
    ## The number of columns is the one made for the width of the
    ## terminal, as the pager is chosen by it.
    ##

    # --geometry tells the width of the output to the terminal, which
    # is not where its own output goes
    if ($source eq 'tty' and !$width and $less and !$config->{'no-pager'}
        and ($config->{geometry} || -t STDOUT) and less_alt_screen($pager)
        and my $alt = herdr_alt_width($screen_width)) {
        debug 1, "herdr: width=$alt on the alternate screen";
        $term_width = $screen_width = $alt;
    }

    ##
    ## Pages with less: a search shows the whole page
    ##
    ## --align-record=-1 of the build in tecolicom/tap takes the screen
    ## as a record, which is what space moves by, and shows the record
    ## from its top instead of the matching line.  The one given by the
    ## user, in the pager or LESS, is left as it is.
    ##

    if ($align_record and !$no_page
        and !grep { /--align-record\b/ } $pager, $ENV{LESS} // '') {
        $pager .= " --align-record=-1";
    }

    ##
    ## --lateral with less: options and keys
    ##
    ## less shows the row without wrapping (-S), and shifts it by the
    ## width of a pane (--shift).  --rscroll=- shows the text in the
    ## last column, where less puts a mark for the lines that go on.
    ##
    ## What less can do, by its version:
    ##
    ##   661  reads LESSKEY_CONTENT (an older one ignores it, and H is
    ##        the help as usual)
    ##   710  has right-limit-scroll, which stops at the right end (an
    ##        older one takes the name for an error: use right-scroll)
    ##   tap  the build in tecolicom/tap has --align-shift, which keeps
    ##        the shift at the boundaries of the panes
    ##

    # The width of a pane, with the space to the next one, is the same as
    # without --lateral: the screen does not need the edges and the
    # center of the border in the same way (frame has one line for two
    # panes, and box:1 a space which the last pane has no need of).
    my $extra = 0;
    if ($lateral) {
        my %ac = ask_geometry(@border, '-DBP', "-w$term_width", "-C$cols", @passthru);
        $extra = ($ac{center} // 0) - ($ac{left} // 0) - ($ac{right} // 0);
    }
    my $lateral_width = max(1, int(($term_width + $extra) / $cols));
    debug 1, "paginate=" . ($no_page ? 0 : 1) . " ("
        . (!$config->{paginate} ? '--no-paginate'
           : $no_page ? '-A with one column'
           : $lateral ? '--lateral' : 'default')
        . ") lateral=" . ($lateral ? 1 : 0) . " lateral_width=$lateral_width";

    # Pages which go on below, with less: the keys to go down and up
    # move by the screen, as space and b do, or by the height of a pane
    # when the screen has rows of them: a line down would show the pages
    # cut in the middle.
    my @page_keys = do {
        my($fwd, $back) = ($rows // 1) > 1
            ? ("noaction ${height}e", "noaction ${height}y")
            : ('forw-screen', 'back-screen');
        ("j $fwd;k $back",
         "\\kd $fwd;\\ku $back",
         "d $fwd;u $back",
         "^D $fwd;^U $back",
         "\\r $fwd;\\n $fwd",
         # the last and the first page
         "J goto-end;K goto-line");
    };

    if ($lateral and $less) {

        # +Gg is not for the row: g and G are its keys below, and G,
        # the key of noaction with --align-shift, would come after g
        # and leave less at the right end.  --file-size (less 590) reads
        # all the input as well: without it, less goes on past the last
        # line, with -c, when a key to go down is typed.
        my $size = $version >= 590 ? ' --file-size' : '';
        $pager =~ s/\s\+Gg(?=\s|$)/$size/;
        $pager .= " -S --shift=$lateral_width --rscroll=-";
        $pager .= " --align-shift" if $align_shift;

        # one page to the right: l, ., the right arrow and ESC-)
        my $right = $version >= 710 ? 'right-limit-scroll' : 'right-scroll';

        # The panes on the screen to the right and to the left: space
        # and b.  With --align-shift, it is a count given to the key;
        # without, a count would change the shift, so the key is typed
        # as many times.  The key is ESC-) or ESC-(, because the arrow
        # keys cannot be written in the string of noaction.
        my $n = max(1, int(($screen_width + $extra) / $lateral_width));
        my($fwd, $back) = map { $align_shift ? "$n$_" : $_ x $n } '\e)', '\e(';

        # The right end: G and >.  With --align-shift, the count makes
        # the last screen the same as without --lateral.
        my $end = $align_shift ? "noaction ${n}L" : 'end-scroll';

        # NUP_LESSKEY gives the keys in place of these; an empty one
        # gives none.
        my $keys = $ENV{NUP_LESSKEY} // join ';',

            # one page: h l , . and the arrows
            "h left-scroll;l $right;, left-scroll;. $right",
            "\\kl left-scroll;\\kr $right;\\e( left-scroll;\\e) $right",

            # the ends of the row
            "H no-scroll;L end-scroll",

            $side_by_side ? (

                # the columns go on downward: g and G are the first and
                # the last line, and < and > go to the ends.  The keys
                # move up and down as usual, or by the page.
                "< no-scroll;> end-scroll",
                $no_page ? () : @page_keys,

            ) : $config->{paginate} ? (

                # with pages: g G < > go to the ends as H and L
                "g no-scroll;G $end;< no-scroll;> $end",

                # the panes on the screen: space, f and b
                "\\  noaction $fwd;f noaction $fwd;b noaction $back",

                # down and up: a file has a row of its own, as high as
                # the screen or a part of it, and they move by the
                # file.  The shift is kept, and nothing moves when all
                # the files are on the screen.
                @page_keys,

            ) : (

                # without pages: the keys move up and down as usual.
                "< no-scroll;> end-scroll",

            );

        add_lesskey($keys);
    }

    ##
    ## Pages without --lateral, with less: keys
    ##
    ## The pages fill the screen and go on below.  NUP_LESSKEY is for
    ## --lateral, and when it is set, these keys are not added.
    ##

    elsif (!$lateral and !$no_page and !defined $ENV{NUP_LESSKEY} and $less) {
        add_lesskey(join ';', @page_keys);
    }

    ##
    ## Rows with less: the height of the screen
    ##
    ## The rows may leave some lines of the screen, and then space, the
    ## end of the text and a search would put the pages out of place.
    ## less takes the screen as that much lower by LESS_LINES.
    ##

    if (defined $rows and !$no_page and $less and !$config->{'no-pager'}
        and my $rest = $term_height - 1 - $height * $rows) {
        $ENV{LESS_LINES} //= -$rest;
    }

    ##
    ## ansicolumn options
    ##
    ## With --lateral, the panes are given by their width in a row
    ## wide enough for any number of them: ansicolumn puts all the
    ## pages in one row.
    ##

    my @ac_opts = (@border, "--cm=BORDER=L13", "-DBP",
                   $lateral ? ("-w" . $lateral_width * $LATERAL_PANES, "-S$lateral_width")
                            : ("-w$term_width", "-C$cols"));
    push @ac_opts, "--height=$height" if defined $height;
    push @ac_opts, "--no-page"        if $no_page;
    # on paper, ansi2pdf puts the text in the order of the panes, told
    # where they start, so that a pane is selected as a whole in a PDF
    push @ac_opts, "--pane-osc"       if $ansi2pdf;
    # The name of the file is at the left of the top line of the border,
    # and the page number at the right.  For a style without the top
    # line, the number is in the middle of the bottom line, and the
    # names of files side by side are in the header of ansicolumn.
    # ansicolumn is asked only for a style of the user.
    my($name, $number) = @$config{qw(name-label number-label)};
    if (defined $name || defined $number and !$config->{geometry}) {
        my $top = 1;
        if (defined $config->{'border-style'}) {
            my %ac = ask_geometry(@border, '--border');
            $top = $ac{top} // 1;
        }
        if (defined $name) {
            # each pane has a file of its own, or goes out of the screen
            my $label = $side_by_side || $lateral ? '--label' : '--page-label';
            # a label of the user at that place is shown in its place
            push @ac_opts, $label, "NW= $name \@1" if $top and !has_label('NW', @passthru);
            # ansicolumn shows the header by default
            push @ac_opts, $top ? '--no-filename' : '--filename' if $side_by_side;
        }
        push @ac_opts, '--label', $top ? "NE= $number \@1" : "S= $number " if defined $number;
    }
    push @ac_opts, @passthru;
    # -V has pages only with --paginate: -P alone does not make them
    push @ac_opts, '--no-page' if $side_by_side and $no_page;
    # the row of --lateral is a page of $LATERAL_PANES panes: it is not
    # filled to its end
    push @ac_opts, '--fillup=pane'
        if $lateral and "@passthru" =~ /(?:^| )--fillup[= ]page(?: |$)/;

    ##
    ## --geometry: print the kind and the size of the device, the
    ## number of the panes, and the border and the width of a pane as
    ## ansicolumn tells them by --ask-geometry, with the options above
    ## (an older ansicolumn tells nothing), as key=value, and exit
    ##

    if ($config->{geometry}) {
        exit 0 if $config->{dryrun};
        my $lines = $ansi2pdf ? $height * ($rows || 1) : $term_height;
        my %ac = ask_geometry(@ac_opts);
        say join ' ', 'device=' . ($ansi2pdf ? 'pdf' : 'tty'),
            "width=$term_width", "lines=$lines", "panes=$cols",
            map { defined $ac{$_} ? "$_=$ac{$_}" : () }
                qw(top bottom left center right inset span height);
        exit 0;
    }

    my $no_pager = $config->{'no-pager'} || $pager eq '';
    debug 1, "pager=" . ($no_pager ? '-' : $pager)
        . " less=$version align_shift=" . ($align_shift ? 1 : 0)
        . " align_record=" . ($align_record ? 1 : 0);

    ##
    ## The Erase Line after a reset takes away the text in the last
    ## column of the screen, as the right side of the border, in the
    ## pager which wraps the lines (see RESET SEQUENCE in
    ## Term::ANSIColor::Concise): the lines are as wide as the screen,
    ## and do not need it.  The setting of the user is kept.
    ##

    $ENV{ANSICOLOR_NO_RESET_EL} //= 1 unless $no_pager;

    ##
    ## The command is ansicolumn (file view mode of nup): give it the
    ## options, and filter its output by the pager
    ##

    if (@$argv && $argv->[0] eq 'ansicolumn') {

        # --highlight=NAME: ansicolumn reads the files in the colors
        # of the highlighter of the name, by Text::ANSI::Highlight::IO.
        # Without the module, ansicolumn fails by the option: look for
        # it, without loading.
        if (my $name = $config->{highlight}) {
            my $io = grep { !ref and -f "$_/Text/ANSI/Highlight/IO.pm" } @INC;
            my $given = $name =~ /\A\w+(?::\S+)?\z/;	# NAME, or NAME:STYLE
            unshift @ac_opts, "--highlight=$name" if $given and $io;
            if ($config->{debug} > 0) {
                my($style, $mode) = $given ? highlight_style($name) : ('-', '-');
                debug 1, "highlight=" . ($name =~ s/:.*//sr) . " io=" . ($io ? 1 : 0)
                    . " style=$style background=$mode"
                    . " TERM_BGCOLOR=" . ($ENV{TERM_BGCOLOR} // '-');
            }
        }
        debug_list 'ac_opts', @ac_opts;

        # the options go before those of the user, which win
        splice @$argv, 1, 0, @ac_opts;

        pipeline quote_args(@$argv), $no_pager ? () : $pager;

        if ($no_pager) {
            return;  # No filter needed
        }
        $mod->setopt(default => "-Mutil::filter --of='$pager' --ef='>&1'");
        return;
    }

    ##
    ## Any other command: filter its output by ansicolumn and the pager
    ##

    debug_list 'ac_opts', @ac_opts;
    pipeline quote_args(@$argv), quote_args('ansicolumn', @ac_opts),
        $no_pager ? () : $pager;

    my $column = join ' ', 'ansicolumn', map { shell_escape($_) } @ac_opts;
    my $filter = ($config->{'no-pager'} || $pager eq '') ? $column : "$column|$pager";
    $mod->setopt(default => "-Mutil::filter --of='$filter' --ef='>&1'");
}

1;
