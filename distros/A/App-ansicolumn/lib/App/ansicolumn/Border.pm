package App::ansicolumn::Border;

=encoding utf-8

=head1 NAME

App::ansicolumn::Border - App::ansicolumn Border module

=head1 DESCRIPTION

Each item has five elements; C<right>, C<center>, C<left>, C<top>,
C<bottom>.

C<top> and C<bottom> items have single string.

C<right>, C<left> and C<center> items can hold string value or list
reference, and string value is equivalent to a list of single item.
If the list has single item, it is used on all positions.  If the
second item exists, it is used on middle position.  Third item is for
bottom position.

The strings are the lines only.  The margin between the lines and the
text is added by the C<inset> method, a column on both sides by
default.

Class method C<add_style> can be used to add new border style.  The
definition is a hash of the five items above, or made in one of these
ways, as most of the styles here are:

    App::ansicolumn::Border->add_style(
        frame     => [ '┌─┬┐', '│.││', '└─┴┘' ],
        inner_box => [ '▗▄▖', '▐.▌', '▝▀▘' ],
        paren     => [ '⎛.⎞', '⎜.⎟', '⎝.⎠', 1 ],
        box       => 'frame:0',
        round_box => 'box round',
        ladder    => 'frame:tbc',
    );

=over 4

=item A picture

A list of the top, middle and bottom rows.  A row has four columns:
the left, the line of the top or the bottom, the center which the panes
share, and the right.  With three columns, there is no line to share:
the center is made of the right and the left, with the number of spaces
given after the rows (default 0) between them.  C<.> is nothing.  When a
column has more than one character, separate the columns by commas.

=item Another style

A string of the name of a style defined before, and what to change in
it.  C<:> and the letters of the parts (C<t>, C<b>, C<l>, C<r>, C<c>)
take only these parts, C<:-> takes all but these, and a number after
them gives the panes lines of their own with that number of spaces
between them, as in the C<--border-style> option.  Words after it
replace the characters of the lines: C<heavy>, C<round>, C<double> and
C<tee>.

=back

This is experimental implementation and subject to change.

=cut

use v5.14;
use warnings;
use utf8;

my %template;

# The parts, by their letters
my %part = (t => 'top', b => 'bottom', l => 'left', r => 'right', c => 'center');

# Characters replaced to make a style from another
my %filter = (
    heavy  => sub { tr[─│┌┐└┘├┤┬┴┼╴╵╶╷][━┃┏┓┗┛┣┫┳┻╋╸╹╺╻] },
    round  => sub { tr[┌┐└┘][╭╮╰╯] },
    double => sub { tr[─│┌┐└┘][═║╔╗╚╝] },
    tee    => sub { tr[┌┬┐└┴┘][├┼┤├┼┤] },
    );

# In order: a style has to come after the one it is made from.
__PACKAGE__->add_style(

    ## Panes which share the line between them: left, line, center, right
    frame          => [ '┌─┬┐', '│.││', '└─┴┘' ],
    dash_frame     => [ '╷╴╴╴', '╷.╵╵', '╶╶└╵' ],
    fat_frame      => [ '█▀██', '█.██', '█▄██' ],
    very_fat_frame => [ '██,█,██,██', '██,.,██,██', '██,█,██,██' ],
    fat_dash_frame => [ '▘▘▚▚', '▘.▗▗', '▚▗▗▗' ],
    checker_frame  => [ '▚▘▚▚', '▚.▚▚', '▚▗▚▚' ],
    ascii_box      => [ '+-++', '|.||', '+-++' ],
    side_bracket   => [ '┌.╷┐', '│.││', '└.╵┘' ],

    ## Panes with lines of their own: left, line, right, and the gap
    inner_box       => [ '▗▄▖', '▐.▌', '▝▀▘' ],
    outer_box       => [ '▛▀▜', '▌.▐', '▙▄▟' ],
    shadow          => [ ' .▄', ' .█', ' ▀▀' ],
    thin_shadow     => [ ' .▖', ' .▌', '▝▀▘' ],
    shadow_box      => [ '┌,─,┐ ', '│,.,▐▌', '└,▄,▟▌' ],
    thin_shadow_box => [ '┌─┐', '│.▐', '└▄▟', 1 ],
    paren           => [ '⎛.⎞', '⎜.⎟', '⎝.⎠', 1 ],
    corner          => [ '◲ ◱', ' . ', '◳ ◰', 1 ],
    crop            => [ '⌏ ⌎', ' . ', '⌍ ⌌', 1 ],
    left_bracket    => [ '┌..', '│..', '└..' ],
    right_bracket   => [ '..┐', '..│', '..┘' ],
    c_box           => [ '/*,*,*/', '/*,.,*/', '/*,*,*/', 1 ],
    c_box2          => [ '/*,*,* ', ' *,.,* ', ' *,*,*/' ],

    ## Lines between the panes only
    fat_line   => [ '..█.', '..░.', '..█.' ],
    thick_vbar => [ '..▗.', '..▐.', '..▝.' ],
    fat_vbar   => [ '..▄.', '..█.', '..▀.' ],
    stick      => [ '..╻.', '..│.', '..╹.' ],
    dumbbell   => [ '..▄.', '..│.', '..▀.' ],
    ribbon     => [ '.,.,┌┐,.', '.,.,││,.', '.,.,└┘,.' ],
    hline      => [ '.─ .', '.. .', '.─ .' ],
    (map { $_ => {} } qw(none space side left)),

    ## Made from the others
    box           => 'frame:0',
    dash_box      => 'dash_frame:0',
    fat_box       => 'fat_frame:1',
    very_fat_box  => 'very_fat_frame:2',
    zebra_frame   => 'fat_dash_frame:0',
    fat_dash_box  => 'fat_dash_frame:1',
    checker_box   => 'checker_frame:1',
    ascii_frame   => 'ascii_box:1',
    bracket       => 'side_bracket:1',
    vbar          => 'side_bracket:c',
    line          => 'frame:c',
    ladder        => 'frame:tbc',
    page_frame    => 'frame:-c',
    comb          => 'frame:-b',
    rake          => 'frame:-t',
    hsem          => 'comb tee',
    mesh          => 'rake tee',
    bottom_line   => 'hline:-t',
    round_box     => 'box round',
    round_ribbon  => 'ribbon round',
    double_ribbon => 'ribbon double',
    (map { ("heavy_$_" => "$_ heavy") }
     qw(line vbar hline bottom_line box dash_box shadow_box ladder frame dash_frame page_frame comb rake mesh bracket side_bracket left_bracket right_bracket
	dumbbell ribbon)),
    );

sub new {
    my $class = shift;
    (bless { %template, __INSET__ => [ 1, 1 ] }, $class)->style(shift // 'none');
}

sub styles {
    my $obj = shift;
    grep { $_ !~ /^__/ } sort keys %$obj;
}

# STYLE:DRAW:BLANK draws the parts in DRAW and leaves the parts in
# BLANK blank.  -DRAW names the parts not to draw, and an empty DRAW
# draws the parts not in BLANK: STYLE, STYLE: and STYLE:: are the same.
# A number at the end of DRAW or BLANK is the gap: the panes have lines
# of their own, with that many spaces between them.
# Return the name of the style, DRAW, BLANK and the gap.
sub _parse {
    my $s = shift;
    my($name, $draw, $blank) = split /:/, $s, 3;
    $_ //= '' for $name, $draw, $blank;
    my $minus = $draw =~ s/^-//;
    my $gap;
    for ($draw, $blank) {
	if (s/(\d+)\z//a) {
	    die "$s: More than one gap of the border.\n" if defined $gap;
	    $gap = $1;
	}
	/^[tblrcnswe]*\z/ or die "$s: Unknown border part.\n";
	tr[nswe][tblr];
    }
    if ($minus or $draw eq '') {
	my $not = $minus ? $draw : $blank;
	$draw = join '', grep { index($not, $_) < 0 } keys %part;
    }
    ($name =~ tr[-][_]r, $draw, $blank, $gap);
}

sub _piece {
    my $obj = shift;
    my($name, @how) = _parse(shift);
    if ($name =~ /^random$/i) {
	my @styles = $obj->styles;
	$name = $styles[rand @styles];
    }
    ($name, @how);
}

# Set the style, STYLE[:DRAW[:BLANK]] joined by + (see _parse).  Each part is taken
# from the last style which draws it or leaves it blank, and the parts
# named by none are closed up: they are removed, and the panes get their
# columns.  A blank top or bottom is a line of spaces, where labels are
# shown, and a blank left, right or center keeps its width.
sub style {
    my($obj, $s) = @_;
    my(%from, %how);
    for (split /\+/, $s, -1) {
	my($name, $draw, $blank, $gap) = $obj->_piece($_);
	my $style = $obj->{$name} or return undef;
	$style = _separate($style, $gap) if defined $gap;
	@from{split //, $blank . $draw} = ($style) x length($blank . $draw);
	$how{$_} = 'blank' for split //, $blank;
	$how{$_} = 'draw'  for split //, $draw;
    }
    %from or return undef;
    my $lines = $obj->{__LINES__} = {};
    for my $p (qw(t b)) {
	my $how = $how{$p} // '';
	$lines->{$part{$p}} =
	    $how eq 'draw' ? $from{$p}{$part{$p}} // '' : $how eq 'blank' ? ' ' : '';
    }
    for my $p (qw(l r c)) {
	my $e = $from{$p} && $from{$p}{$part{$p}};
	my @row = _rows($e);
	if (($how{$p} // '') eq 'blank') {
	    @row = map { $obj->_fill($_) x length $row[1] } 0 .. 2;
	} else {
	    # The top (bottom) row is for the line there.  Without the
	    # line, or with that of another style when this one has none,
	    # the middle row goes through.
	    for ([ 0, 't' ], [ 2, 'b' ]) {
		my($i, $line) = @$_;
		$row[$i] = $row[1]
		    unless ($how{$line} // '') eq 'draw'
		    and $from{$p} && ($from{$p} == $from{$line}
				      or length($from{$p}{$part{$line}} // ''));
	    }
	}
	$lines->{$part{$p}} = \@row;
    }
    $obj;
}

# What fills the row (0: top, 1: middle, 2: bottom) where there is no
# line of an edge or the center: the top (bottom) line, or a space
sub _fill {
    my($obj, $row) = @_;
    my $line = ($obj->{__LINES__}{top}, '', $obj->{__LINES__}{bottom})[$row];
    length $line ? $line : ' ';
}

# The margin between the lines and the text, on the left and the right
# of the text.  It is not a part of the style, and is there for a part
# closed up, too.
sub inset {
    my $obj = shift;
    return @{$obj->{__INSET__}} unless @_;
    $obj->{__INSET__} = [ @_ ];
    $obj;
}

# The top or bottom line, or the string of the left, right or center on
# the row, with the margin
sub get {
    my($obj, $place, $row) = @_;
    my $line = $obj->{__LINES__}{$place};
    ref $line or return $line;
    $row //= 0;
    my($l, $r) = $obj->inset;
    my $fill = $obj->_fill($row);
    ($place eq 'left' ? '' : $fill x $r) . $line->[$row] . ($place eq 'right' ? '' : $fill x $l);
}

# The sizes of the parts: the lines of the top and the bottom (0 or
# 1), and the columns of the lines of the left, the center and the
# right.  The inset is apart from them.
sub geometry {
    my $obj = shift;
    my $lines = $obj->{__LINES__};
    (
     (map { $_ => length $lines->{$_} ? 1 : 0 } qw(top bottom)),
     (map { $_ => length $lines->{$_}[0] } qw(left center right)),
     inset => join(',', $obj->inset),
    );
}

# Add styles, NAME => DEFINITION (see DESCRIPTION)
sub add_style {
    my $obj = shift;
    die if @_ % 2;
    while (my($name, $style) = splice @_, 0, 2) {
	$template{$name} =
	    ref $style eq 'ARRAY' ? _picture(@$style) : ref $style ? $style : _derive($style);
    }
    $obj;
}

# The three rows of an element
sub _rows {
    my $e = shift;
    my @r = ref $e ? @$e : $e // ();
    @r ? map { $r[$_ % @r] } 0 .. 2 : ('') x 3;
}

# Without the parts which have nothing
sub _compact {
    my %s = @_;
    delete @s{grep { !length join '', _rows($s{$_}) } keys %s};
    \%s;
}

# The style with the center made of the right, spaces and the left, for
# panes with lines of their own.  One without the right and the left is
# as it is.
sub _separate {
    my($s, $gap) = @_;
    my @l = _rows($s->{left});
    my @r = _rows($s->{right});
    length join '', @l, @r or return $s;
    +{ %$s, center => [ map { $r[$_] . ' ' x $gap . $l[$_] } 0 .. 2 ] };
}

# From a picture of three rows
sub _picture {
    my @row = map { [ map { $_ eq '.' ? '' : $_ } /,/ ? split /,/ : split // ] } splice @_, 0, 3;
    my $gap = shift // 0;
    my %s = (top => $row[0][1], bottom => $row[2][1]);
    $s{left}  = [ map { $_->[0]  } @row ];
    $s{right} = [ map { $_->[-1] } @row ];
    $s{center} = [ map { $_->[2] } @row ] if @{$row[0]} == 4;
    _compact($s{center} ? %s : %{_separate(\%s, $gap)});
}

# From another style: NAME[:PARTS] [heavy|round|double|tee]
sub _derive {
    my $def = shift;
    my($from, @how) = split ' ', $def;
    my($name, $keep, undef, $gap) = _parse($from);
    my $base = $template{$name} or die "$def: Unknown border style.\n";
    $base = _separate($base, $gap) if defined $gap;
    my %s = (top    => $base->{top}    // '',
	     bottom => $base->{bottom} // '',
	     map { $_ => [ _rows($base->{$_}) ] } qw(left center right));
    # without the line of the top or the bottom, the middle row goes
    # through
    for ([ 0, 't' ], [ 2, 'b' ]) {
	my($i, $p) = @$_;
	next if index($keep, $p) >= 0 or $s{$part{$p}} eq '';
	$_->[$i] = $_->[1] for @s{qw(left center right)};
    }
    delete @s{map { $part{$_} } grep { index($keep, $_) < 0 } keys %part};
    for my $how (@how) {
	my $filter = $filter{$how} or die "$def: Unknown word \"$how\".\n";
	for my $e (values %s) {
	    $filter->() for ref $e ? @$e : $e;
	}
    }
    _compact(%s);
}

1;
