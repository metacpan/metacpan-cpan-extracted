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

Class method C<add_style> can be used to add new border style.

This is experimental implementation and subject to change.

=cut

use v5.14;
use warnings;
use utf8;

my %template = (
    none  => {},
    space => {},
    side  => {},
    left  => {},
    line => {
	center => "│", # "\x{2502}"
    },
    fat_line => {
	center => [ "█", "░" ], # "\x{2588}"
    },
    vbar => {
	center => [ "╷"  , # "\x{2577}"
		    "│"  , # "\x{2502}"
		    "╵" ], # "\x{2575}"
    },
    thick_vbar => {
	center => [ "▗"  , # "\x{2597}"
		    "▐"  , # "\x{2590}"
		    "▝" ], # "\x{259D}"
    },
    fat_vbar => {
	center => [ "▄"  , # "\x{2584}"
		    "█"  , # "\x{2588}"
		    "▀" ], # "\x{2580}"
    },
    hline => {
	top    => "─",
	center => " ",
	bottom => "─",
    },
    bottom_line => {
	center => " ",
	bottom => "─",
    },
    stick => {
	center => [ "╻"  , # "\x{2577}"
		    "│"  , # "\x{2502}"
		    "╹" ], # "\x{2575}"
    },
    ascii_frame => {
	top    => "-",
	left   => [   "+" ,   "|" ],
	center => [ "+ +" , "| |" ],
	right  => [ "+"   , "|"   ],
	bottom => "-",
    },
    ascii_box => {
	top    =>   "-",
	left   => [ "+" , "|" ],
	center => [ "+" , "|" ],
	right  => [ "+" , "|" ],
	bottom =>   "-",
    },
    c_box => {
	top          =>   '*',
	left         => '/*',
	center       => '*/ /*',
	right        => '*/',
	bottom       =>   '*',
    },
    c_box2 => {
	top          =>   '*',
	left         => [ '/*',
			  ' *',
			  ' *' ],
	center       => [ '* /*',
			  '*  *',
			  '*/ *' ],
	right        => [ '* ',
			  '* ',
			  '*/' ],
	bottom       =>   '*',
    },
    box => {
	top    =>     "─",
	left   => [  "┌"  ,
		     "│"  ,
		     "└" ],
	center => [ "┐┌"  ,
		    "││"  ,
		    "┘└" ],
	right  => [ "┐"    ,
		    "│"    ,
		    "┘"   ],
	bottom =>     "─",
    },
    dash_box => {
	top    =>     "╴",
	left   => [  "╷"  ,
		     "╷"  ,
		     "╶" ],
	center => [ "╴╷"  ,
		    "╵╷"  ,
		    "╵╶" ],
	right  => [ "╴"    ,
		    "╵"    ,
		    "╵"   ],
	bottom =>   "╶",
    },
    round_box => {
	top    =>     "─",
	left   => [  "╭"  ,
		     "│"  ,
		     "╰" ],
	center => [ "╮╭"  ,
		    "││"  ,
		    "╯╰" ],
	right  => [ "╮"    ,
		    "│"    ,
		    "╯"   ],
	bottom =>     "─",
    },
    inner_box => {
	top    =>   "▄",
	left   => [ "▗" ,
		    "▐" ,
		    "▝" ],
	center => [ "▖▗" ,
		    "▌▐" ,
		    "▘▝" ],
	right  => [ "▖"  ,
		    "▌"  ,
		    "▘" ],
	bottom =>   "▀",
    },
    outer_box => {
	top    =>   "▀",
	left   => [ "▛"  ,
		    "▌"  ,
		    "▙" ],
	center => [ "▜▛" ,
		    "▐▌" ,
		    "▟▙" ],
	right  => [ "▜" ,
		    "▐" ,
		    "▟" ],
	bottom =>   "▄",
    },
    ladder => {
	top    =>    "─",
	bottom =>    "─",
	center => [ "┬"  ,
		    "│"  ,
		    "┴" ],
    },
    frame => {
	top    =>    "─",
	bottom =>    "─",
	left   => [ "┌"  ,
		    "│"  ,
		    "└" ],
	center => [ "┬"  ,
		    "│"  ,
		    "┴" ],
	right  => [ "┐"   ,
		    "│"   ,
		    "┘"  ],
    },
    dash_frame => {
	top    =>     "╴",
	left   => [  "╷"  ,
		     "╷"  ,
		     "╶" ],
	center => [  "╴"  ,
		     "╵"  ,
		     "└" ],
	right  => [ "╴"    ,
		    "╵"    ,
		    "╵"   ],
	bottom =>   "╶",
    },
    page_frame => {
	top    =>    "─",
	left   => [ "┌"  ,
		    "│"  ,
		    "└" ],
	right  => [ "┐"   ,
		    "│"   ,
		    "┘"  ],
	bottom =>    "─",
    },
    thin_shadow => {
	left   => [ " "  ,
		    " "  ,
		    "▝" ],
	center => [ "▖ " ,
		    "▌ " ,
		    "▘▝" ],
	right  => [ "▖" ,
		    "▌" ,
		    "▘" ],
	bottom =>   "▀",
    },
    shadow => {
	left   => " ",
	center => [ "▄ " ,
		    "█ " ,
		    "▀ " ],
	right  => [ "▄" ,
		    "█" ,
		    "▀" ],
	bottom =>   "▀",
    },
    thin_shadow_box => {
	top    =>   "─",
	left   => [ "┌"  ,
		    "│"  ,
		    "└" ],
	center => [ "┐ ┌"  ,
		    "▐ │"  ,
		    "▟ └" ],
	right  => [ "┐" ,
		    "▐" ,
		    "▟" ],
	bottom =>   "▄",
    },
    shadow_box => {
	top    =>   "─",
	left   => [ "┌"  ,
		    "│"  ,
		    "└" ],
	center => [ "┐ ┌"  ,
		    "▐▌│"  ,
		    "▟▌└" ],
	right  => [ "┐ " ,
		    "▐▌" ,
		    "▟▌" ],
	bottom =>   "▄",
    },
    fat_box => {
	top    =>   "▀",
	left   => "█",
	center => "█ █",
	right  => "█",
	bottom =>   "▄",
    },
    very_fat_box => {
	top    =>   "█",
	left   => "██",
	center => "██  ██",
	right  => "██",
	bottom =>   "█",
    },
    fat_frame => {
	top    =>   "▀",
	left   => "█",
	center => "█",
	right  => "█",
	bottom =>   "▄",
    },
    very_fat_frame => {
	top    =>   "█",
	left   => "██",
	center => "██",
	right  => "██",
	bottom =>   "█",
    },
    fat_dash_box => {
	top    => "▘",
	left   => [ "▘", "▘", "▚" ],
	center => [ "▚ ▘", "▗ ▘", "▗ ▚" ],
	right  => [ "▚", "▗", "▗" ],
	bottom => "▗",
    },
    fat_dash_frame => {
	top    => "▘",
	left   => [ "▘", "▘", "▚" ],
	center => [ "▚", "▗", "▗" ],
	right  => [ "▚", "▗", "▗" ],
	bottom => "▗",
    },
    zebra_frame => {
	top    => "▘",
	left   => [ "▘", "▘", "▚" ],
	center => [ "▚▘", "▗▘", "▗▚" ],
	right  => [ "▚", "▗", "▗" ],
	bottom => "▗",
    },
    checker_box => {
	top    => "▘",
	left   => "▚",
	center => "▚ ▚",
	right  => "▚",
	bottom => "▗",
    },
    checker_frame => {
	top    => "▘",
	left   => "▚",
	center => "▚",
	right  => "▚",
	bottom => "▗",
    },
    comb => {
	top    =>    "─",
	left   => [ "┌"  ,
		    "│"  ,
		    "│" ],
	center => [ "┬"  ,
		    "│"  ,
		    "│" ],
	right  => [ "┐"   ,
		    "│"   ,
		    "│"  ],
    },
    rake => {
	left   => [ "│"  ,
		    "│"  ,
		    "└" ],
	center => [ "│"  ,
		    "│"  ,
		    "┴" ],
	right  => [ "│"   ,
		    "│"   ,
		    "┘"  ],
	bottom =>    "─",
    },
    mesh => {
	left   => [ "│"  ,
		    "│"  ,
		    "├" ],
	center => [ "│"  ,
		    "│"  ,
		    "┼" ],
	right  => [ "│"  ,
		    "│"  ,
		    "┤" ],
	bottom =>   "─",
    },
    hsem => {
	top    =>   "─",
	left   => [ "├"  ,
		    "│"  ,
		    "│" ],
	center => [ "┼"  ,
		    "│"  ,
		    "│" ],
	right  => [ "┤"  ,
		    "│"  ,
		    "│" ],
    },
    dumbbell => {
	center => [ "▄"  , # "\x{2584}"
		    "│"  , # "\x{2502}"
		    "▀" ], # "\x{2580}"
    },
    ribbon => {
	center => [ "┌┐"  , # "\x{250c}\x{2510}"
		    "││"  , # "\x{2502}\x{2502}"
		    "└┘" ], # "\x{2514}\x{2518}"
    },
    round_ribbon => {
	center => [ "╭╮"  , # "\x{256D}\x{256E}"
		    "││"  , # "\x{2502}\x{2502}"
		    "╰╯" ], # "\x{2570}\x{256F}"
    },
    double_ribbon => {
	center => [ "╔╗"  , # "\x{2554}\x{2557}"
		    "║║"  , # "\x{2551}\x{2551}"
		    "╚╝" ], # "\x{255A}\x{255D}"
    },
    corner => {
	top    => " ",
	left   => [ "◲", " ", "◳" ],
	center => [ "◱ ◲", "   ", "◰ ◳" ],
	right  => [ "◱", " ", "◰" ],
	bottom => " ",
    },
    crop => {
	top    => " ",
	left   => [ "⌏", " ", "⌍" ],
	center => [ "⌎ ⌏", "   ", "⌌ ⌍" ],
	right  => [ "⌎", " " , "⌌" ],
	bottom => " ",
    },
    bracket => {
	left   => [ "┌", "│", "└" ],
	center => [ "┐ ┌", "│ │", "┘ └" ],
	right  => [ "┐", "│" , "┘" ],
    },
    side_bracket => {
	left   => [ "┌", "│", "└" ],
	center => [ "╷", "│", "╵" ],
	right  => [ "┐", "│" , "┘" ],
    },
    left_bracket => {
	left   => [ "┌", "│", "└" ],
	center  => [ "┌", "│", "└" ],
    },
    right_bracket => {
	center => [ "┐", "│" , "┘" ],
	right  => [ "┐", "│" , "┘" ],
    },
    paren => {
	left   => [ "⎛", "⎜", "⎝" ],
	center => [ "⎞ ⎛", "⎟ ⎜", "⎠ ⎝" ],
	right  => [ "⎞", "⎟" , "⎠" ],
    },
    );

for my $style (qw(line vbar hline bottom_line box dash_box shadow_box ladder frame dash_frame page_frame comb rake mesh bracket side_bracket left_bracket right_bracket
		  dumbbell ribbon)) {
    my $base = $template{$style};
    $template{"heavy_$style"} = {
	map {
	    my $v = $base->{$_};
	    $_ => ref $v ? [ map { heavy($_) } @$v ] : heavy($v);
	} keys %$base
    };
}

sub heavy {
    $_[0] =~ tr[─│┌┐└┘├┤┬┴┼╴╵╶╷][━┃┏┓┗┛┣┫┳┻╋╸╹╺╻]r;
}

sub new {
    my $class = shift;
    (bless { %template, __INSET__ => [ 1, 1 ] }, $class)->style(shift // 'none');
}

sub styles {
    my $obj = shift;
    grep { $_ !~ /^__/ } sort keys %$obj;
}

# The parts, by their letters
my %part = (t => 'top', b => 'bottom', l => 'left', r => 'right', c => 'center');

# STYLE:DRAW:BLANK draws the parts in DRAW and leaves the parts in
# BLANK blank.  -DRAW names the parts not to draw, and an empty DRAW
# draws the parts not in BLANK: STYLE, STYLE: and STYLE:: are the same.
# Return the name of the style, DRAW and BLANK.
sub _piece {
    my($obj, $s) = @_;
    my($name, $draw, $blank) = split /:/, $s, 3;
    $_ //= '' for $name, $draw, $blank;
    my $minus = $draw =~ s/^-//;
    for ($draw, $blank) {
	/^[tblrcnswe]*\z/ or die "$s: Unknown border part.\n";
	tr[nswe][tblr];
    }
    if ($minus or $draw eq '') {
	my $not = $minus ? $draw : $blank;
	$draw = join '', grep { index($not, $_) < 0 } keys %part;
    }
    if ($name =~ /^random$/i) {
	my @styles = $obj->styles;
	$name = $styles[rand @styles];
    }
    ($name =~ tr[-][_]r, $draw, $blank);
}

# Set the style, STYLE[:DRAW[:BLANK]] joined by +.  Each part is taken
# from the last style which draws it or leaves it blank, and the parts
# named by none are closed up: they are removed, and the panes get their
# columns.  A blank top or bottom is a line of spaces, where labels are
# shown, and a blank left, right or center keeps its width.
sub style {
    my($obj, $s) = @_;
    my(%from, %how);
    for (split /\+/, $s, -1) {
	my($name, $draw, $blank) = $obj->_piece($_);
	my $style = $obj->{$name} or return undef;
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
	my @r = ref $e ? @$e : $e // ();
	my @row = @r ? map { $r[$_ % @r] } 0 .. 2 : ('') x 3;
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

sub add_style {
    my $obj = shift;
    die if @_ % 2;
    while (my($name, $style) = splice @_, 0, 2) {
	$template{$name} = $style;
    }
    $obj;
}

1;
