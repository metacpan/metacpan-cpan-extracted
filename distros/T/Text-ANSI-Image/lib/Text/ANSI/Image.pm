package Text::ANSI::Image;

our $VERSION = "0.05";

use v5.16;
use warnings;
use Carp;
use File::Spec;
use File::Temp ();
use POSIX qw(ceil floor);
use Exporter 'import';
our @EXPORT_OK = qw(shellenv);

# The methods which auto tries, in order: the first which the terminal
# supports is taken.
our @METHODS = qw(kitty);

# The types of images which are known
our @TYPES = qw(png jpeg gif);

# The size of a cell in pixels when the terminal does not tell it
our @CELL = (8, 17);

# Seconds to wait for the answer of the terminal when it is asked
our $TIMEOUT = 0.5;

# Pixels of an image in a point, when the size of a cell is in points:
# 1, as a web browser shows an image of no density given (a pixel of
# CSS is a point), as large on a Retina display as on others; an image
# of high resolution is given its size in points (size of rows)
our $DENSITY = 1;

# Lines of the terminal which an image leaves free
our $MARGIN = 4;

# The commands which make an image PNG, or smaller
our $SIPS = '/usr/bin/sips';

# new(method => NAME, ...): an object of the method NAME, which is the
# module Text::ANSI::Image::NAME.  With "auto" (the default), of the
# first method in @METHODS which the terminal supports, or undef when
# it supports none.  A method module calls it as its own new.
sub new {
    my($class, %opt) = @_;
    if ($class eq __PACKAGE__) {
	my $method = delete $opt{method} // 'auto';
	if ($method eq 'auto') {
	    for my $m (@METHODS) {
		my $c = $class->method_class($m);
		return $c->new(%opt) if $c->supported;
	    }
	    return undef;
	}
	return $class->method_class($method)->new(%opt);
    }
    my $obj = bless {
	term  => undef,		# COLSxROWS:WxH, or from the tty
	tty   => '/dev/tty',	# where the data goes
	width => 0,		# columns that an image may take
	rows  => 0,		# rows that an image may take
	types => undef,		# types of images shown, all by default
	osc   => 0,		# tell the file of each image (kitty)
	resend => undef,	# file for the sequences which send them again (kitty)
	%opt,
    }, $class;
    $obj->terminal;		# a wrong size dies here
    $obj;
}

# The class of a method, loaded
sub method_class {
    my($class, $name) = @_;
    $name =~ /\A\w+\z/ or croak "Text::ANSI::Image: not a name of a method: '$name'";
    my $c = __PACKAGE__ . "::$name";
    eval "require $c; 1" or croak "Text::ANSI::Image: unknown method: $name";
    $c;
}

# The name of the method of an object
sub method {
    my $self = shift;
    (ref $self || $self) =~ s/.*:://r;
}

# Whether the terminal supports the method: the method module says
sub supported { 0 }

# The most columns and rows that an image may take, 0 for no limit
sub max_cells { 0 }

# Columns, rows and the size of a cell in pixels of the terminal: from
# term, "COLSxROWS" or "COLSxROWS:WxH", or from the window size of the
# tty.  The size of a cell not in term is TERM_CELLSIZE, the pixels of
# an image which a cell takes, or, for the tty, the size in points
# which the terminal tells (iTerm2) times $DENSITY, or else the pixels
# of the screen (twice as many on a Retina display), or 0 when it is
# not known.  An empty list when there is no terminal.  As a class
# method, term is the argument.
sub terminal {
    my $self = shift;
    $self = { term => shift } unless ref $self;
    $self->{_terminal} //= do {
	my $spec = $self->{term};
	my(@r, $cell);
	if (defined $spec and $spec ne '') {
	    @r = $spec =~ /\A(\d+)x(\d+)(?::(\d+)x(\d+))?\z/
		or croak "Text::ANSI::Image: COLSxROWS:WxH expected for term, not '$spec'";
	    $_ //= 0 for @r;
	    $cell = $r[2] && $r[3];
	} else {
	    @r = tty_size();
	}
	# the size of a cell not given in term: TERM_CELLSIZE, or the size
	# in points which the terminal tells, when the size is of the tty
	if (@r and not $cell) {
	    my @cell = env_cellsize();
	    @cell = asked_cellsize() if not @cell and not (defined $spec and $spec ne '');
	    @r[2, 3] = @cell if @cell;
	}
	\@r;
    };
    @{$self->{_terminal}};
}

# Width, height and type (png, jpeg or gif) of an image file, read
# from its header.  Only what the header says is believed, not the
# name of the file.  An empty list when it is none of them.
sub info {
    my($class, $file) = @_;
    open my $fh, '<:raw', $file or return;
    read $fh, my $head, 32 or return;
    if ($head =~ /\A\x89PNG\r\n\x1a\n....IHDR(.{4})(.{4})/s) {
	return (unpack('N', $1), unpack('N', $2), 'png');
    }
    if ($head =~ /\AGIF8[79]a(..)(..)/s) {
	return (unpack('v', $1), unpack('v', $2), 'gif');
    }
    if ($head =~ /\A\xff\xd8/) {
	seek $fh, 2, 0;
	while (read($fh, my $m, 4) == 4) {
	    my($ff, $type, $len) = unpack 'CCn', $m;
	    last if $ff != 0xff or $len < 2;
	    # a start of frame: SOF0-SOF15 but DHT, JPG and DAC
	    if ($type >= 0xc0 and $type <= 0xcf
		and $type != 0xc4 and $type != 0xc8 and $type != 0xcc) {
		read $fh, my $sof, 5 or last;
		my(undef, $h, $w) = unpack 'Cnn', $sof;
		return ($w, $h, 'jpeg');
	    }
	    seek $fh, $len - 2, 1;
	}
    }
    return;
}

# The size of an image of WxH pixels in cells: as large as its pixels,
# and not larger than the room, which is width and rows (or those of
# the object), the terminal width and its height but $MARGIN lines,
# and max_cells of the method.  An empty list when there is no room.
sub cells {
    my($self, $w, $h, %opt) = @_;
    $w > 0 && $h > 0 or return;
    my($tcols, $trows, $cw, $ch) = $self->terminal or return;
    ($cw, $ch) = @CELL unless $cw && $ch;
    my $max_cols = $opt{width} || $self->{width} || $tcols;
    my $max_rows = $opt{rows}  || $self->{rows}  || $trows - $MARGIN;
    if (my $max = $self->max_cells) {
	$max_cols = $max if $max_cols > $max;
	$max_rows = $max if $max_rows > $max;
    }
    return if $max_cols < 1 or $max_rows < 1;
    my $cols = ceil($w / $cw);
    $cols = $max_cols if $cols > $max_cols;
    my $rows = ceil($cols * $cw * $h / $w / $ch);
    if ($rows > $max_rows) {
	$rows = $max_rows;
	$cols = floor($rows * $ch * $w / $h / $cw) || 1;
    }
    ($cols, $rows);
}

# The rows of an image: lines of text without newlines, or an empty
# list when it is not shown, because the file is not an image, its
# type is not in types (of the call or of the object), or there is no
# room.  The method draws them with render.
sub rows {
    my($self, $file, %opt) = @_;
    -f $file && -r _ or return;
    my($w, $h, $type) = $self->info($file) or return;
    if (my $types = $opt{types} // $self->{types}) {
	grep { $_ eq $type } @$types or return;
    }
    # the size in points given (the width and height of an HTML <img>),
    # one of them alone keeping the aspect ratio, as the pixels of an
    # image of $DENSITY for the cells; the image itself is sent as it is
    my($sw, $sh) = ($w, $h);
    if (my($pw, $ph) = @{$opt{size} // []}) {
	$pw //= 0; $ph //= 0;
	($sw, $sh) = $pw && $ph ? ($pw, $ph)
		   : $pw        ? ($pw, $pw * $h / $w)
		   : $ph        ? ($ph * $w / $h, $ph)
		   :              ($w / $DENSITY, $h / $DENSITY);
	$_ *= $DENSITY for $sw, $sh;
    }
    my($cols, $rows) = $self->cells($sw, $sh, %opt) or return;
    $self->render($file, $w, $h, $type, $cols, $rows);
}

# render(FILE, W, H, TYPE, COLS, ROWS): the rows of the image in COLS x
# ROWS cells.  The method module has it.
sub render { croak ref(shift) . ": no render" }

# Send what the rows need to the terminal.  Nothing by default.
sub flush { }

# A PNG of the image, not wider than MAX pixels: the file itself when
# it is such a PNG, or one made by sips (macOS) or ImageMagick.  A
# larger PNG is the file itself when neither is there.  undef when it
# cannot be made.  The path is given to the command as an argument of
# its own, never through a shell, and with a directory in front, so
# that it cannot be taken as an option or as a "coder:" of
# ImageMagick.  The file made is kept until temp_done.
sub png {
    my($self, $file, $w, $type, $max) = @_;
    return $file if $type eq 'png' and $w <= $max;
    my $in = File::Spec->rel2abs($file);
    my $tmp = File::Temp->new(SUFFIX => '.png');
    my @cmd;
    if (-x $SIPS) {
	@cmd = ($SIPS, '-s', 'format', 'png',
		($w > $max ? ('--resampleWidth', int $max) : ()),
		$in, '--out', "$tmp");
    } elsif (my $magick = which('magick')) {
	@cmd = ($magick, $in, ($w > $max ? ('-resize', int($max) . 'x') : ()), "png:$tmp");
    } else {
	return $type eq 'png' ? $file : undef;
    }
    my $pid = fork // return undef;
    if ($pid == 0) {
	open STDOUT, '>', File::Spec->devnull;
	open STDERR, '>', File::Spec->devnull;
	exec { $cmd[0] } @cmd or POSIX::_exit(127);
    }
    waitpid $pid, 0;
    $? == 0 and -s "$tmp" or return undef;
    push @{$self->{_temp}}, $tmp;
    "$tmp";
}

# Forget the files made by png
sub temp_done { delete shift->{_temp} }

# Columns, rows and the size of a cell in the pixels of the screen, from
# the window size of the tty; the size of a cell is 0 when it is not
# told.  An empty list when there is no tty.
sub tty_size {
    open my $tty, '+<', '/dev/tty' or return;
    my $TIOCGWINSZ = $^O eq 'darwin' ? 0x40087468 : 0x5413;
    my $buf = "\0" x 8;
    ioctl $tty, $TIOCGWINSZ, $buf or return;
    my($rows, $cols, $x, $y) = unpack 'S4', $buf;
    $rows && $cols or return;
    ($cols, $rows, $x ? $x / $cols : 0, $y ? $y / $rows : 0);
}

# The pixels of the screen in a point, of the main screen of macOS (the
# one with the window in front), by osascript; empty when not known
sub screen_scale {
    $^O eq 'darwin' or return;
    open my $fh, '-|', 'osascript', '-l', 'JavaScript', '-e',
	'ObjC.import("AppKit"); $.NSScreen.mainScreen.backingScaleFactor'
	or return;
    my $scale = <$fh> // return;
    close $fh or return;
    $scale =~ /\A\s*(\d+(?:\.\d+)?)\s*\z/ && $1 > 0 ? $1 : ();
}

# The size of a cell in TERM_CELLSIZE, WxH; a wrong one is warned of
sub env_cellsize {
    my $env = $ENV{TERM_CELLSIZE} // return;
    $env eq '' and return;
    my @cell = $env =~ /\A(\d+(?:\.\d+)?)x(\d+(?:\.\d+)?)\z/;
    if (not @cell or not $cell[0] > 0 && $cell[1] > 0) {
	carp "Text::ANSI::Image: WxH expected for TERM_CELLSIZE, not '$env'";
	return;
    }
    @cell;
}

# The size of a cell in the pixels of an image: the size in points
# which the terminal tells, times $DENSITY; asked once in a process
my $asked;
sub asked_cellsize {
    $asked //= [ map { $_ * $DENSITY } ask_cellsize() ];
    @$asked;
}

# shellenv: print the lines which set the environment of this module in
# a shell, for eval; only those of the variables which are known.
# True when it prints any.
#   eval "$(perl -MText::ANSI::Image=shellenv -e shellenv)"
sub shellenv {
    my @line;
    if (my($w, $h) = shell_cellsize()) {
	push @line, sprintf "export TERM_CELLSIZE=%gx%g\n", $w, $h;
    }
    print @line;
    scalar @line;
}

# The size of a cell in the pixels of an image, for TERM_CELLSIZE: the
# size in points which the terminal tells (iTerm2), or else the size in
# the pixels of the screen which the tty tells, divided by the scale of
# the screen (macOS), both times $DENSITY.  Asking macOS takes a tenth
# of a second, which is why it is done here, once in a shell, and not
# for each image.  Empty when not known.
sub shell_cellsize {
    my($w, $h) = asked_cellsize();
    return ($w, $h) if $w;
    my(undef, undef, $x, $y) = tty_size() or return;
    my $scale = $x && $y && screen_scale() or return;
    # the pixels of a cell are counted over the whole window, with its
    # margins: a tenth is enough, as a cell in points may be a half
    map { sprintf('%.1f', $_ / $scale * $DENSITY) + 0 } $x, $y;
}

# The width and height of a cell in points, asked of the terminal by
# ReportCellSize of iTerm2, followed by the request of the primary
# device attributes (DA1), which every terminal answers, so that the
# answer of one which does not know the first is not waited for.
sub ask_cellsize {
    my $answer = ask_tty("\e]1337;ReportCellSize\a\e[c", qr/\e\[\?[\d;]*c/) // return;
    $answer =~ /\e\]1337;ReportCellSize=([\d.]+);([\d.]+)/ or return;
    $2 > 0 && $1 > 0 or return;
    ($2, $1);
}

# Send REQUEST to the terminal and read its answer until END, or for
# $TIMEOUT seconds; undef when there is no terminal to ask.  A process
# which is not in the foreground does not touch the terminal, which
# would stop it (as Getopt::EX::termcolor does).
sub ask_tty {
    my($request, $end) = @_;
    open my $tty, '+<', '/dev/tty' or return;
    my $fd = fileno $tty;
    POSIX::tcgetpgrp($fd) == getpgrp() or return;
    local $SIG{TTOU} = local $SIG{TTIN} = 'IGNORE';
    my $save = POSIX::Termios->new;
    $save->getattr($fd) or return;
    my $raw = POSIX::Termios->new;
    $raw->getattr($fd);
    $raw->setlflag($raw->getlflag & ~(POSIX::ECHO() | POSIX::ICANON()));
    $raw->setcc(POSIX::VMIN(), 1);
    $raw->setcc(POSIX::VTIME(), 0);
    $raw->setattr($fd, POSIX::TCSANOW());
    syswrite $tty, $request;
    require Time::HiRes;
    my $limit = Time::HiRes::time() + $TIMEOUT;
    my $answer = '';
    while ($answer !~ $end) {
	my $left = $limit - Time::HiRes::time();
	last if $left <= 0;
	vec(my $rin = '', $fd, 1) = 1;
	select($rin, undef, undef, $left) > 0 or last;
	sysread($tty, $answer, 256, length $answer) or last;
    }
    $save->setattr($fd, POSIX::TCSANOW());
    $answer;
}

sub which {
    my $name = shift;
    for my $dir (File::Spec->path) {
	my $path = "$dir/$name";
	return $path if -f $path && -x _;
    }
    undef;
}

1;

__END__

=encoding utf-8

=head1 NAME

Text::ANSI::Image - images as lines of text for the terminal

=head1 SYNOPSIS

    use Text::ANSI::Image;

    my $img = Text::ANSI::Image->new or exit;   # no method for the terminal
    print "$_\n" for $img->rows('logo.png', width => 40);
    $img->flush;

=head1 VERSION

Version 0.05

=head1 DESCRIPTION

=begin html

<p><img width="602" src="https://raw.githubusercontent.com/tecolicom/Text-ANSI-Image/main/images/ansipic.png"></p>

=end html

This module draws an image in a terminal as lines of text.  The lines
can be laid out, folded around, paged and scrolled like any other
text: put in columns by L<ansicolumn(1)|App::ansicolumn>, shown by
C<less>, and they stay with the text around them.

How the lines are made is the I<method>.  Each method is a module
C<Text::ANSI::Image::>I<NAME>.  The one of this distribution is:

=over 4

=item C<kitty>

The Unicode placeholders of the kitty graphics protocol.  Each cell
of the image is the character U+10EEEE, with its row and column as
combining characters and the id of the image as the foreground
color.  The image itself is sent to the terminal once, by B<flush>,
and the terminal draws it in the cells, in its full resolution.
kitty, Ghostty and iTerm2 3.7.3 or later support it.

=back

PNG, JPEG and GIF files are shown.  The type is detected from the
content, not the name of the file.  The C<kitty> method sends PNG; a
JPEG or a GIF is converted to PNG by C<sips> (macOS) or ImageMagick,
and is not shown without them.  A PNG much larger than the room is
reduced by the same tools to send less data, or sent as it is without
them.

=head1 METHODS

=over 4

=item B<new>(I<OPTIONS>)

Returns an object of a method.  The options are:

=over 4

=item B<method> => I<NAME>

The method: C<kitty>, or C<auto> (the default), the first method in
C<@Text::ANSI::Image::METHODS> which the terminal supports.  With
C<auto>, B<new> returns C<undef> when the terminal supports none.  An
unknown name dies.

=item B<term> => I<COLS>B<x>I<ROWS>[B<:>I<W>B<x>I<H>]

The size of the terminal, in columns and rows, and the size of a cell
in pixels.  By default it is read from F</dev/tty>.  A cell of 8x17
pixels is taken when its size is not known.  The size of a cell not
given here is B<TERM_CELLSIZE> when it is set; see L</ENVIRONMENT>.

=item B<tty> => I<FILE>

Where the data of the images is sent by B<flush> (default:
F</dev/tty>).

=item B<width> => I<N>, B<rows> => I<N>

The most columns and rows that an image may take (default: the
terminal width, and its height but four lines).

=item B<types> => [ I<TYPE>, ... ]

The types of images shown: C<png>, C<jpeg> and C<gif> (default: all).

=item B<osc> => I<BOOL>

Put a private OSC at the beginning of each row, which tells the id of
the image, its size in cells and the absolute path of the file, for a
program which draws the image itself where its cells are, as
L<ansi2pdf|https://github.com/tecolicom/App-ansi2pdf> does (default:
off; C<kitty> only).  Terminals ignore it:

    ESC ] 7771 ; i=ID,c=COLS,r=ROWS ; FILE ESC \

=item B<resend> => I<FILE>

B<flush> also appends to I<FILE> the sequences which send the images
again by the paths of their files, which the terminal reads: the file
of the image as it is (C<t=f>), or the PNG made from it, a temporary
file which is not removed and which the terminal removes after
reading it (C<t=t>) (C<kitty> only).  They are short, so that another
program can send them later: as the initialization string of B<less>
(C<LESS_TERMCAP_ti>), after it switches to the alternate screen, where
the images sent before are not seen in kitty and Ghostty, which keep
them for each screen.  The terminal must be on the same host.

=back

=item B<rows>(I<FILE>, I<OPTIONS>)

Returns the rows of the image of I<FILE>, as lines without newlines,
or an empty list when it is not shown: the file is not found, not an
image, of a type not in B<types>, or cannot be converted.  B<width>,
B<rows> and B<types> may be given for this call.  An image is as large
as its pixels, and not larger than the room.

B<size> =E<gt> [ I<W>, I<H> ] gives the size of the image in points,
as the C<width> and C<height> of an HTML C<< <img> >>: one of them
alone (the other C<undef> or 0) keeps the aspect ratio.  The image is
sent as it is, and the terminal fits it to the cells, so that an image
with twice as many pixels as its size is drawn finer on a Retina
display, as C<2x> of C<srcset> in HTML.

=item B<flush>

Sends to the terminal what the rows given so far need: the images
for C<kitty>.  Call it before the rows are shown, or soon after.

=item B<method>

The name of the method of the object.

=item B<supported>

Whether the terminal supports the method, by the environment.  It is
a class method: C<< Text::ANSI::Image::kitty->supported >>.

=item B<terminal>

Columns, rows and the size of a cell in pixels of the terminal.  As a
class method, it takes I<term> as the argument:
C<< Text::ANSI::Image->terminal >> reads the size of F</dev/tty>.

=item B<info>(I<FILE>)

Width, height and type of an image file, or an empty list.  It is a
class method too.

=item B<cells>(I<W>, I<H>, I<OPTIONS>)

The columns and rows that an image of I<W> x I<H> pixels takes.

=back

=head1 METHOD MODULES

A method is a module C<Text::ANSI::Image::>I<NAME>, a subclass of
Text::ANSI::Image, which has:

=over 4

=item B<render>(I<FILE>, I<W>, I<H>, I<TYPE>, I<COLS>, I<ROWS>)

The rows of the image in I<COLS> x I<ROWS> cells.  Required.

=item B<supported>

Whether the terminal supports it (default: no).

=item B<max_cells>

The most columns and rows it can draw (default: 0, no limit).

=item B<flush>

What is sent to the terminal (default: nothing).

=back

B<png> is there for a method which needs a PNG of the image.

=head1 ENVIRONMENT

=over 4

=item B<TERM_CELLSIZE>=I<W>B<x>I<H>

The size of a cell, in the pixels of an image, in place of the size
which the terminal tells or which is asked of it.  The numbers may
have fractions, as C<12x24.5>.  The size given by B<term> is taken
over it.

Without it, the terminal is asked for the size of a cell in points
by C<ReportCellSize> of iTerm2, once in a process, and a pixel of an
image is taken as a point (C<$Text::ANSI::Image::DENSITY>, 1), as a
web browser shows an image: it takes the same cells on a Retina
display and on others, as large as in a browser.  The size of an image
in points can be given to B<rows> by B<size>, as the C<width> and
C<height> of an HTML C<< <img> >>.  The terminal is asked, and the answer
waited for half a second at most, less when it answers the request of
the device attributes which follows.  Other terminals are not known
to tell the size in points; then the size of a cell in the pixels of
the screen is taken, which a terminal counts twice as many on a
Retina display as on others, so that an image takes half as many
cells there.

The variable saves asking the terminal, or gives a size where it
cannot be asked.

=back

=head1 FUNCTIONS

=over 4

=item B<shellenv>

Prints the lines which set the variables of L</ENVIRONMENT> in a
shell, for C<eval>, and returns true; a variable which is not known is
left out, so that it is not set, and nothing is printed and false
returned when none is known.  In a shell, so that the terminal is not
asked by each command:

    eval "$(perl -MText::ANSI::Image=shellenv -e shellenv)"

It prints C<export TERM_CELLSIZE=>I<W>B<x>I<H>, the size of a cell in
the pixels of an image: the size in points which the terminal tells
(iTerm2), or else, on macOS, the size in the pixels of the screen
which the tty tells divided by the scale of the main screen, which is
asked of macOS by C<osascript> (a tenth of a second), both times
C<$Text::ANSI::Image::DENSITY>: the same size on a Retina display and
on others, in any terminal which tells the size of its window in
pixels.  The scale is of the screen when it is run, so run it on the
screen where the terminal is used.

=back

=head1 SEE ALSO

L<Terminal graphics protocol, Unicode placeholders|https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders>

L<App::mdee>, which shows the images of Markdown files with it.

L<App::ansicolumn>, L<Text::ANSI::Fold>

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright © 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
