package Text::ANSI::Image;

our $VERSION = "0.10";

use v5.16;
use warnings;
use Carp;
use File::Spec;
use File::Temp ();
use POSIX qw(ceil floor);
use MIME::Base64 ();
use Time::HiRes ();

# The methods which auto tries, in order: the first which the terminal
# supports is taken.
our @METHODS = qw(kitty);

# The types of images which are known
our @TYPES = qw(png jpeg gif svg);

# The pixels of an image which a cell takes, unless term or
# TERM_CELLSIZE tells another: about a character of the text of a web
# page (16 pixels of CSS), so that an image takes as much of the width
# of the text as in a browser, on any display and with any font; the
# terminal draws it in the cells, which grow with the font
our @CELL = (8, 17);

# Lines of the terminal which an image leaves free
our $MARGIN = 4;

# The commands which make an image PNG, or smaller
our $SIPS = '/usr/bin/sips';

# The command which draws an SVG, of librsvg: sips leaves out the images
# in it, and ImageMagick runs this one.  It takes no file but those in
# the directory of the SVG and below, nothing from the network, and runs
# no script.  An SVG which takes more seconds than the limit is given up.
our $RSVG = 'rsvg-convert';
our $RSVG_LIMIT = 10;
our $LIMIT;		# of the command being run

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
	inline => undef,	# file, data or rows: the image sent in its rows (kitty)
	cache  => undef,	# directory where the files made are kept (kitty)
	tmux   => 0,		# in tmux: the images go through it (kitty)
	%opt,
    }, $class;
    !defined $obj->{inline} or $obj->{inline} =~ /\A(?:file|data|rows)\z/
	or croak "Text::ANSI::Image: inline is file, data or rows, not '$obj->{inline}'";
    !defined $obj->{cache} or -d $obj->{cache}
	or croak "Text::ANSI::Image: cache is not a directory: '$obj->{cache}'";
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

# Columns and rows of the terminal and the pixels of an image which a
# cell takes: from term, "COLSxROWS" or "COLSxROWS:WxH", or the columns
# and rows of the tty; the size of a cell not in term is TERM_CELLSIZE,
# or 0, for @CELL.  Not the pixels of the screen which the tty tells:
# they change with the display and the font, which would change the
# cells of an image; they are kept for screen_cell.  An empty list when
# there is no terminal.  As a class method, term is the argument.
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
	} elsif (my @t = tty_size()) {
	    @r = (@t[0, 1], 0, 0);
	    $self->{_screen} = $t[2] && $t[3] ? [ @t[2, 3] ] : [ env_cellsize('TERM_SCREEN_CELL') ];
	}
	if (@r and not $cell) {
	    my @cell = env_cellsize('TERM_CELLSIZE');
	    @r[2, 3] = @cell if @cell;
	}
	\@r;
    };
    @{$self->{_terminal}};
}

# The pixels of the screen in a cell, as the tty tells (twice as many
# on a Retina display), or TERM_SCREEN_CELL when it does not, as in a
# container, or an empty list: for the resolution of the
# image sent, not for its size
sub screen_cell {
    my $self = shift;
    $self->terminal;
    my($w, $h) = @{$self->{_screen} // []};
    $w && $h ? ($w, $h) : ();
}

# Width, height and type (png, jpeg, gif or svg) of an image file, read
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
	return;
    }
    if ($head =~ /\A(?:\xef\xbb\xbf)?\s*</) {
	seek $fh, 0, 0;
	read $fh, my $text, 65536;
	my @size = svg_size($text) or return;
	return (@size, 'svg');
    }
    return;
}

# Pixels of CSS in a unit of length
my %UNIT = ('' => 1, px => 1, pt => 96 / 72, pc => 16, in => 96,
	    cm => 96 / 2.54, mm => 96 / 25.4, em => 16, ex => 8);

# Width and height of an SVG, in pixels of CSS, from its beginning: the
# width and height of its <svg>, or those of the viewBox for what is
# not there or is a percentage.  An empty list when it is not an SVG,
# or tells no size.
sub svg_size {
    my $text = shift;
    my($attr) = $text =~ m{\A
	(?: \xef\xbb\xbf )?
	(?> \s+ | <\?.*?\?> | <!--.*?--> | <!DOCTYPE [^>\[]* (?: \[ .*? \] \s* )? > )*
	<(?:[\w.-]+:)?svg (?= [\s/>] ) ( (?: [^>"']++ | "[^"]*" | '[^']*' )*+ ) >
    }xs or return;
    my %attr;
    $attr{$1} = $2 // $3
	while $attr =~ /\G\s*([^\s=]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/gc;
    my $num = qr/[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?/;
    my @box = ($attr{viewBox} // '') =~ /\A\s*$num[\s,]+$num[\s,]+($num)[\s,]+($num)\s*\z/;
    my($w, $h) = map {
	my($n, $unit) = ($attr{$_} // '') =~ /\A\s*($num)([a-z]*)\s*\z/;
	defined $n && defined $UNIT{$unit} ? $n * $UNIT{$unit} : undef;
    } qw(width height);
    if (@box and $box[0] > 0 and $box[1] > 0) {
	$w //= defined $h ? $h * $box[0] / $box[1] : $box[0];
	$h //= $w * $box[1] / $box[0];
    }
    grep { !defined or $_ <= 0 } $w, $h and return;
    map { ceil($_ - 1e-6) } $w, $h;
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
    # the size given (the width and height of an HTML <img>, in pixels
    # of CSS), one of them alone keeping the aspect ratio, for the
    # cells; the image itself is sent as it is
    my($sw, $sh) = ($w, $h);
    if (my($pw, $ph) = @{$opt{size} // []}) {
	$pw //= 0; $ph //= 0;
	($sw, $sh) = $pw && $ph ? ($pw, $ph)
		   : $pw        ? ($pw, $pw * $h / $w)
		   : $ph        ? ($ph * $w / $h, $ph)
		   :              ($w, $h);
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
# larger PNG is the file itself when neither is there.  An SVG is drawn
# by rsvg-convert, as wide as MAX even when it is smaller, as it has no
# pixels of its own.  undef when it cannot be made.  The path is given to the command as an argument of
# its own, never through a shell, and with a directory in front, so
# that it cannot be taken as an option or as a "coder:" of
# ImageMagick.  The file made is kept until temp_done.  Its name has
# "tty-graphics-protocol", without which kitty does not remove it, nor
# iTerm2 read it, when it is sent as a temporary file (t=t).
sub png {
    my($self, $file, $w, $type, $max) = @_;
    return $file if $type eq 'png' and $w <= $max;
    my $in = File::Spec->rel2abs($file);
    my $tmp = File::Temp->new(TEMPLATE => 'tty-graphics-protocol-XXXXXXXX',
			      TMPDIR => 1, SUFFIX => '.png');
    my @cmd;
    my $limit = 0;
    if ($type eq 'svg') {
	my $rsvg = which($RSVG) // return undef;
	@cmd = ($rsvg, '--format=png', '--width=' . int $max, "--output=$tmp", $in);
	$limit = $RSVG_LIMIT;
    } elsif (-x $SIPS) {
	@cmd = ($SIPS, '-s', 'format', 'png',
		($w > $max ? ('--resampleWidth', int $max) : ()),
		$in, '--out', "$tmp");
    } elsif (my $magick = which('magick')) {
	@cmd = ($magick, "${in}[0]", ($w > $max ? ('-resize', int($max) . 'x') : ()), "png:$tmp");
    } else {
	return $type eq 'png' ? $file : undef;
    }
    local $LIMIT = $limit;
    run(@cmd) and -s "$tmp" or return undef;
    push @{$self->{_temp}}, $tmp;
    "$tmp";
}

# Run a command without a shell, its output thrown away: true when it
# exits with 0.  With $LIMIT, it is stopped by SIGALRM after the seconds.
sub run {
    # a path given as a string of characters goes as its bytes of UTF-8
    my @cmd = map { my $s = $_; utf8::encode($s) if utf8::is_utf8($s); $s } @_;
    my $pid = fork // return 0;
    if ($pid == 0) {
	open STDOUT, '>', File::Spec->devnull;
	open STDERR, '>', File::Spec->devnull;
	if ($LIMIT) {
	    local $SIG{ALRM} = 'DEFAULT';
	    alarm $LIMIT;
	    exec { $cmd[0] } @cmd or POSIX::_exit(127);
	}
	exec { $cmd[0] } @cmd or POSIX::_exit(127);
    }
    waitpid $pid, 0;
    $? == 0;
}

# The pixels of an image, for a terminal which takes no PNG: [ W, H,
# DATA, CH ], where DATA is the rows of W x H pixels of CH bytes, RGB
# (3) or RGBA (4) when the image has transparency, not wider than MAX
# when it is given.  Made by sips (macOS), as a TIFF without
# compression, or by ImageMagick, in one run.  undef when neither can.
sub pixels {
    my($self, $file, $max) = @_;
    my $in = File::Spec->rel2abs($file);
    my($w, $h, $type) = $self->info($file) or return undef;
    if ($type eq 'svg') {
	my $png = $self->png($file, $w, $type, $max || $w) // return undef;
	return $self->pixels($png);
    }
    my $nw = $max && $w > $max ? int $max : undef;
    if (-x $SIPS) {
	my $tmp = File::Temp->new(SUFFIX => '.tiff');
	if (run($SIPS, '-s', 'format', 'tiff', ($nw ? ('--resampleWidth', $nw) : ()),
		$in, '--out', "$tmp")) {
	    my $pix = read_tiff("$tmp");
	    return opaque($pix) if $pix;
	}
	# sips makes the alpha premultiplied when it resamples: a PNG
	# of the width first, then its pixels
	if ($nw) {
	    my $png = $self->png($file, $w, 'other', $nw);
	    return $self->pixels($png) if $png && $png ne $file;
	}
    }
    if (my $magick = which('magick')) {
	my $tmp = File::Temp->new(SUFFIX => '.rgba');
	run($magick, "${in}[0]", ($nw ? ('-resize', "${nw}x") : ()), '-depth', '8', "rgba:$tmp")
	    or return undef;
	my $data = slurp("$tmp") // return undef;
	# the height that -resize makes is known by the data
	my $pw = $nw // $w;
	my $ph = $nw ? length($data) / ($pw * 4) : $h;
	$ph == int $ph && length $data == $pw * $ph * 4 or return undef;
	return opaque([ $pw, $ph, $data, 4 ]);
    }
    undef;
}

sub slurp {
    my $file = shift;
    open my $fh, '<:raw', $file or return undef;
    local $/;
    scalar <$fh>;
}

# Pixels of RGBA with no transparency made RGB, which is less.  The
# data is worked on in parts, so that a large image takes no list of
# its bytes.
my $PART = 3 * 4 * 16384;
sub opaque {
    my $pix = shift;
    $pix->[3] == 4 or return $pix;
    my $data = $pix->[2];
    for (my $i = 0; $i < length $data; $i += $PART) {
	my $alpha = pack 'C*', unpack '(x3C)*', substr $data, $i, $PART;
	return $pix if $alpha =~ /[^\xff]/;
    }
    [ @$pix[0, 1], convert($data, 4, sub { pack '(a3)*', unpack '(a3x)*', shift }), 3 ];
}

# DATA of pixels of N bytes, each part of whole pixels made another by
# CODE
sub convert {
    my($data, $n, $code) = @_;
    my $out = '';
    my $part = $PART / 3 * $n;
    for (my $i = 0; $i < length $data; $i += $part) {
	$out .= $code->(substr $data, $i, $part);
    }
    $out;
}

# The pixels of a TIFF without compression, in one plane, as sips
# writes it: [ W, H, DATA, CH ] as pixels gives.  Samples of 16 bits
# are made 8 by their high byte; gray and a palette are made RGB; alpha
# is taken only when it is not premultiplied.  undef for another.
sub read_tiff {
    my $data = slurp(shift) // return undef;
    length $data >= 8 or return undef;
    my $order = substr $data, 0, 2;
    my($s, $l) = $order eq 'II' ? ('v', 'V') : $order eq 'MM' ? ('n', 'N') : return undef;
    unpack($s, substr $data, 2, 2) == 42 or return undef;
    my $ifd = unpack $l, substr $data, 4, 4;
    $ifd + 2 <= length $data or return undef;
    my $n = unpack $s, substr $data, $ifd, 2;
    $ifd + 2 + 12 * $n <= length $data or return undef;
    my %tag;
    for my $i (0 .. $n - 1) {
	my($tag, $type, $count, $val) = unpack "$s$s${l}a4", substr $data, $ifd + 2 + 12 * $i, 12;
	my($size, $fmt) = $type == 3 ? (2, $s) : $type == 4 ? (4, $l) : next;
	my $bytes = $size * $count;
	if ($bytes > 4) {
	    my $off = unpack $l, $val;
	    $off + $bytes <= length $data or return undef;
	    $val = substr $data, $off, $bytes;
	}
	$tag{$tag} = [ unpack "$fmt$count", $val ];
    }
    my $one = sub { my($t, $default) = @_; $tag{$t} ? $tag{$t}[0] : $default };
    my($w, $h, $spp, $photo) = map { $one->($_) } 256, 257, 277, 262;
    $w and $h and $spp and defined $photo or return undef;
    $one->(259, 1) == 1 and $one->(284, 1) == 1 or return undef;
    my $bits = $tag{258} // [ 1 ];
    @$bits == $spp or return undef;
    my $depth = $bits->[0];
    ($depth == 8 or $depth == 16) and not grep { $_ != $depth } @$bits or return undef;
    # gray (0 is black), RGB, or a palette, with alpha not premultiplied
    my $kind = $photo == 1 && $spp <= 2 ? 'gray'
	     : $photo == 2 && ($spp == 3 || $spp == 4) ? 'rgb'
	     : $photo == 3 && $spp == 1 ? 'palette'
	     : return undef;
    $spp == 2 || $spp == 4 and $one->(338, 0) != 2 and return undef;
    my($offs, $lens) = @tag{273, 279};
    $offs and $lens and @$offs == @$lens or return undef;
    my $size = $w * $h * $spp * $depth / 8;
    my $pix = '';
    for my $i (0 .. $#$offs) {
	last if length $pix >= $size;
	$offs->[$i] + $lens->[$i] <= length $data or return undef;
	$pix .= substr $data, $offs->[$i], $lens->[$i];
    }
    length $pix >= $size or return undef;
    substr($pix, $size) = '';
    # 16 bits: the high byte of each sample
    $pix = convert($pix, 2, sub { pack 'C*', unpack $order eq 'MM' ? '(Cx)*' : '(xC)*', shift })
	if $depth == 16;
    if ($kind eq 'palette') {
	my $map = $tag{320} or return undef;
	@$map == 3 * 256 or return undef;
	my @rgb = map { pack 'C3', map { $_ >> 8 } @$map[$_, 256 + $_, 512 + $_] } 0 .. 255;
	return [ $w, $h, convert($pix, 1, sub { join '', @rgb[unpack 'C*', shift] }), 3 ];
    }
    if ($kind eq 'gray') {
	return [ $w, $h, convert($pix, 1, sub { pack '(a3)*', map { $_ x 3 } unpack '(a)*', shift }), 3 ]
	    if $spp == 1;
	return [ $w, $h, convert($pix, 2, sub { pack '(a4)*', map { substr($_, 0, 1) x 3 . substr($_, 1) } unpack '(a2)*', shift }), 4 ];
    }
    [ $w, $h, $pix, $spp ];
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

# Ask the terminal, in one round trip, its name and version (XTVERSION),
# whether it takes kitty graphics (a query of an image sent in it),
# and whether it reads a file by its path (a query of a file of three
# bytes, made for it), which it does not on another machine.  The
# replies are read until that of DA1, which every terminal answers, or
# for TIMEOUT seconds.  A hash of probe_replies, or undef with no
# terminal or no reply.  FH is the terminal, for tests.
sub probe {
    my($class, %opt) = @_;
    my $fh = $opt{fh};
    $fh or open $fh, '+<:raw', $opt{tty} // '/dev/tty' or return undef;
    my $timeout = $opt{timeout} // 1;
    my $tmp = File::Temp->new(TEMPLATE => 'tty-graphics-protocol-XXXXXXXX', TMPDIR => 1);
    # a PNG of a pixel: iTerm2 reads nothing else by its path
    binmode $tmp;
    print $tmp MIME::Base64::decode_base64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC');
    close $tmp;
    my $path = File::Spec->rel2abs("$tmp");
    utf8::encode($path) if utf8::is_utf8($path);
    $path = MIME::Base64::encode_base64($path, '');
    # no echo, and the replies as they come; the modes are put back,
    # and the input not read thrown away, at the end and on a signal
    my($term, $lflag);
    if (-t $fh) {
	$term = POSIX::Termios->new;
	$term->getattr(fileno $fh) or undef $term;
    }
    my $restore = sub {
	$term or return;
	$term->setlflag($lflag);
	$term->setattr(fileno $fh, POSIX::TCSAFLUSH());
	undef $term;
    };
    local @SIG{qw(INT TERM HUP)} = (sub {
	my $sig = shift;
	$restore->();
	$SIG{$sig} = 'DEFAULT';
	kill $sig, $$;
    }) x 3;
    if ($term) {
	$lflag = $term->getlflag;
	$term->setlflag($lflag & ~(POSIX::ECHO() | POSIX::ICANON()));
	$term->setattr(fileno $fh, POSIX::TCSANOW());
    }
    syswrite $fh, join '',
	"\e[>0q",
	"\e_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\e\\",
	"\e_Gi=32,s=1,v=1,a=q,t=f,f=100;$path\e\\",
	"\e[c";
    my $in = '';
    my $end = Time::HiRes::time() + $timeout;
    while ((my $left = $end - Time::HiRes::time()) > 0) {
	my $rin = '';
	vec($rin, fileno $fh, 1) = 1;
	select(my $rout = $rin, undef, undef, $left) > 0 or last;
	sysread $fh, my $buf, 4096 or last;
	$in .= $buf;
	last if $in =~ /\e\[\?[\d;]*c/;
    }
    $restore->();
    $in =~ /\e\[\?[\d;]*c/ or return undef;
    +{ probe_replies($in) };
}

# What the replies to probe tell: name and version, from XTVERSION,
# which comes as "NAME VERSION" or "NAME(VERSION)"; graphics and file,
# 1 when the query was OK.  Nothing when they have no reply of DA1.
sub probe_replies {
    my $in = shift;
    $in =~ /\e\[\?[\d;]*c/ or return;
    my %r = (graphics => 0, file => 0);
    if ($in =~ /\eP>\|([^\e]*)\e\\/) {
	my $v = $1;
	@r{qw(name version)} = ($1, $2) if $v =~ /\A([^\s(]+)[\s(]+v?([^\s():]+)/;
    }
    $r{graphics} = 1 if $in =~ /\e_Gi=31;OK\e\\/;
    $r{file} = 1 if $in =~ /\e_Gi=32;OK\e\\/;
    %r;
}

# The size of a cell in the environment variable NAME, WxH; a wrong one
# is warned of
sub env_cellsize {
    my $name = shift;
    my $env = $ENV{$name} // return;
    $env eq '' and return;
    my @cell = $env =~ /\A(\d+(?:\.\d+)?)x(\d+(?:\.\d+)?)\z/;
    if (not @cell or not $cell[0] > 0 && $cell[1] > 0) {
	carp "Text::ANSI::Image: WxH expected for $name, not '$env'";
	return;
    }
    @cell;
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

Version 0.10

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
or in the rows (see B<inline>), and the terminal draws it in the cells, in its full resolution.
kitty, Ghostty and iTerm2 3.7.3 or later support it, and herdr with
its C<kitty_graphics> on.

=back

PNG, JPEG, GIF and SVG files are shown.  The type is detected from the
content, not the name of the file.  The C<kitty> method sends PNG; a
JPEG or a GIF is converted to PNG by C<sips> (macOS) or ImageMagick,
and is not shown without them.  An SVG is drawn as a PNG, as fine as
its cells need, by C<rsvg-convert> of librsvg, and is not shown without
it: C<sips> leaves out the images in an SVG.  It takes only the files in
the directory of the SVG and below, nothing from the network, and runs
no script; the text of C<foreignObject> is not drawn.  A compressed SVG
(C<.svgz>) is not shown.  A PNG much larger than the room is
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

The size of the terminal, in columns and rows, and the pixels of an
image which a cell takes.  By default the columns and rows are read
from F</dev/tty>, and a cell takes 8x17 pixels, or
B<TERM_CELLSIZE>; see L</ENVIRONMENT>.

=item B<tty> => I<FILE>

Where the data of the images is sent by B<flush> (default:
F</dev/tty>).

=item B<width> => I<N>, B<rows> => I<N>

The most columns and rows that an image may take (default: the
terminal width, and its height but four lines).

=item B<types> => [ I<TYPE>, ... ]

The types of images shown: C<png>, C<jpeg>, C<gif> and C<svg>
(default: all).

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
the images sent before are not seen in kitty, Ghostty, iTerm2 3.7.10
or later and herdr, which keep them for each screen.  The terminal
must be on the same host, and read the files: herdr does not.

=item B<inline> => C<file> | C<data> | C<rows>

Put in the rows the sequences which send the images, in place of
sending them by B<flush> (C<kitty> only), so that they are sent again
whenever the rows are shown: by a pager, after the terminal has let
the images go to make room for others, or on the alternate screen,
where kitty, Ghostty, iTerm2 3.7.10 or later and herdr do not show
the images sent before.
B<flush> sends nothing then, and B<resend> is not written.

=over 4

=item C<file>

The path of the file, at the beginning of the first row: short, but
the file must be there when the rows are shown, on the host of the
terminal.  herdr does not read the files: C<data> is the way there.  A PNG is sent as it is, however large; a JPEG, a GIF or an SVG,
which is made PNG in a temporary file, is sent as C<data>, or by the
path of the PNG in B<cache>.

=item C<data>

The PNG itself, at the beginning of the first row, made no wider than
the pixels of its cells, as all of it is sent again whenever it is
shown.

=item C<rows>

Each row is an image of its own, the pixels of a slice of the image,
at its beginning, so that a row shows its part without the others.
Each slice has the shape of a row of the cells, of the screen when the
tty tells it, so that the terminal fills the row with it: the image is
padded with transparent pixels to the right and the bottom for it.
It is made no wider than the pixels of its cells, as all of it is
sent again whenever it is shown.
The pixels are made by C<sips> or ImageMagick; the image is not shown
without them, nor an SVG without C<rsvg-convert>.  B<osc> does not go with it.
With B<cache>, each slice is a PNG file in it, and the row has its
path in place of the pixels, as with C<file>: the rows are short.

=back

A pager has to pass the sequences on: C<less> does with
C<LESSANSIOSCCHARS=]_*> and C<LESSANSIOSCALLOW=8,0> (less 715 has
it): it takes them for OS commands of number 0.

=item B<cache> =E<gt> I<DIRECTORY>

A directory where the files made for B<inline> are kept: the slices of
C<rows>, and the PNG of a JPEG, a GIF or an SVG, which C<file> sends by its
path then.  Each is named by the path, the size and the time of the
image and by its cells, and is made only when it is not there.  They
are not removed; the terminal reads them whenever the rows are shown.

=item B<tmux> =E<gt> C<1> | C<file>

The rows are shown in B<tmux> (C<kitty> only): the sequences which
send the images are put in the passthrough sequence of tmux
(C<ESC P tmux; ... ESC \>), which gives them to the terminal outside.
C<allow-passthrough> of tmux (3.3 or later) has to be on for the pane.
The rows themselves are text to tmux, which draws them again when the
window is shown again or its panes change; the terminal outside has to
take colors of 24 bits (C<RGB> of C<terminal-features>), as the color
is the id of the image.  tmux shows all on one screen of the terminal,
so the images sent by B<flush> are seen in a pager as well.  C<less>
(716) does not pass on the sequences of B<inline> in this form.

With C<file>, B<flush> sends the path of a PNG in place of its data,
and that of the PNG in B<cache> for the other types: the data of many
images takes long to go through tmux.  The terminal outside has to
read the files.

=back

=item B<rows>(I<FILE>, I<OPTIONS>)

Returns the rows of the image of I<FILE>, as lines without newlines,
or an empty list when it is not shown: the file is not found, not an
image, of a type not in B<types>, or cannot be converted.  B<width>,
B<rows> and B<types> may be given for this call.  An image is as large
as its pixels, and not larger than the room.

B<size> =E<gt> [ I<W>, I<H> ] gives the size of the image in pixels
of CSS, in place of its pixels, as the C<width> and C<height> of an
HTML C<< <img> >>: one of them alone (the other C<undef> or 0) keeps
the aspect ratio.  The image is sent as it is, and the terminal fits
it to the cells, so that an image with twice as many pixels as its
size is drawn finer on a Retina display, as C<2x> of C<srcset> in
HTML.

=item B<flush>

Sends to the terminal what the rows given so far need: the images
for C<kitty>.  Call it before the rows are shown, or soon after.
With B<inline>, it sends nothing, and no B<resend> is written.

=item B<method>

The name of the method of the object.

=item B<supported>

Whether the terminal supports the method, by the environment.  It is
a class method: C<< Text::ANSI::Image::kitty->supported >>.

=item B<terminal>

Columns, rows and the size of a cell in pixels of the terminal.  As a
class method, it takes I<term> as the argument:
C<< Text::ANSI::Image->terminal >> reads the size of F</dev/tty>.

=item B<probe>(I<OPTIONS>)

A class method, which asks the terminal (F</dev/tty>, or B<tty>) in
one round trip, and returns a hash reference:

    { name => 'iTerm2', version => '3.7.10', graphics => 1, file => 1 }

I<name> and I<version> are those which the terminal tells (XTVERSION),
when it does; I<graphics> is 1 when it takes the images of the kitty
graphics protocol, and I<file> when it reads a file of this machine by
its path, which it does not on another one.  It is undef when there is
no terminal, or no reply in B<timeout> seconds (default: 1).  That the
terminal takes the images does not tell that it draws the Unicode
placeholders, which I<name> may.

=item B<info>(I<FILE>)

Width, height and type of an image file, or an empty list.  Those of an
SVG are its C<width> and C<height>, or those of its C<viewBox>, in
pixels of CSS.  It is a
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

The pixels of an image which a cell takes (default: 8x17).  The
numbers may have fractions, as C<9.6x19.2>.  The size given by
B<term> is taken over it.

An image takes as many cells as its pixels divided by this size,
whatever the display and the font: 8 pixels to a cell is about a
character of the text of a web page (16 pixels of CSS), so that an
image takes as much of the width of the text as in a browser.  The
terminal draws it in the cells, so that it grows with the font, as
an image of a web page does when the page is zoomed, and it is drawn
finer when the screen has more pixels than the image needs, as on a
Retina display.  A larger size makes images smaller.

=item B<TERM_SCREEN_CELL>=I<W>B<x>I<H>

The pixels of the screen in a cell, for a terminal which does not tell
them, as in a container of B<docker>.  When the terminal tells them,
it is not used.  It decides how finely an image is drawn, not how many
cells it takes.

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
