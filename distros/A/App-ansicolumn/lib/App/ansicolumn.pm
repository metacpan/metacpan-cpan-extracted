package App::ansicolumn;

our $VERSION = "2.04";

use v5.14;
use warnings;
use utf8;
use Encode;
use open IO => 'utf8', ':std';
use Pod::Usage;
use Getopt::EX::Long qw(:DEFAULT Configure ExConfigure);

use Data::Dumper;
use List::Util qw(max sum min any);
use Clone qw(clone);
use Text::ANSI::Fold qw(ansi_fold);
use Text::ANSI::Fold::Util qw(ansi_width);
use Text::ANSI::Printf qw(ansi_printf ansi_sprintf);
use App::ansicolumn::Util;
use App::ansicolumn::Document;
use App::ansicolumn::Table;
use App::ansicolumn::Border;
use Getopt::EX::RPN qw(rpn_calc);

use Exporter 'import';
our @EXPORT_OK = qw(ansicolumn);

# --intact: what joins the lines to be kept intact into one line
# (UNIT SEPARATOR, for now)
our $INTACT_SEP = "\x1F";
# --intact: what joins the lines of a group, kept intact in one pane,
# and the marks of its lines: RECORD SEPARATOR on the first line and
# GROUP SEPARATOR on the others
our $GROUP_SEP   = "\x1D";
our $GROUP_FIRST = "\x1E";
our $GROUP_MARK  = qr/[\x1D\x1E]/;
# --pane-osc: a private OSC, which terminals ignore, at the start of
# each pane, for a program which reads the output, as ansi2pdf
our $PANE_OSC = "\e]7772;\e\\";
# What a program which makes the text tells of a line, by a private OSC
# at the start of it, which terminals ignore:
#
#     ESC ] 2674 ; key=value ; ... ESC \
#
# need=N: the line needs N lines in the pane, itself included, as .ne
# of roff does.  Other keys are ignored.
#
# file=NAME: at the start of the text, or of a part of it divided at a
# form feed, the name of the file it comes from (see file_name).
our $LINE_OSC = qr/^\e\]2674;([^\a\e]*+)(?:\e\\|\a)/;

sub ansicolumn {
    __PACKAGE__->new->perform(@_);
}

my %DEFAULT_COLORMAP = (
    BORDER       => '',
    BORDER_LABEL => '',
    TEXT          => '',
);

use Getopt::EX::Hashed 1.0701; {

    Getopt::EX::Hashed->configure( DEFAULT => [ is => 'rw' ] );

    has debug               => '         ' ;
    has help                => '    h    ' ;
    has version             => '    v    ' ;
    has width               => ' =s w c  ' ;
    has fillrows            => '    x    ' ;
    has table               => '    t    ' ;
    has table_columns_limit => ' =i l    ' , default => -1 ;
    has table_align         => ' !  A    ' ;
    has table_tabs          => ' +  T    ' ;
    has table_right         => ' =s R    ' , default => '' ;
    has table_center        => ' =s      ' , default => '' ;
    has item_format         => ' =s      ' , default => '' ;
    has table_wrap_mark     => ' =s      ' , default => '' ;
    has table_cell_mark     => ' =s      ' , default => '' ;
    has table_head          => ' =i      ' , default => 0  ;
    has table_group         => ' !       ' ;
    has table_remove        => ' =s K    ' , default => '' ;
    has table_squeeze       => ' !       ' ;
    has table_tight         => ' !       ' , default => 1  ;
    has padding             => ' !       ' ;
    has separator           => ' =s s    ' , default => ' ' ;
    has regex_sep           => '    r    ' ;
    has output_separator    => ' =s o    ' , default => '  ' ;
    has document            => ' !  D    ' ;
    has parallel            => ' !  V    ' ;
    has filename            => ' !  H    ' ;
    has filename_format     => ' =s      ' , default => ': %s';
    has ignore_empty        => ' !  I    ' , default => 0 ;
    has pages               => ' !       ' ;
    has up                  => ' :s U    ' ;
    has page                => ' :i P    ' , min => 0;
    has no_page             => '         ' , action => sub { $_->page = undef } ;
    has pane                => ' =s C    ' , default => 0 ;
    has cell                => ' =s X    ' ;
    has pane_width          => ' =s S pw ' ;
    has widen               => ' !  W    ' ;
    has paragraph           => ' !  p    ' ;
    has height              => ' =s      ' , default => 0 ;
    has column_unit         => ' =i   cu ' , min => 1, default => 8 ;
    has margin              => ' =i      ' , min => 0, default => 1 ;
    has tabstop             => ' =i      ' , min => 1, default => 8 ;
    has tabhead             => ' =s      ' ;
    has tabspace            => ' =s      ' ;
    has tabstyle            => ' :s   ts ' ;
    has ignore_space        => ' !    is ' , default => 1 ;
    has linestyle           => ' =s   ls ' , default => '' ;
    has boundary            => ' =s      ' , default => '' ;
    has linebreak           => ' =s   lb ' , default => '' ;
    has runin               => ' =i      ' , min => 0, default => 2 ;
    has runout              => ' =i      ' , min => 0, default => 2 ;
    has runlen              => ' =i      ' ;
    has pagebreak           => ' !       ' , default => 1 ;
    has intact              => ' !       ' ;
    has pane_osc            => ' !       ' ;
    has ask_geometry        => ' !       ' ;
    has border              => ' :s      ' ; has B => '' , action => sub { $_->border = '' } ;
    has no_border           => '         ' , action => sub { $_->border = 'none' } ;
    has border_style        => ' =s   bs ' , default => 'box' ;
    has inset               => ' =s      ' ;
    has label               => ' =s%     ' , default => {} ;
    has page_label          => ' =s%     ' , default => {} ;
    has mark                => ' =s%     ' , default => {} ;
    has white_space         => ' !       ' , default => 2 ;
    has isolation           => ' !       ' , default => 2 ;
    has fillup              => ' :s      ' ; has F => '' , action => sub { $_->fillup = '' } ;
    has fillup_str          => ' :s      ' , default => '' ;
    has ambiguous           => ' =s      ' , default => 'narrow' ;
    has discard_el          => ' !       ' , default => 1 ;
    has padchar             => ' =s      ' , default => ' ' ;
    has colormap            => ' =s@  cm ' , default => [] ;
    has factotum            => ' =s@     ' , default => [] ;
    has highlight           => ' :s   hi ' , action => \&_highlight ;
    has no_highlight        => '         ' , action => sub { $_->highlight = undef } ;
    has no_hi               => '         ' , action => sub { $_->highlight = undef } ;

    has '+boundary'  => any => [ qw(none word space) ] ;
    has '+linestyle' => any => [ qw(none wordwrap wrap truncate) ] ;
    has '+fillup'    => any => [ qw(pane page none), '' ] ;
    has '+ambiguous' => any => [ qw(wide narrow) ] ;

    # --2up .. --9up
    my $nup = sub { $_[0] =~ /^(\d+)/ and $_->up = $1 } ;
    for my $n (2..9) {
	has "${n}up" => '', action => $nup;
    }

    # for run-time use
    has span          => ;
    has panes         => ;
    has border_height => ;
    has current_page  => ;
    has _bl           => ;
    has _pbl          => ;
    has _mk           => ;
    has _total_panes  => ;
    has _cell_fold    => ;	# cells wrapped by the table mode, by width
    has _total_pages  => ;
    has _files_above  => ;	# files before this one, one after another
    has _files_below  => ;

    Getopt::EX::Hashed->configure( DEFAULT => [] );

    has '+help' => sub {
	pod2usage
	    -exitval  => 0,
	    -verbose  => 99,
	    -sections => [ qw(SYNOPSIS VERSION) ];
    };

    has '+version' => sub {
	say "Version: $VERSION";
	exit;
    };

    ### RPN calc for --height, --width, --pane, --up, --pane-width
    has [ qw(+height +width +pane +up +pane_width) ] => sub {
	my $obj = $_;
	my($name, $val) = @_;
	$val =~ s/^=//;		# -w=2/, as ansifold takes it
	$obj->$name = $val !~ /\D/ ? $val : do {
	    my $init = $name =~ /height/ ? $obj->term_height : $obj->term_width;
	    rpn_calc($init, $val) // die "$val: invalid $name.\n";
	};
    };

    ### --ambiguous=wide
    has '+ambiguous' => sub {
	if ($_[1] eq 'wide') {
	    $Text::VisualWidth::PP::EastAsian = 1;
	    Text::ANSI::Fold->configure(ambiguous => 'wide');
	}
    };

    ### --runlen
    has '+runlen' => sub {
	$_->runin = $_->runout = $_[1];
    };

    ### --tabstop, --tabstyle
    has [ qw(+tabstop +tabstyle) ] => sub {
	my($name, $val) = map "$_", @_;
	if ($val eq '') {
	    list_tabstyle();
	    exit;
	}
	Text::ANSI::Fold->configure($name => $val);
    };

    ### --tabhead, --tabspace
    use charnames ':loose';
    has [ qw(+tabhead +tabspace) ] => sub {
	my($name, $c) = map "$_", @_;
	$c = charnames::string_vianame($c) || die "$c: invalid name\n"
	    if length($c) > 1;
	Text::ANSI::Fold->configure($name => $c);
    };

    ### -A
    has '+table_align' => sub {
	if ($_->table_align = $_[1]) {
	    $_->table = $_[1];
	}
    };
    ### -T, -TT
    has '+table_tabs' => sub {
	# incremental behavior
	$_->table_tabs += $_[1];
	if ($_->table_tabs == 1) {
	    # enable -t and -A
	    $_->table = $_->table_align = $_[1];
	} elsif ($_->table_tabs == 2) {
	    # set -rs '\t+'
	    $_->regex_sep = 1;
	    $_->separator = '\\t+';
	}
    };

    has TERM_SIZE           => ;
    has COLORHASH           => default => { %DEFAULT_COLORMAP };
    has COLORLIST           => default => [];
    has COLOR               => ;
    has BORDER              => ;

} no Getopt::EX::Hashed;

sub list_tabstyle {
    my %style = %Text::ANSI::Fold::TABSTYLE;
    my $max = max map length, keys %style;
    for my $name (sort keys %style) {
	my($head, $space) = @{$style{$name}};
	printf "%*s %s%s\n", $max, $name, $head, $space x 7;
    }
}

# --highlight[=NAME]: the value is optional, so Getopt::Long takes
# the word after the option for it.  When the word is a file and not
# the name of a highlighter, it is given back to be read as a file.
sub _highlight {
    my $obj = $_;
    my($name, $value) = @_;
    if ($value ne '' and not _highlighter($value) and -e $value) {
	unshift @ARGV, $value;
	$value = '';
    }
    $obj->highlight = $value;
}

# The name of a highlighter of Text::ANSI::Highlight, or its short name
sub _highlighter {
    my $name = shift;
    eval { require Text::ANSI::Highlight; 1 }
	and defined Text::ANSI::Highlight->highlighter($name);
}

sub perform {
    my $obj = shift;
    local @ARGV = decode_argv(@_);
    ExConfigure BASECLASS => [ __PACKAGE__, "Getopt::EX" ];
    Configure qw(bundling no_auto_abbrev no_ignore_case);
    $obj->getopt || pod2usage(2);

    $obj->setup_options;

    return $obj->ask_geometry_out if $obj->ask_geometry;

    # --mark: an unknown name is an error, with or without a label
    $obj->_marks;

    # The files are read through IO::Factotum when it is loaded
    # (read_files), and this is the only place which knows what it
    # reads them through.
    #
    # --factotum: converters of IO::Factotum, by their names.
    my @names = map { split /,/ } @{$obj->factotum};
    if (@names) {
	eval { require IO::Factotum; 1 }
	    or die "--factotum requires IO::Factotum.\n";
	IO::Factotum::load(@names);
    }
    # --highlight[=NAME]: Text::ANSI::Highlight::IO gives the
    # highlighter of the name to IO::Factotum, the default one without
    # the name.  The background of the highlighter is taken out: the
    # lines are of their own lengths, and the background of each
    # would end where it does.
    if (defined(my $name = $obj->highlight)) {
	eval { require Text::ANSI::Highlight::IO; 1 }
	    or die "--highlight requires Text::ANSI::Highlight::IO.\n";
	eval { Text::ANSI::Highlight::IO->setup($name eq '' ? () : $name,
						 background => 0); 1 }
	    or die $@ =~ s/ at .* line \d+\.?\n\z/\n/r;
    }

    warn Dumper $obj if $obj->debug;

    my @files = $obj->read_files(@ARGV ? @ARGV : '-') or return 1;

    if ($obj->ignore_empty) {
	@files = grep { not $_->is_empty } @files;
    }

    if ($obj->table) {
	my @lines = map { $_->lines } @files;
	$obj->table_out(@lines);
    }
    elsif ($obj->parallel) {
	$obj->parallel_out(@files);
    }
    else {
	$obj->nup_out(@files);
    }

    return 0
}

sub setup_options {
    my $obj = shift;

    ## --parallel or @ARGV > 1
    if ($obj->parallel //= @ARGV > 1) {
	$obj->linestyle ||= 'wrap';
	$obj->widen //= 1;
	$obj->border //= '';
    }

    ## --border takes optional border-style value
    if (defined(my $border = $obj->border)) {
	if ($border ne '') {
	    $obj->border_style = $border;
	}
	$obj->border = 1;
	$obj->fillup //= 'pane';
    }

    ## --linestyle
    if ($obj->linestyle eq 'wordwrap') {
	$obj->linestyle = 'wrap';
	$obj->boundary = 'word';
    }

    ## -P
    if (defined $obj->page) {
	$obj->widen = 1 if $obj->pane and not $obj->pane_width;
	$obj->height ||= $obj->page || $obj->term_height - 1;
	$obj->linestyle ||= 'wrap';
	$obj->border //= 1;
	$obj->fillup //= 'pane';
    }

    ## -U
    if ($obj->up) {
	$obj->pane = $obj->up;
	$obj->widen = 1;
	$obj->linestyle ||= 'wrap';
	$obj->border //= 1;
	$obj->fillup //= 'pane';
    }

    ## -D
    if ($obj->document) {
	$obj->widen = 1;
	$obj->linebreak ||= 'all';
	$obj->linestyle ||= 'wrap';
	$obj->boundary ||= 'word';
	$obj->white_space = 0 if $obj->white_space > 1;
	$obj->isolation = 0 if $obj->isolation > 1;
    }

    ## --colormap
    use Getopt::EX::Colormap;
    my $cm = Getopt::EX::Colormap
	->new(HASH => $obj->{COLORHASH}, LIST => $obj->{COLORLIST})
	->load_params(@{$obj->colormap});
    $obj->{COLOR} = sub { $cm->color(@_) };

    ## --inset
    my @inset;
    if (defined(my $inset = $obj->inset)) {
	$inset =~ /^(\d+)(?:,(\d+))?\z/a or die "$inset: Invalid inset.\n";
	@inset = ($1, $2 // $1);
    }

    ## --border
    if ($obj->border) {
	my $style = $obj->border_style;
	($obj->{BORDER} = App::ansicolumn::Border->new)
	    ->style($style) // die "$style: Unknown style.\n";
	$obj->{BORDER}->inset(@inset) if @inset;
    }

    $obj;
}

sub color {
    my $obj = shift;
    $obj->{COLOR}->(@_);
}

sub parallel_out {
    my $obj = shift;
    my @files = @_;

    my $max_line_length = max map { $_->width } @files;
    $obj->pane ||= @files;
    $obj->set_horizontal($max_line_length);

    # calculate span and set for each file
    if (my $cell = $obj->cell) {
	my @spans = split /,+/, $cell;
	for my $i (keys @files) {
	    my $span = $spans[$i] // $spans[-1];
	    if ($span =~ /^[-+]/) {
		$span += $obj->{span};
		$span < 0 and die "Invalid number: $cell\n";
	    }
	    elsif ($span =~ s/^(<=|[<=])//) {
		my $length = $files[$i]->width;
		$span = $span ? min($length, $span) : $length;
	    }
	    elsif ($span !~ /^\d+$/) {
		die "Invalid number: $cell\n";
	    }
	    $files[$i]->span($span);
	}
    }
    $obj->set_contents($_) for @files;
    return $obj->parallel_pages(@files) if defined $obj->page;
    # the files are not laid out in panes: no group is kept in one
    if ($obj->intact) {
	$_->replace(sub { $_[0] =~ s/^$GROUP_MARK//r }) for @files;
    }
    $_->replace(sub { $_[0] =~ s/$LINE_OSC//r }) for @files;
    # for the labels: every file is a pane
    $obj->{_total_panes} = @files;
    $obj->{_total_pages} = roundup(scalar @files, $obj->pane) / $obj->pane;
    my $column_out = $obj->_column_out;
    for ($obj->current_page = 0; @files; $obj->current_page++) {
	my @rows = splice @files, 0, $obj->pane;
	my @data = map { [ $_->lines ] } @rows;
	my $max_length = max map { int @$_ } @data;
	my @span = map { $_->span // $obj->span } @rows;
	$obj->print_names(\@span, @rows) if $obj->filename;
	$column_out->({ span => \@span, names => [ map $_->name, @rows ] },
	    map {
		push @$_, (($obj->fillup_str) x ($max_length - @$_));
		$_;
	    } @data);
    }
    return $obj;
}

# --filename: the names of the files above their columns
sub print_names {
    my($obj, $span, @files) = @_;
    my $format = join '', (
	(map {
	    my $w = $_ + $obj->border_width('center');
	    "%-${w}.${w}s";
	} @$span[0..$#$span-1]),
	"%s\n");
    ansi_printf $format, map {
	ansi_sprintf $obj->filename_format, $_->name;
    } @files;
}

#
# -V with -P: each file is a column of pages, which go on below.  The
# files which do not fit the width are below, after the last page of
# those before.
#
sub parallel_pages {
    my $obj = shift;
    my @files = @_;
    my $height = $obj->set_vertical([])->effective_height;
    # a column is filled up to the end of its last page
    local $obj->{fillup} = 'pane'
	if defined $obj->fillup && $obj->fillup eq 'page';
    my $column_out = $obj->_column_out;
    my $shown = 0;
    while (my @row = splice @files, 0, $obj->pane) {
	my @pages = map {
	    $obj->set_layout(\my @data, $_->parts);
	    my @page;
	    push @page, [ splice @data, 0, $height ] while @data;
	    push @page, [] if not @page;	# an empty file has its place
	    \@page;
	} @row;
	local $obj->{_files_above} = $shown;
	local $obj->{_files_below} = @files;
	my %opt = (
	    span  => [ map { $_->span // $obj->span } @row ],
	    names => [ map $_->name, @row ],
	    pages => [ map { int @$_ } @pages ],
	);
	$obj->print_names($opt{span}, @row) if $obj->filename;
	for my $p (0 .. max(map { $#$_ } @pages)) {
	    $obj->current_page = $p;
	    my @data = map { $_->[$p] // [] } @pages;
	    my $lines = max map { int @$_ } @data;
	    push @$_, ($obj->fillup_str) x ($lines - @$_) for @data;
	    $column_out->(\%opt, @data);
	}
	$shown += @row;
    }
    return $obj;
}

sub nup_out {
    my $obj = shift;
    my @files = @_;
    my $max_length = max map { $_->width } @files;
    $obj->set_horizontal($max_length);
    @files = grep { !$_->is_empty } @files;
    for my $i (keys @files) {
	my $file = $files[$i];
	my $page = clone($obj)->set_contents($file);
	$page->{_files_above} = $i;
	$page->{_files_below} = $#files - $i;
	my @data;
	$page->set_vertical([ $file->lines ])
	    ->set_layout(\@data, $file->parts);
	$page->page_out($file->name, @data);
    }
    return $obj;
}

sub read_files {
    my $obj = shift;
    # The content is divided at formfeeds where a formfeed is a break.
    # It is not with --no-pagebreak, and in the table and the parallel
    # view without pages, where the panes are not filled: the formfeeds
    # are left in the text there.  --pages divides it in any case, and
    # makes a file of every part.
    my $divide = $obj->pages ||
	($obj->pagebreak && !$obj->table &&
	 (!$obj->parallel || defined $obj->page));
    my @files;
    # When IO::Factotum is loaded (--factotum=NAME), the files
    # are opened by it, and those which a converter takes are read
    # through that converter.  The names stay as they are.
    my $factotum = IO::Factotum->can('open_input');
    for my $file (@_) {
	my $fh;
	if ($factotum) {
	    $fh = $factotum->($file) or die "$file: $!";
	    binmode $fh, ':utf8';
	} else {
	    open $fh, $file or die "$file: $!";
	}
	my $content = do { local $/; <$fh> } // do {
	    warn "$file: $!\n" if $!;
	    next;
	};
	my $doc = App::ansicolumn::Document->new(
	    name     => $file,
	    text     => $content,
	    formfeed => $divide,
	    keep_ls  => $obj->table,
	);
	push @files, map { $obj->prepare(file_name($_)) }
	    $obj->pages ? $doc->pages : $doc;
    }
    @files;
}

#
# Take the name of the file from the sequence at the start of a
# document, in place of that of the command line, and the sequence out
# of every part.  The value is percent-encoded UTF-8; a control
# character is not taken, as the name goes to the terminal.
#
sub file_name {
    my $doc = shift;
    my $name;
    for my $part ($doc->parts) {
	@$part && $part->[0] =~ /^\e\]2674;file=/ or next;
	$part->[0] =~ s/$LINE_OSC//;
	$name //= $1 =~ s/^file=//r =~ s/;.*//sr;
	@$part = () if @$part == 1 && $part->[0] eq '';	# nothing but it
    }
    if (defined $name) {
	utf8::encode($name);
	$name =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
	utf8::decode($name);
	$name =~ s/[\x00-\x1f\x7f-\x9f]//g;
	$doc->name($name);
    }
    $doc;
}

#
# Make the lines of a document ready to be laid out, and find the
# width of the longest.
#
sub prepare {
    my $obj = shift;
    my $doc = shift;
    my $intact = $obj->intact && !$obj->table;
    # -p: an empty line between the lines given, before the lines joined
    # for --intact are divided, so that none goes in a table or a group
    $doc->filter(\&insert_space) if $obj->paragraph;
    # --intact: a line which has the separator holds lines to be kept
    # intact, joined into one; it is divided into them, and every one
    # keeps the separator at its start as its mark, until the line is
    # folded (set_contents)
    #
    # A line which has GROUP SEPARATOR holds a group: lines kept intact
    # and kept in one pane.  Every line of it has the mark of a group
    # after the separator: GROUP_FIRST on the first, GROUP_SEP on the
    # others, until the layout (space_layout).
    #
    # Both may be in a line: it is divided by UNIT SEPARATOR first, and
    # a part with GROUP SEPARATOR is a group, as the rows of a table
    # with --table-group are.
    my $group = sub {
	my @l = split /$GROUP_SEP/, shift, -1;
	map { $INTACT_SEP . ($_ ? $GROUP_SEP : $GROUP_FIRST) . $l[$_] } keys @l;
    };
    $doc->filter(sub {
	map {
	    if (/$INTACT_SEP/) {
		map { /$GROUP_SEP/ ? $group->($_) : "$INTACT_SEP$_" }
		    split /$INTACT_SEP/, $_, -1;
	    }
	    elsif (/$GROUP_SEP/) {
		$group->($_);
	    }
	    else { $_ }
	} @_;
    }) if $intact;
    my @width;
    if ($obj->table) {
	$doc->replace(sub { $_[0] =~ s/$LINE_OSC//r });
	@width = map { length } $doc->lines;
    } else {
	$doc->replace(sub {
	    my $line = shift;
	    my $mark = $intact && $line =~ s/^$INTACT_SEP//;
	    my $group = $mark && $line =~ s/^($GROUP_MARK)// ? $1 : '';
	    my($text, $width) = $obj->expand_tab($line);
	    push @width, $width;
	    $mark ? "$INTACT_SEP$group$text" : $text;
	});
    }
    $doc->width(max(@width) // 0);
    $doc;
}

#
# Expand the tabs in a line.  Returns the line and its width.
#
sub expand_tab {
    my $obj = shift;
    my $text = shift;
    my($result, $width) = ('', 0);
    do {
	my($folded, $rest, $w) = ansi_fold $text, -1, expand => 1;
	$result .= $folded;
	$width = $w if $w > $width;
	# ansi_fold stops before formfeeds in the middle of the text
	$result .= $1 if $rest =~ s/^(\f+)//;
	# every turn must take something from the text; otherwise
	# this loop never ends
	$rest eq '' or $rest ne $text or die sprintf
	    "Text is not consumed, at %s (please report this).\n",
	    $rest =~ s/([^\x20-\x7e])/sprintf '\\x{%02x}', ord $1/ger;
	$text = $rest;
    } while ($text ne '');
    ($result, $width);
}

# --ask-geometry: the sizes of the border and the panes, as one line
# of key=value, without reading the input.  The panes and the span are
# printed only when they do not depend on the input (the number of the
# panes with --widen, or the width of the pane), and the height only
# when it is given.
sub ask_geometry_out {
    my $obj = shift;
    my %b = $obj->{BORDER} ? $obj->{BORDER}->geometry
	: ((map { $_ => 0 } qw(top bottom left center right)), inset => '0,0');
    my @out = map { "$_=$b{$_}" } qw(top bottom left center right inset);
    push @out, "width=" . $obj->get_width;
    if ($obj->pane_width or ($obj->widen and $obj->pane)) {
	$obj->set_horizontal(0);
	push @out, "panes=" . $obj->panes, "span=" . $obj->span;
    }
    push @out, "height=" . $obj->height if $obj->height;
    print "@out\n";
    return 0;
}

sub set_horizontal {
    my $obj = shift;
    my $max_data_length = shift;

    use integer;
    my $width = $obj->get_width - $obj->border_width(qw(left right));
    my $unit = $obj->column_unit // 1;

    my $span;
    my $panes;
    my $claim = sum($max_data_length,
		    $obj->runin_margin,
		    $obj->border_width('center') || $obj->margin);
    if ($obj->widen and not $obj->pane_width) {
	$panes = $obj->pane || $width / $claim || 1;
	$span = ($width + $obj->border_width('center')) / $panes;
    } else {
	$span = $obj->pane_width || roundup($claim, $unit);
	$panes = $obj->pane || ($width + $obj->border_width('center')) / $span || 1;
    }
    $span -= $obj->border_width('center');
    $span < 1 and die "Not enough space.\n";

    ($obj->span, $obj->panes) = ($span, $panes);

    return $obj;
}

sub set_contents {
    my $obj = shift;
    my $fp = shift;
    (my $cell_width = $obj->span) < 1
	and die "Not enough space.\n";
    # Fold long lines
    my $intact = $obj->intact && !$obj->table;
    if ($obj->linestyle and $obj->linestyle ne 'none') {
	my $w = $fp->span // $cell_width;
	my $fold = $obj->foldsub($w) or die;
	if ($intact) {
	    # A line kept intact is laid out as it is: the room kept for
	    # run-in characters, word boundaries and line-break (kinsoku)
	    # rules are for text folded into lines.  One that fits the
	    # pane is not folded, and a wider one is cut at the pane
	    # width, as a terminal does with a long line.
	    my $intact_fold = $obj->foldobj($w);
	    $intact_fold->configure(
		margin    => 0,
		boundary  => '',
		linebreak => Text::ANSI::Fold::LINEBREAK_NONE,
		);
	    my $line_fold = $fold;
	    my $truncate = $obj->linestyle eq 'truncate';
	    $fold = sub {
		my $line = shift;
		$line =~ s/^$INTACT_SEP// or return $line_fold->($line);
		my $group = $line =~ s/^($GROUP_MARK)// ? $1 : '';
		my @chops = $intact_fold->text($line)->chops;
		@chops = $chops[0] if $truncate;
		# a line folded from a line of a group is in the group
		return @chops if $group eq '';
		map { ($_ ? $GROUP_SEP : $group) . $chops[$_] } keys @chops;
	    };
	}
	$fp->replace(sub {
	    my @chops = $fold->(@_);
	    $chops[0] = add_need($chops[0], $#chops) if @chops > 1;
	    @chops;
	});
    }
    elsif ($intact) {
	# the mark of a group stays, for the layout
	$fp->replace(sub { $_[0] =~ s/^$INTACT_SEP//r });
    }
    return $obj;
}

sub set_vertical {
    my $obj = shift;
    my $dp = shift;
    $obj->border_height = do {
	sum map { length > 0 }
	    map { $obj->get_border($_) }
	    qw(top bottom);
    };
    $obj->height ||= div(int @$dp, $obj->panes) + $obj->border_height;
    die "Not enough height.\n" if $obj->effective_height <= 0;
    return $obj;
}

sub page_out {
    my $obj = shift;
    my $name = shift;
    # for the labels: the numbers of all the pages and the panes.  A
    # page is filled by panes, or by rows with --fillrows; the last
    # one has the panes which the rest of the lines take.
    {
	my($lines, $panes, $height) = (scalar @_, $obj->panes, $obj->effective_height);
	my $pages = roundup($lines, $panes * $height) / ($panes * $height);
	my $rest  = $lines - ($pages - 1) * $panes * $height;
	my $last  = $pages == 0 ? 0
		  : $obj->fillrows ? min($panes, $rest)
		  : roundup($rest, $height) / $height;
	$obj->{_total_pages} = $pages;
	$obj->{_total_panes} = $pages == 0 ? 0 : ($pages - 1) * $panes + $last;
    }
    my $column_out = $obj->_column_out;
    for ($obj->current_page = 0; @_; $obj->current_page++) {
	my @columns = grep { @$_ } do {
	    if ($obj->fillrows) {
		xpose map { [ splice @_, 0, $obj->panes ] } 1 .. $obj->effective_height;
	    } else {
		map { [ splice @_, 0, $obj->effective_height ] } 1 .. $obj->panes;
	    }
	};
	$column_out->({ names => [($name) x scalar @columns] }, @columns);
    }
    return $obj;
}

sub color_border {
    my $obj = shift;
    $obj->color('BORDER', $obj->get_border(@_));
}

sub _parse_labels {
    my $hash = shift;
    return 0 unless %$hash;
    my %result;
    while (my($key, $s) = each %$hash) {
	next unless defined $s and $s ne '';
	my $offset;
	if ($s =~ s/@(\d+)$//) {
	    $offset = $1 + 0;
	}
	# the marks are empty where there is nothing in that direction,
	# and a label left with no text by them is not shown
	my $marked = $s =~ /%[LRUD]/;
	$s =~ s/%n/%1\$d/g;
	$s =~ s/%p/%2\$d/g;
	$s =~ s/%f/%3\$s/g;
	$s =~ s/%F/%4\$s/g;
	$s =~ s/%N/%5\$d/g;
	$s =~ s/%P/%6\$d/g;
	$s =~ s/%L/%7\$s/g;
	$s =~ s/%R/%8\$s/g;
	$s =~ s/%U/%9\$s/g;
	$s =~ s/%D/%10\$s/g;
	$result{lc $key} = [ $offset, $s, $marked ];
    }
    %result ? \%result : 0;
}

# The marks of --label for the directions with something there, set
# by --mark
my %MARK = (
    LEFT     => '<', RIGHT     => '>', UP     => '^', DOWN     => 'v',
    # where there is nothing in that direction
    LEFT_END => '',  RIGHT_END => '',  UP_END => '',  DOWN_END => '',
);

sub _marks {
    my $obj = shift;
    $obj->{_mk} //= do {
	my %mark = %MARK;
	while (my($name, $text) = each %{$obj->mark}) {
	    exists $mark{uc $name} or die "$name: unknown mark\n";
	    $mark{uc $name} = $text;
	}
	\%mark;
    };
}

# What a label has besides the numbers of the pane and the page: the
# numbers of all the panes and pages, and the marks.  $p is the page
# (from 1), $i the pane in the row (from 0) of $npanes panes.  The pages
# of the files before and after this one are above and below.  A label
# of the page has no pane, and no mark for the left and the right.
sub _label_more {
    my($obj, $p, $i, $npanes) = @_;
    my $mark = $obj->_marks;
    my $pages = $obj->{_total_pages} // 0;
    [ $obj->{_total_panes} // 0, $pages,
      (!defined $i      ? '' : $i > 0           ? $mark->{LEFT}  : $mark->{LEFT_END}),
      (!defined $i      ? '' : $i < $npanes - 1 ? $mark->{RIGHT} : $mark->{RIGHT_END}),
      ($p > 1      || $obj->{_files_above} ? $mark->{UP}   : $mark->{UP_END}),
      ($p < $pages || $obj->{_files_below} ? $mark->{DOWN} : $mark->{DOWN_END}) ];
}

# Place labels on a border line, for _overlay: return a list of [ position,
# width, string ].
# $fs/$fe: fill region start/end.
# $ml/$mr: border margin accessible via @0.
# $n/$p: pane number / page number for sprintf expansion.
# $file: filename (path as given) - used as %3$s (basename) and %4$s (path as given).
# $more: the numbers of all the panes and pages (%N, %P), and the
# marks for the left, right, up and down (%L, %R, %U, %D), each empty
# where there is nothing in that direction.
# $room: the columns a label with a name can take, if less than the line.
sub _place_labels {
    my($obj, $fs, $fe, $ml, $mr, $n, $p, $file, $more, $left, $center, $right, $room) = @_;
    use File::Basename qw(basename);
    my $base = defined $file ? basename($file) : '';
    # a label with the names given
    my $text = sub {
	my($fmt, @name) = @_;
	$fmt =~ /%/ ? sprintf($fmt, $n, $p, @name, @$more) : $fmt;
    };
    # A name for which a label does not fit is shortened, so that it does
    # not go over the others or the next pane: a name at its end, and a
    # path at its start.
    my @fmt = grep { defined && $_ ne '' } map { $_ ? $_->[1] : () } $left, $center, $right;
    if (my @named = grep { /%[34]\$/ } @fmt) {
	my $over = sub {
	    sum(map { ansi_width($text->($_, @_)) } @fmt) - ($room // $fe - $fs);
	};
	for ([ \$base, 3, sub { "$_[0]\x{2026}" } ], [ \$file, 4, sub { "\x{2026}$_[0]" } ]) {
	    my($name, $num, $mark) = @$_;
	    grep { /%$num\$/ } @named and $over->($base, $file // '') > 0 or next;
	    my $s = $$name // '';
	    while ($s ne '') {
		$s = $num == 3 ? substr($s, 0, -1) : substr($s, 1);
		$$name = $mark->($s);
		last if $over->($base, $file // '') <= 0;
	    }
	}
    }
    my @place;
    for my $item (
	[ $left,   sub { $fs - $ml + ($_[0] // $ml) } ],
	[ $right,  sub { $fe + $mr - ($_[0] // $mr) - $_[1] } ],
	[ $center, sub { $fs + int(($fe - $fs - $_[1]) / 2) } ],
    ) {
	my($spec, $pos_fn) = @$item;
	next unless $spec;
	my $fmt = $spec->[1];
	next unless defined $fmt && $fmt ne '';
	my $label = $text->($fmt, $base, $file // '');
	next if $spec->[2] and $label !~ /\S/;
	my $lw = ansi_width($label);
	my $pos = $pos_fn->($spec->[0], $lw);
	# A label in the middle grows to the left first, when its number
	# gets a digit more, then to the right, and so on.  It is placed
	# from the narrowest one, that of the first pane and page: a
	# label longer than that by one is longer on the left.
	if ($spec == ($center // 0) and $fmt =~ /%/) {
	    my $narrow = ansi_width(sprintf $fmt, 1, 1, $base, $file // '', @$more);
	    $pos = $pos_fn->($spec->[0], $narrow) - int(($lw - $narrow + 1) / 2)
		if $lw > $narrow;
	}
	push @place, [ $pos, $lw, $obj->color('BORDER_LABEL', $label) ];
    }
    @place;
}

# Overlay the labels placed by _place_labels onto a line.  The line is
# divided once for all of them, because it may have thousands of panes.
# When some are over others, they are put one by one, the later over
# the earlier.
sub _overlay {
    my($str, @place) = @_;
    use Text::ANSI::Fold::Util qw(ansi_substr);
    my($end, @width, @text) = (0);
    for (sort { $a->[0] <=> $b->[0] } @place) {
	my($pos, $width, $text) = @$_;
	if ($pos < $end or $width <= 0) {
	    $str = ansi_substr($str, @$_) for @place;
	    return $str;
	}
	push @width, $pos - $end, $width;
	push @text, $text;
	$end = $pos + $width;
    }
    @text or return $str;
    state $fold = Text::ANSI::Fold->configure;
    my @part = $fold->text($str)->chops(width => [ @width, -1 ]);
    $part[$_ * 2 + 1] = $text[$_] for keys @text;
    join '', map { $_ // '' } @part;
}

sub _column_out {
    my $obj = shift;

    my %bd = map { $_ => $obj->get_border($_) } qw(top bottom);

    my $bl  = $obj->{_bl}  //= _parse_labels($obj->label);
    my $pbl = $obj->{_pbl} //= _parse_labels($obj->page_label);

    # pre-build pane label closures per pane index
    my(@pane_top, @pane_bottom, @page_top, @page_bottom);
    my($bw_l, $bw_c, $bw_r);
    if ($bl || $pbl) {
	$bw_l = ansi_width($obj->get_border('left',   0));
	$bw_c = ansi_width($obj->get_border('center', 0));
	$bw_r = ansi_width($obj->get_border('right',  0));
	my $span = $obj->{span};
	for my $set ([ \@pane_top, \@page_top, qw(nw n ne) ],
		     [ \@pane_bottom, \@page_bottom, qw(sw s se) ]) {
	    my($pane_list, $page_list, @keys) = @$set;
	    if ($bl) {
		my @g = map { $bl->{$_} } @keys;
		if (grep { $_ } @g) {
		    my $fp = $bw_l;
		    for my $i (0 .. $obj->panes - 1) {
			my($fs, $fe) = ($fp, $fp + $span);
			push @$pane_list, sub {
			    my($n0, $p, $name, $npanes) = @_;
			    $obj->_place_labels($fs, $fe, $bw_l, $bw_r,
				$n0 + $i + 1, $p, $name,
				$obj->_label_more($p, $i, $npanes), @g);
			};
			$fp += $span + $bw_c;
		    }
		}
	    }
	    if ($pbl) {
		my @g = map { $pbl->{$_} } @keys;
		if (grep { $_ } @g) {
		    push @$page_list, sub {
			my($line, $n0, $p, $name, $npanes) = @_;
			my $w = ansi_width($line);
			# with labels on the panes, a name is in the
			# first pane, and not over its other labels
			my $room;
			if ($bl and my @other = grep { $_ } map { $bl->{$_} } @keys[1,2]) {
			    my $more = $obj->_label_more($p, 0, $npanes);
			    $room = $span - sum map {
				ansi_width(sprintf $_->[1], $n0 + 1, $p,
					   basename($name // ''), $name // '', @$more)
			    } @other;
			}
			_overlay($line, $obj->_place_labels(1, $w - 1, 1, 1,
			    $n0 + 1, $p, $name,
			    $obj->_label_more($p), @g, $room));
		    };
		}
	    }
	}
    }

    my $has_labels = @pane_top || @pane_bottom || @page_top || @page_bottom;

    # pre-build border strings for 3 positions (top=0, middle=1, bottom=2)
    my %border;
    for my $pos (0, 1, 2) {
	$border{$pos} = {
	    left   => $obj->color_border('left',   $pos),
	    center => $obj->color_border('center', $pos),
	    right  => $obj->color_border('right',  $pos),
	};
    }

    my $print_border = sub {
	my($side, $pos, $span, $npanes, $n0, $p, $names, $pages,
	   $pane_labels, $page_labels) = @_;
	return unless $bd{$side};
	my $bd = $border{$pos};
	my $line = join '',
	    $bd->{left},
	    join($bd->{center},
		 map { $obj->color('BORDER', $bd{$side} x $_) } @$span),
	    $bd->{right};
	if (@$pane_labels) {
	    my $i = 0;
	    my @place;
	    for (@{$pane_labels}[0 .. $npanes - 1]) {
		# the panes of a column of pages are numbered in it, and
		# the ones below its last page have no label
		my $total = $pages ? $pages->[$i] : undef;
		if (!$pages) {
		    push @place, $_->($n0, $p, $names->[$i] // '', $npanes);
		}
		elsif ($p <= $total) {
		    local @$obj{qw(_total_panes _total_pages)} = ($total) x 2;
		    push @place, $_->($p - $i - 1, $p, $names->[$i] // '', $npanes);
		}
		$i++;
	    }
	    $line = _overlay($line, @place);
	}
	local @$obj{qw(_total_panes _total_pages)} = (max @$pages) x 2 if $pages;
	$line = $_->($line, $pages ? $p - 1 : $n0, $p, $names->[0] // '', $npanes)
	    for @$page_labels;
	print $line, "\n";
    };

    sub {
	my $opt = ref $_[0] eq 'HASH' ? shift : {};
	my @span = $opt->{span} ? @{$opt->{span}} : (($obj->{span}) x @_);
	my $page = $obj->current_page // 0;
	my $npanes = scalar @_;

	my($n0, $p) = $has_labels
	    ? ($page * ($obj->panes // 1), $page + 1) : ();
	my $names = $opt->{names} // [];

	$print_border->('top', 0, \@span, $npanes, $n0, $p, $names, $opt->{pages},
			 \@pane_top, \@page_top);

	# content rows
	my $max = max map $#{$_}, @_;
	for my $i (0 .. $max) {
	    my $pos = !$bd{top} && $i == 0 ? 0
		    : !$bd{bottom} && $i == $max ? 2
		    : 1;
	    my $bd = $border{$pos};
	    my @span = @span;
	    my @panes = map {
		@$_ ? ansi_sprintf("%-*s", shift @span, shift @$_) : ();
	    } @_;
	    # --pane-osc: a pane starts where the OSC is
	    my $mark = $obj->pane_osc && $i == 0 ? $PANE_OSC : '';
	    print      $bd->{left};
	    print join $bd->{center},
		map { $mark . $obj->color('TEXT', $_) } @panes;
	    print      $bd->{right};
	    print      "\n";
	}

	$print_border->('bottom', 2, \@span, $npanes, $n0, $p, $names, $opt->{pages},
			 \@pane_bottom, \@page_bottom);
	$obj;
    };
}

sub _numbers {
    require Getopt::EX::Numbers;
    Getopt::EX::Numbers->new(min => 1, @_);
}

sub table_out {
    my $obj = shift;
    return unless @_;
    # A LINE SEPARATOR is not a space between columns: it breaks a cell.
    my $space = qr/[^\S\x{2028}]/;
    my $split = do {
	if ($obj->separator eq ' ') {
	    # /\s+/a does not work as expected, maybe perl's bug
	    $obj->ignore_space ? ' ' : qr/\s{1,9999}/a;
	} elsif ($obj->regex_sep) {
	    qr($obj->{separator});
	} else {
	    qr/[\Q$obj->{separator}\E]/;
	}
    };
    my @lines  = map {
	# split ' ' takes a LINE SEPARATOR as a space: do as it does,
	# without it
	$split eq ' ' && /\x{2028}/
	    ? [ split /$space+/, s/\A$space+//r, $obj->table_columns_limit ]
	    : [ split $split, $_, $obj->table_columns_limit ];
    } @_;
    if (my $spec = $obj->table_remove) {
	my $max_cols = max map { scalar @$_ } @lines;
	my %discard = map { ($_ - 1) => 1 }
	    map { _numbers(max => $max_cols)->parse($_)->sequence }
	    split /,/, $spec;
	my @keep = grep { !$discard{$_} } 0 .. $max_cols - 1;
	@$_ = @$_[@keep] for @lines;
    }
    if ($obj->table_squeeze) {
	my @keep = grep { my $c = $_; any { length $_->[$c] } @lines }
	    0 .. max(map { $#$_ } @lines);
	@$_ = @$_[@keep] for @lines;
    }
    #
    # -w / --cell: fit table into width, wrapping over-wide cells
    #
    my @fixed_width;
    my $tight = 0;		# --table-tight: spaces the last column may lose
    my @continued;		# [row][col] 1 for a wrapped cell's 2nd+ line,
				# 2 for a line after a LINE SEPARATOR
    my @length;			# [row][col] width of the cell
    if (not $obj->table_align and not $obj->table_tabs
	and (defined $obj->width or $obj->cell)) {
	my @cw = map { [ map { cell_width($_) } @$_ ] } @lines;
	my @content = map { max @$_ } xpose @cw;
	my $overhead = $obj->item_format ? ansi_width(ansi_sprintf($obj->item_format, '')) : 0;
	my $sep = ansi_width($obj->output_separator);
	my $fixed = $obj->cell ? parse_cell_spec($obj->cell, \@content) : undef;
	my $budget = defined $obj->width ? $obj->get_width - $sep * (@content - 1) : undef;
	# --table-tight: the spaces at the end of the item format are not
	# counted in the last column; they are left out below when the
	# table does not fit the width with them
	if (defined $budget and $obj->table_tight and $obj->item_format =~ /%s( +)\z/) {
	    $budget += $tight = length $1;
	}
	@lines = $obj->fit_table_rows(\@lines, \@cw, \@content, $budget, $overhead, $fixed, 4, \@continued, \@length);
	@fixed_width = map { defined $_ ? $_ + $overhead : undef } @$fixed if $fixed;
    }
    elsif (grep { /\x{2028}/ } map { @$_ } @lines) {
	# no wrapping, but a cell has lines
	my @cw = map { [ map { cell_width($_) } @$_ ] } @lines;
	@lines = $obj->expand_table_rows(\@lines, \@cw, [], [], \@continued, \@length);
    }
    my @blank = map { [ map { $_ eq '' } @$_ ] } @lines;
    @length = map { [ map { ansi_width $_ } @$_ ] } @lines unless @length;
    if (my $fmt = $obj->item_format) {
	# A format with a single %s only adds text around the cell, so
	# it is put by hand and the width of the text is added.
	if (my($pre, $post) = $fmt =~ /\A([^%]*+)%s([^%]*+)\z/) {
	    my $add = ansi_width($pre . $post);
	    # --table-tight: the last column has a shorter format when
	    # the table is wider than the width
	    my($last, $cut) = (-1, 0);
	    if ($tight) {
		my @w = map { max @$_ } xpose @length;
		@w = map { max $w[$_] + $add, $fixed_width[$_] // 0 } keys @w;
		my $over = sum(@w) + ansi_width($obj->output_separator) * $#w - $obj->get_width;
		if ($over > 0) {
		    ($last, $cut) = ($#w, min($tight, $over));
		    $fixed_width[$last] -= $cut if defined $fixed_width[$last];
		}
	    }
	    my @post = ($post, substr($post, 0, length($post) - $cut));
	    for my $r (keys @lines) {
		my $line = $lines[$r];
		for my $c (keys @$line) {
		    my $short = $c == $last ? 1 : 0;
		    $line->[$c] = $pre . ($line->[$c] // '') . $post[$short];
		    $length[$r][$c] += $add - $short * $cut;
		}
	    }
	} else {
	    for my $line (@lines) {
		@$line = map { ansi_sprintf($fmt, $_) } @$line;
	    }
	    @length = map { [ map { ansi_width $_ } @$_ ] } @lines;
	}
    }
    #
    # --table-wrap-mark: put the mark where a continuation line starts,
    # in place of leading pad as far as the mark is wide.  A line which
    # starts after a LINE SEPARATOR is not a continuation and has none.
    # --table-cell-mark: same for the first line of every non-empty cell
    # in a column that has a wrapped cell, so that a row start can be
    # told from a continuation line; the first --table-head rows (a
    # wrapped row counting as one) are a header and get no mark.
    #
    my @marked;			# [row][col] mark string, for alignment below
    my $put_mark = sub {
	my($mark, $r, $c) = @_;
	my $mw = ansi_width($mark);
	$lines[$r][$c] =~ s/^\h{0,$mw}/$mark/;
	$length[$r][$c] = ansi_width($lines[$r][$c]);
	$marked[$r][$c] = $mark;
    };
    if ((my $mark = $obj->table_wrap_mark) ne '') {
	for my $r (grep { $continued[$_] } keys @continued) {
	    $put_mark->($mark, $r, $_) for grep { ($continued[$r][$_] // 0) == 1 } keys @{$continued[$r]};
	}
    }
    if ((my $mark = $obj->table_cell_mark) ne '' and grep { $_ } @continued) {
	my %wrapped;
	for my $r (grep { $continued[$_] } keys @continued) {
	    $wrapped{$_}++ for grep { $continued[$r][$_] } keys @{$continued[$r]};
	}
	my $row = 0;		# logical row number of a non-continuation line
	for my $r (grep { not $continued[$_] } keys @lines) {
	    next if $row++ < $obj->table_head;
	    $put_mark->($mark, $r, $_) for grep { $wrapped{$_} and not $blank[$r][$_] } keys @{$lines[$r]};
	}
    }
    my @max = map { max @$_ } xpose @length;
    for my $i (grep { defined $fixed_width[$_] } keys @fixed_width) {
	$max[$i] = max($max[$i] // 0, $fixed_width[$i]);
    }
    if ($obj->table_align) {
	my @tabs = map { roundup $_, $obj->column_unit, $obj->margin } @max;
	#
	# --table-tabs
	#
	if ($obj->table_tabs) {
	    my $cu = $obj->column_unit;
	    while (my($lx, $l) = each @lines) {
		while (my($fx, $f) = each @$l) {
		    print $f;
		    if ($fx == $#{$l}) {
			print "\n";
		    } else {
			print "\t" x div($tabs[$fx] - $length[$lx][$fx], $cu);
		    }
		}
	    }
	    return $obj;
	}
	@max = map { $_ - $obj->margin } @tabs;
	$obj->output_separator = ' ' x $obj->margin;
    }
    my @align  = newlist(count => int @max, default => '-',
			 [ map --$_, map {
			     _numbers(max => int @max)->parse($_)->sequence
			 } split /,/, $obj->table_right ] => '',
			 [ map --$_, map {
			     _numbers(max => int @max)->parse($_)->sequence
			 } split /,/, $obj->table_center ] => '=');
    my @format = map { $align[$_] eq '=' ? "%-$max[$_]s" : "%$align[$_]$max[$_]s" } keys @max;
    # --table-group: the lines of a row are joined by GROUP SEPARATOR,
    # so that --intact keeps them in one pane
    my $group = $obj->table_group;
    my $printed = 0;
    my $out = sub {
	my($r, $text) = @_;
	print !$printed++ ? '' : $group && $continued[$r] ? $GROUP_SEP : "\n", $text;
    };
    for my $r (keys @lines) {
	my $line = $lines[$r];
	next unless @$line;
	for my $i (keys @$line) {
	    # Pad right/center aligned cells here, keeping a mark at the
	    # left edge of the cell rather than in front of the content.
	    next if $align[$i] eq '-';
	    my $pad = $max[$i] - $length[$r][$i];
	    next if $pad <= 0;
	    $pad = int($pad / 2) if $align[$i] eq '=';
	    $line->[$i] = (' ' x $pad) . $line->[$i];
	    $length[$r][$i] += $pad;
	    if (my $mark = $marked[$r][$i]) {
		$line->[$i] =~ s/^(\h+)\Q$mark\E/$mark$1/;
	    }
	}
	my @fmt = @format[keys @$line];
	$fmt[$#fmt] = '%s' if $align[$#fmt] ne '' and !$obj->padding;
	if (grep { not defined } @$line) {
	    my $format = join($obj->output_separator, @fmt);
	    $out->($r, ansi_sprintf $format, @$line);
	    next;
	}
	# the width of every cell is known: pad it here
	my @out = map {
	    my $space = ' ' x ($max[$_] - $length[$r][$_]);
	    $fmt[$_] eq '%s'    ? $line->[$_]
	  : $align[$_] eq ''   ? $space . $line->[$_]
	  :                      $line->[$_] . $space;
	} keys @$line;
	$out->($r, join($obj->output_separator, @out));
    }
    print "\n" if $printed;
    return $obj;
}

1;

__END__

=encoding utf-8

=head1 NAME

ansicolumn - ANSI sequence aware column command

=head1 DESCRIPTION

Document is included in executable script.
Use `perldoc ansicolumn`.

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright 2020- Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut

