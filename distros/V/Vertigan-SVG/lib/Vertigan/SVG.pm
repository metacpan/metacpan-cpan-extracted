=head1 NAME

Vertigan::SVG - SVG generation utilities

=head1 VERSION

Version 0.0.7

=head1 SYNOPSIS

  use Vertigan::SVG;
  my $svg = qr_svg($uri);
  my $svg = qr_svg($uri, { level => 'H' });

  use Vertigan::SVG qw(counter_svg);
  my $svg = counter_svg(1023, { font_size => 28, color => '#345' });

  my $i = Vertigan::SVG->new(1023);     # an object, for text or a number
  my $svg = $i->qr;                     # it as a QR code
  my $svg = $i->counter;                # it as a visit counter

=head1 DESCRIPTION

Vertigan::SVG began life as a humble attempt to make Vertigan::String smaller
but is quickly carving out a niche as one of the best kwalitee text to image
outfits around.

=head1 EXPORTS

C<qr_svg> is exported by default, and C<counter_svg> on request or with C<:all>.
C<:fatal>, added to any import list, makes the functions imported in it
croak at the caller's line instead of reporting an error and returning undef (see
L<Vertigan::Logging/fatal_import>). It doesn't cover methods.

=head1 FUNCTIONS

=cut

package Vertigan::SVG;
use v5.16;
use warnings;
use Carp qw(croak);
use Exporter ();
use Scalar::Util ();
use Vertigan::Encode qw(octets);
use Vertigan::Logging qw(error);

our $VERSION = '0.0.7';
our @EXPORT = qw(qr_svg);
our @EXPORT_OK = qw(qr_svg counter_svg);
our %EXPORT_TAGS = (all => [ @EXPORT_OK ], map { $_ => [ @EXPORT ] } qw(default std));
{ no warnings 'once'; *import = Vertigan::Logging::fatal_import(qw(qr_svg counter_svg)); }

=head2 qr_svg

  my $svg = qr_svg($uri);                        # a QR code as an SVG image
  my $svg = qr_svg($text, { level => 'H' });     # error correction L, M, Q, H
  my $svg = qr_svg($text, { module => 8 });      # 8 pixels a module (4)
  my $svg = qr_svg($text, { margin => 2 });      # quiet zone in modules (4)
  print qq{<div class="qr">$svg</div>};          # inline in a page

Takes text and an optional options hash; returns a QR code (ISO/IEC
18004, byte mode) for it as an SVG document: black modules on a white
square, with a quiet zone, one C<path>, no script. The smallest of
versions 1 to 10 that holds the text at the error-correction level is
used, so it holds up to 213 bytes at level C<M>, the default (271 at
C<L>, 151 at C<Q>, 119 at C<H>); longer text is reported and C<undef>
returned. The text is encoded as L<Vertigan::Encode/octets> does: a string with a
character above 0xFF, or in L<Vertigan::Encode/CHARACTER MODE> one with Perl's
UTF-8 flag on, as UTF-8, and other strings as their bytes.

C<module> is in pixels, above 0 and at most 512, and C<margin> a whole number of
modules, at most 100. The size in the SVG is the module size in pixels times the
modules across; the C<viewBox> lets CSS scale it. An undef text, a reference that
isn't an object, or options that aren't a hash reference with only these keys and
sound values, croaks.

Built for the C<otpauth://> URI L<Vertigan::Auth::MFA/enroll> returns,
which a phone scans to add the account.

B<NB:> An image of an enrolment URI carries the TOTP secret: send it only on
the page that enrols, over HTTPS, and don't cache or log it.

=cut

# QR tables, versions 1 to 10: per level, per version, the error-correction
# codewords per block and then [ blocks, data codewords per block ] groups
my %QR_EC = (
	L => [ [7,[1,19]], [10,[1,34]], [15,[1,55]], [20,[1,80]], [26,[1,108]], [18,[2,68]], [20,[2,78]], [24,[2,97]], [30,[2,116]], [18,[2,68],[2,69]] ],
	M => [ [10,[1,16]], [16,[1,28]], [26,[1,44]], [18,[2,32]], [24,[2,43]], [16,[4,27]], [18,[4,31]], [22,[2,38],[2,39]], [22,[3,36],[2,37]], [26,[4,43],[1,44]] ],
	Q => [ [13,[1,13]], [22,[1,22]], [18,[2,17]], [26,[2,24]], [18,[2,15],[2,16]], [24,[4,19]], [18,[2,14],[4,15]], [22,[4,18],[2,19]], [20,[4,16],[4,17]], [24,[6,19],[2,20]] ],
	H => [ [17,[1,9]], [28,[1,16]], [22,[2,13]], [16,[4,9]], [22,[2,11],[2,12]], [28,[4,15]], [26,[4,13],[1,14]], [26,[4,14],[2,15]], [24,[4,12],[4,13]], [28,[6,15],[2,16]] ],
);
my @QR_ALIGN = ([], [], [6,18], [6,22], [6,26], [6,30], [6,34], [6,22,38], [6,24,42], [6,26,46], [6,28,50]);
my %QR_LEVEL = (L => 1, M => 0, Q => 3, H => 2);   # the format information's two bits
my @QR_MASK = (
	sub { ($_[0] + $_[1]) % 2 == 0 },
	sub { $_[0] % 2 == 0 },
	sub { $_[1] % 3 == 0 },
	sub { ($_[0] + $_[1]) % 3 == 0 },
	sub { (int($_[0] / 2) + int($_[1] / 3)) % 2 == 0 },
	sub { ($_[0] * $_[1]) % 2 + ($_[0] * $_[1]) % 3 == 0 },
	sub { (($_[0] * $_[1]) % 2 + ($_[0] * $_[1]) % 3) % 2 == 0 },
	sub { (($_[0] + $_[1]) % 2 + ($_[0] * $_[1]) % 3) % 2 == 0 },
);   # each takes (row, column)
my (@QR_EXP, @QR_LOG);   # GF(256) with the polynomial 0x11D
{
	my $x = 1;
	for my $i (0 .. 254) { $QR_EXP[$i] = $x; $QR_LOG[$x] = $i; $x <<= 1; $x ^= 0x11D if $x & 0x100; }
	$QR_EXP[$_] = $QR_EXP[$_ - 255] for 255 .. 509;
}

sub qr_svg {
my ($text, $opt) = @_;
croak 'qr_svg: the text is required' unless defined $text;
croak 'qr_svg: the text must be a string, not a ' . ref($text) . ' reference' if ref $text and (!Scalar::Util::blessed($text) or $text->isa(__PACKAGE__));
croak 'qr_svg: options must be a hash reference' if defined $opt and ref $opt ne 'HASH';
my %o = %{ $opt // {} };
my $level  = delete($o{'level'})  // 'M';
my $module = delete($o{'module'}) // 4;
my $margin = delete($o{'margin'}) // 4;
croak "qr_svg: unknown option '" . (sort keys %o)[0] . "'" if %o;
croak 'qr_svg: level must be L, M, Q or H' unless !ref $level and exists $QR_LEVEL{$level};
croak 'qr_svg: module must be a number of pixels above 0 and at most 512' unless defined($module = _number($module)) and $module > 0 and $module <= 512;
croak 'qr_svg: margin must be a whole number of modules, at most 100' unless !ref $margin and $margin =~ /\A[0-9]+\z/ and $margin <= 100;
my $bytes = octets("$text");
utf8::downgrade($bytes);
my ($n, $m) = _qr_matrix($bytes, $level);
unless ($n) {
	my $max = _qr_capacity($level, 10);
	error 'qr_svg: the text is ' . length($bytes) . " bytes; a QR code holds at most $max at level $level";
	return undef;
}
my $w = $n + 2 * $margin;
my $path = '';
for my $r (0 .. $n - 1) {
	my $row = join '', @{ $m->[$r] };
	while ($row =~ /(1+)/g) {
		my $len = length $1;
		$path .= 'M' . (pos($row) - $len + $margin) . ' ' . ($r + $margin) . "h${len}v1h-${len}z";
	}
}
my $px = _decimal($w * $module);
return qq{<svg xmlns="http://www.w3.org/2000/svg" width="$px" height="$px" viewBox="0 0 $w $w" shape-rendering="crispEdges" role="img" aria-label="QR code">}
     . qq{<rect width="$w" height="$w" fill="#fff"/><path d="$path" fill="#000"/></svg>};
}


=head2 counter_svg

  my $svg = counter_svg(1023);
  my $svg = counter_svg($hits, { font_size => 28, color => '#345' });
  my $svg = counter_svg($hits, { face => 'Arial', padding => 8 });
  my $svg = Vertigan::SVG->counter_svg(1023);    # as a class method

Takes a whole number, 0 or more, and an optional options hash; returns it as SVG
text, for a visit counter or the like. A number that isn't 1 to 20 digits and
nothing else is reported and C<undef> returned, so remove the newline from one
that is read from a file.

C<font_size> is in pixels (24, at most 512), C<padding> in pixels (4, at most
256), C<face> a font family or list of them (C<monospace>, which gives every
digit the same width), and C<color> C<#> with 3, 4, 6 or 8 hex digits (C<#222>)
or a CSS colour name. Any single word is taken for a name: a browser draws one it
doesn't know in black. Any other option or value croaks, and so does an undef
number or a reference.

=cut

sub counter_svg {
shift if @_ && defined $_[0] && !ref($_[0]) && $_[0] eq __PACKAGE__;
my ($number, $opt) = @_;
croak 'counter_svg: a number is required' unless defined $number && !ref($number);
croak 'counter_svg: options must be a hash reference' if defined $opt && ref($opt) ne 'HASH';
my %o = %{ $opt // {} };
my $size = delete($o{'font_size'}) // 24;
my $color = delete($o{'color'}) // '#222';
my $face = delete($o{'face'}) // 'monospace';
my $padding = delete($o{'padding'}) // 4;
croak "counter_svg: unknown option '" . (sort keys %o)[0] . "'" if %o;
croak 'counter_svg: font_size must be a number of pixels above 0 and at most 512'
    unless defined($size = _number($size)) && $size > 0 && $size <= 512;
croak 'counter_svg: padding must be a number of pixels, 0 to 256'
    unless defined($padding = _number($padding)) && $padding <= 256;
# Keep colours to CSS names or hex notation; arbitrary CSS values could carry
# functions or external references into an SVG served to browsers.
croak 'counter_svg: color must be a CSS colour name or hex colour'
    unless !ref($color) && ($color =~ /\A#(?:[0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})\z/ || $color =~ /\A[a-zA-Z][a-zA-Z0-9-]*\z/);
croak 'counter_svg: face must be a plain font-family name or list'
    unless !ref($face) && length($face) && $face !~ /[<>\x00-\x1f\x7f]/;
unless ($number =~ /\A[0-9]{1,20}\z/) {
	error 'counter_svg: the number is not 1 to 20 digits';
	return undef;
}
my $digits = "$number";
my $length = length($digits) * $size * 0.6;
my $width = _decimal($length + 2 * $padding);
my $height = _decimal($size * 1.25 + 2 * $padding);
my $baseline = _decimal($padding + $size);
$_ = _decimal($_) for ($size, $length);
# Escape attribute text even though the options are validated: font family
# names may legitimately contain quotes, ampersands or apostrophes.
for ($face) {
    s/&/&amp;/g;
    s/"/&quot;/g;
    s/'/&apos;/g;
}
return qq{<svg xmlns="http://www.w3.org/2000/svg" width="$width" height="$height" viewBox="0 0 $width $height" role="img" aria-label="$digits">}
     . qq{<text x="50%" y="$baseline" text-anchor="middle" font-family="$face" font-size="$size" fill="$color" textLength="$length" lengthAdjust="spacingAndGlyphs">$digits</text></svg>};
}

=head2 new

  my $i = Vertigan::SVG->new($text);    # or a number
  my $i = new Vertigan::SVG($text);     # the same, but not after use v5.36
  my $svg = $i->qr({ level => 'H' });
  my $svg = $i->counter({ font_size => 28 });

An object that holds one text or number, for L</qr> and L</counter> to draw as
often as you like. The value is copied. An undef one, or a reference that isn't an
object, croaks.

=cut

sub new {
my ($class, $value) = @_;
croak 'new: a text or number is required' unless defined $value;
croak 'new: needs a text or number, not a ' . ref($value) . ' reference' if ref $value and !Scalar::Util::blessed($value);
return bless { value => "$value" }, $class;
}

=head2 qr

  my $svg = $i->qr;                              # what the object holds
  my $svg = $i->qr({ level => 'H' });
  my $svg = Vertigan::SVG::qr($text);            # as a function
  my $svg = Vertigan::SVG->qr($text, { level => 'H' });  # as a class method

L</qr_svg> under another name, with the same options, result and messages. It isn't
exported, because C<qr(...)> is Perl's own regexp quote.

=cut

sub qr {
_unwrap(\@_);
goto &qr_svg;
}

=head2 counter

  my $svg = $i->counter;                         # what the object holds
  my $svg = $i->counter({ font_size => 28 });
  my $svg = Vertigan::SVG::counter($number);     # as a function
  my $svg = Vertigan::SVG->counter($number);     # as a class method

L</counter_svg> under another name, with the same options, result and messages. It
isn't exported.

=cut

sub counter {
_unwrap(\@_);
goto &counter_svg;
}

sub END {
}

# The arguments of a method as those of the function behind it: an object gives
# the value it holds, and the name of the class is taken off
sub _unwrap {
my ($args) = @_;
my $first = $args->[0];
if (Scalar::Util::blessed($first) && $first->isa(__PACKAGE__)) { shift @$args; unshift @$args, $first->{'value'}; }
elsif (defined $first && !ref $first && $first eq __PACKAGE__) { shift @$args; }
return;
}

# In a program that has called setlocale, Perl may read and write 2.5 as 2,5, but
# SVG only takes a point, so numbers with a fraction are read and written by hand.
# _number gives the number that an option holds, or undef if it isn't one, and
# _decimal gives a number as text, to at most six places.
sub _number {
my ($given) = @_;
return undef if ref $given or $given !~ /\A([0-9]*)(?:[.,]([0-9]*))?\z/;
my ($whole, $part) = ($1, $2 // '');
return undef unless length "$whole$part";
return ($whole || 0) + ($part || 0) / 10 ** length $part;
}

sub _decimal {
my ($n) = @_;
my $text = sprintf '%07.0f', $n * 1e6;    # no fraction, so neither point nor comma
$text =~ s/([0-9]{6})\z/.$1/;
$text =~ s/\.?0+\z//;
return $text;
}

# The bytes a version holds in byte mode at a level
sub _qr_capacity {
my ($level, $ver) = @_;
my ($ecn, @groups) = @{ $QR_EC{$level}[$ver - 1] };
my $dw = 0;
$dw += $_->[0] * $_->[1] for @groups;
return int(($dw * 8 - 4 - ($ver < 10 ? 8 : 16)) / 8);
}

# Reed-Solomon error-correction codewords for a block
my %QR_GEN;
sub _qr_ec {
my ($data, $n) = @_;
my $g = $QR_GEN{$n} //= do {
	my @g = (1);
	for my $i (0 .. $n - 1) {
		my @next = (0) x (@g + 1);
		for my $j (0 .. $#g) { $next[$j] ^= $g[$j]; $next[$j + 1] ^= _qr_mul($g[$j], $QR_EXP[$i]); }
		@g = @next;
	}
	\@g;
};
my @r = (0) x $n;
for my $b (@$data) {
	my $f = $b ^ shift @r;
	push @r, 0;
	if ($f) { $r[$_] ^= _qr_mul($g->[$_ + 1], $f) for 0 .. $n - 1; }
}
return @r;
}

sub _qr_mul { return ($_[0] && $_[1]) ? $QR_EXP[ $QR_LOG[ $_[0] ] + $QR_LOG[ $_[1] ] ] : 0; }

# The modules of the QR code for $bytes at $level, as (size, rows of 0 and 1),
# with the mask that scores least; an empty list if it doesn't fit version 10
sub _qr_matrix {
my ($bytes, $level) = @_;
my ($ver) = grep { length($bytes) <= _qr_capacity($level, $_) } 1 .. 10;
return unless $ver;
my ($ecn, @groups) = @{ $QR_EC{$level}[$ver - 1] };
my $dw = 0;
$dw += $_->[0] * $_->[1] for @groups;
# the data: mode, count, bytes, terminator, padding
my $bits = '0100' . sprintf('%0*b', ($ver < 10 ? 8 : 16), length $bytes) . unpack('B*', $bytes);
my $room = $dw * 8 - length $bits;
$bits .= '0' x ($room < 4 ? $room : 4);
$bits .= '0' x ((8 - length($bits) % 8) % 8);
my @data = map { oct("0b$_") } unpack('(A8)*', $bits);
my $pad = 0;
push @data, (0xEC, 0x11)[ $pad++ % 2 ] while @data < $dw;
# in blocks, each with its error correction, interleaved
my (@blocks, @ecs);
my $at = 0;
for my $grp (@groups) {
	for (1 .. $grp->[0]) {
		my @b = @data[ $at .. $at + $grp->[1] - 1 ];
		$at += $grp->[1];
		push @blocks, \@b;
		push @ecs, [ _qr_ec(\@b, $ecn) ];
	}
}
my @words;
my $longest = $groups[-1][1];
for my $i (0 .. $longest - 1) { push @words, map { $_->[$i] } grep { $i < @$_ } @blocks; }
for my $i (0 .. $ecn - 1) { push @words, map { $_->[$i] } @ecs; }
# the function patterns
my $n = 17 + 4 * $ver;
my (@m, @fn);
my $set = sub { my ($r, $c, $v) = @_; $m[$r][$c] = $v ? 1 : 0; $fn[$r][$c] = 1; };
for my $o ([0, 0], [0, $n - 7], [$n - 7, 0]) {
	for my $dr (-1 .. 7) {
		for my $dc (-1 .. 7) {
			my ($r, $c) = ($o->[0] + $dr, $o->[1] + $dc);
			next if $r < 0 or $c < 0 or $r >= $n or $c >= $n;
			my $d = abs($dr - 3) > abs($dc - 3) ? abs($dr - 3) : abs($dc - 3);
			$set->($r, $c, $d != 2 && $d != 4);
		}
	}
}
for my $i (8 .. $n - 9) { $set->(6, $i, $i % 2 == 0); $set->($i, 6, $i % 2 == 0); }
my @al = @{ $QR_ALIGN[$ver] };
for my $r (@al) {
	for my $c (@al) {
		next if ($r == 6 and $c == 6) or ($r == 6 and $c == $al[-1]) or ($r == $al[-1] and $c == 6);
		for my $dr (-2 .. 2) {
			for my $dc (-2 .. 2) {
				my $d = abs($dr) > abs($dc) ? abs($dr) : abs($dc);
				$set->($r + $dr, $c + $dc, $d != 1);
			}
		}
	}
}
_qr_format($set, $n, $level, 0);   # reserves the format areas, and sets the dark module
if ($ver >= 7) {
	my $rem = $ver;
	$rem = ($rem << 1) ^ (($rem >> 11) * 0x1F25) for 1 .. 12;
	my $vb = ($ver << 12) | $rem;
	for my $i (0 .. 17) {
		my $bit = ($vb >> $i) & 1;
		my ($a, $b) = ($n - 11 + $i % 3, int($i / 3));
		$set->($b, $a, $bit);
		$set->($a, $b, $bit);
	}
}
# the codewords, two columns at a time, up and down from the bottom right
my $stream = join '', map { sprintf '%08b', $_ } @words;
my $i = 0;
for (my $right = $n - 1; $right >= 1; $right -= 2) {
	$right = 5 if $right == 6;
	my $up = (($right + 1) & 2) == 0;
	for my $vert (0 .. $n - 1) {
		my $r = $up ? $n - 1 - $vert : $vert;
		for my $c ($right, $right - 1) {
			next if $fn[$r][$c];
			$m[$r][$c] = $i < length $stream ? substr($stream, $i++, 1) + 0 : 0;
		}
	}
}
# the mask that scores least
my ($best, $score);
for my $k (0 .. 7) {
	my @t = map { [ @$_ ] } @m;
	for my $r (0 .. $n - 1) {
		for my $c (0 .. $n - 1) { $t[$r][$c] ^= 1 if !$fn[$r][$c] and $QR_MASK[$k]->($r, $c); }
	}
	_qr_format(sub { $t[ $_[0] ][ $_[1] ] = $_[2] ? 1 : 0 }, $n, $level, $k);
	my $p = _qr_penalty(\@t, $n);
	($best, $score) = (\@t, $p) if !defined $score or $p < $score;
}
return ($n, $best);
}

# The format information (level and mask, with its BCH bits), both copies,
# and the dark module
sub _qr_format {
my ($set, $n, $level, $mask) = @_;
my $d = ($QR_LEVEL{$level} << 3) | $mask;
my $rem = $d;
$rem = ($rem << 1) ^ (($rem >> 9) * 0x537) for 1 .. 10;
my $f = (($d << 10) | $rem) ^ 0x5412;
my $bit = sub { ($f >> $_[0]) & 1 };
$set->($_, 8, $bit->($_)) for 0 .. 5;
$set->(7, 8, $bit->(6));
$set->(8, 8, $bit->(7));
$set->(8, 7, $bit->(8));
$set->(8, 14 - $_, $bit->($_)) for 9 .. 14;
$set->(8, $n - 1 - $_, $bit->($_)) for 0 .. 7;
$set->($n - 15 + $_, 8, $bit->($_)) for 8 .. 14;
$set->($n - 8, 8, 1);
return;
}

# ISO/IEC 18004's penalty score for a masked symbol: runs of five or more,
# 2x2 blocks of one colour, finder-like patterns (dark:light:dark:light:dark
# runs of 1:1:3:1:1, at any scale, with four light on one side and one on the
# other, the border being light), and the share of dark
sub _qr_penalty {
my ($m, $n) = @_;
my $p = 0;
my @lines = map { join '', @{ $m->[$_] } } 0 .. $n - 1;
for my $c (0 .. $n - 1) { push @lines, join '', map { $m->[$_][$c] } 0 .. $n - 1; }
for my $l (@lines) {
	while ($l =~ /(0{5,}|1{5,})/g) { $p += length($1) - 2; }
	my @run = map { length } ('0' x $n . $l . '0' x $n) =~ /(0+|1+)/g;   # light first and last
	for (my $i = 3; $i + 3 < @run; $i += 2) {   # each dark run, with three runs either side
		my $u = $run[$i - 2];
		next unless $run[$i - 1] == $u and $run[$i] == 3 * $u and $run[$i + 1] == $u and $run[$i + 2] == $u;
		$p += 40 if $run[$i - 3] >= 4 * $u and $run[$i + 3] >= $u;
		$p += 40 if $run[$i + 3] >= 4 * $u and $run[$i - 3] >= $u;
	}
}
for my $r (0 .. $n - 2) {
	for my $c (0 .. $n - 2) {
		my $v = $m->[$r][$c];
		$p += 3 if $m->[$r][$c + 1] == $v and $m->[$r + 1][$c] == $v and $m->[$r + 1][$c + 1] == $v;
	}
}
my $dark = () = join('', @lines[0 .. $n - 1]) =~ /1/g;
my $total = $n * $n;
$p += 10 * (int((abs($dark * 20 - $total * 10) + $total - 1) / $total) - 1);   # each 5% from half, past the first
return $p;
}

1;

__END__

=head1 AUTHOR

Steven Vertigan. C<steve@vertigan.au>

=head1 ACKNOWLEDGEMENTS

=over 4

=item *

Although originally coded by hand most parts of this module have been reviewed
for security and improved by Claude Opus & Sonnet 4.8 to 5.6.

=back

=head1 LICENSE

This library is free software. You may distribute it under the same terms
as Perl itself.

=cut
