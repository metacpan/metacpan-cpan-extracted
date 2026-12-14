use strict;
use warnings;
use Test::More 0.98;
use File::Temp qw(tempdir);
use Compress::Zlib qw(compress crc32);

use lib 't/lib';
use Images ();

use Text::ANSI::Image;

my $dir = tempdir(CLEANUP => 1);
my $serial = 0;

# A TIFF of 8-bit samples, without compression unless given, of the
# strips given, in the byte order II or MM
sub tiff {
    my($order, $spp, $strips, %opt) = @_;
    my($s, $l) = $order eq 'II' ? ('v', 'V') : ('n', 'N');
    my($w, $h) = ($opt{w} // 1, $opt{h} // 1);
    my $data = join '', @$strips;
    my $head = 8;
    my @off;
    my $o = $head;
    for (@$strips) { push @off, $o; $o += length }
    my $extra = '';		# arrays of more than one value
    my @tag;
    my $arr = sub {
	my($tag, $type, @v) = @_;
	my $fmt = $type == 3 ? $s : $l;
	if (@v * ($type == 3 ? 2 : 4) <= 4) {
	    push @tag, [ $tag, $type, scalar @v, pack("$fmt*", @v) . "\0" x 4 ];
	} else {
	    push @tag, [ $tag, $type, scalar @v, \ pack("$fmt*", @v) ];
	}
    };
    $arr->(256, 3, $w);
    $arr->(257, 3, $h);
    $arr->(258, 3, ($opt{bits} // 8) x $spp);
    $arr->(259, 3, $opt{compression} // 1);
    $arr->(262, 3, $opt{photometric} // ($spp >= 3 ? 2 : 1));
    $arr->(273, 4, @off);
    $arr->(277, 3, $spp);
    $arr->(278, 3, 1);
    $arr->(279, 4, map { length } @$strips);
    $arr->(284, 3, 1);
    $arr->(320, 3, @{$opt{colormap}}) if $opt{colormap};
    $arr->(338, 3, $opt{extra} // 2) if $spp == 2 or $spp == 4;
    my $ifd = $o;
    my $after = $ifd + 2 + 12 * @tag + 4;
    my $body = pack($s, scalar @tag);
    for my $t (@tag) {
	my($tag, $type, $n, $v) = @$t;
	if (ref $v) {
	    $body .= pack("$s$s$l$l", $tag, $type, $n, $after + length $extra);
	    $extra .= $$v;
	} else {
	    $body .= pack("$s$s$l", $tag, $type, $n) . substr($v, 0, 4);
	}
    }
    $body .= pack($l, 0);
    my $file = sprintf "%s/t%d.tiff", $dir, ++$serial;
    Images::write_file($file, $order . pack($s, 42) . pack($l, $ifd) . $data . $body . $extra);
}

*read_tiff = \&Text::ANSI::Image::read_tiff;

is_deeply(read_tiff(tiff('MM', 3, ["\x01\x02\x03\x04\x05\x06"], w => 2)),
	  [2, 1, "\x01\x02\x03\x04\x05\x06", 3], 'RGB, MM');
is_deeply(read_tiff(tiff('II', 3, ["\x01\x02\x03\x04\x05\x06"], w => 2)),
	  [2, 1, "\x01\x02\x03\x04\x05\x06", 3], 'RGB, II');
is_deeply(read_tiff(tiff('MM', 1, ["\x10", "\x20"], h => 2)),
	  [1, 2, "\x10\x10\x10\x20\x20\x20", 3], 'gray, two strips');
is_deeply(read_tiff(tiff('MM', 4, ["\x01\x02\x03\x80"])),
	  [1, 1, "\x01\x02\x03\x80", 4], 'RGBA as it is');
is_deeply(read_tiff(tiff('II', 2, ["\x10\x80"])),
	  [1, 1, "\x10\x10\x10\x80", 4], 'gray and alpha');
is(read_tiff(tiff('MM', 3, ["\x01\x02\x03"], compression => 5)), undef, 'LZW: undef');
is_deeply(read_tiff(tiff('MM', 3, ["\x01\xff\x02\xff\x03\xff"], bits => 16)),
	  [1, 1, "\x01\x02\x03", 3], '16 bits, MM');
is_deeply(read_tiff(tiff('II', 4, ["\xff\x01\xff\x02\xff\x03\xff\x80"], bits => 16)),
	  [1, 1, "\x01\x02\x03\x80", 4], '16 bits, II');
is(read_tiff(tiff('MM', 3, ["\x01\x02\x03"], bits => 4)), undef, '4 bits: undef');

# a palette: the color map has 256 reds, greens and blues of 16 bits
my @map = ((0) x 768);
@map[1, 256 + 1, 512 + 1] = (0xffff, 0x8000, 0x0000);
@map[2, 256 + 2, 512 + 2] = (0x0000, 0x0000, 0xff00);
is_deeply(read_tiff(tiff('MM', 1, ["\x01\x02"], w => 2, photometric => 3, colormap => \@map)),
	  [2, 1, "\xff\x80\x00\x00\x00\xff", 3], 'palette');
is(read_tiff(tiff('MM', 1, ["\x01"], photometric => 3)), undef, 'palette without a map: undef');
is(read_tiff(tiff('MM', 4, ["\x01\x02\x03\x04"], photometric => 5)), undef, 'CMYK: undef');
is(read_tiff(tiff('MM', 4, ["\x01\x02\x03\x80"], extra => 1)), undef, 'associated alpha: undef');
is(read_tiff(tiff('MM', 3, ["\x01\x02\x03"], photometric => 1)), undef, 'gray of 3 samples: undef');
is(read_tiff(tiff('MM', 3, ["\x01\x02"])), undef, 'short data: undef');
is(read_tiff(Images::write_file("$dir/no.tiff", "not a TIFF\n")), undef, 'not a TIFF: undef');
is(read_tiff("$dir/missing.tiff"), undef, 'no file: undef');

# A real PNG of 3x2 pixels, all of one RGBA color
sub real_png {
    my($file, $px) = @_;
    my $chunk = sub { my($t, $d) = @_; pack('N', length $d) . $t . $d . pack('N', crc32($t . $d)) };
    Images::write_file($file, "\x89PNG\r\n\x1a\n"
		       . $chunk->(IHDR => pack('NNCCCCC', 3, 2, 8, 6, 0, 0, 0))
		       . $chunk->(IDAT => compress(("\0" . $px x 3) x 2))
		       . $chunk->(IEND => ''));
}

my $clear  = real_png("$dir/clear.png",  "\xff\x00\x00\x80");
my $opaque = real_png("$dir/opaque.png", "\xff\x00\x00\xff");
my $img = Text::ANSI::Image->new(method => 'kitty', term => '80x24:16x34', tty => "$dir/tty");

SKIP: {
    skip 'no sips', 7 unless -x $Text::ANSI::Image::SIPS;
    local $ENV{PATH} = '/nonexistent';
    is_deeply($img->pixels($clear), [3, 2, "\xff\x00\x00\x80" x 6, 4], 'sips: RGBA');
    is_deeply($img->pixels($opaque), [3, 2, "\xff\x00\x00" x 6, 3], 'sips: RGB');
    # not wider than MAX, made smaller by the converter itself
    my $small = $img->pixels($opaque, 2);
    is($small->[0], 2, q(sips: MAX));
    is(length $small->[2], 2 * $small->[1] * 3, q(sips: the data of MAX));
    # the alpha, which sips premultiplies when it resamples
    $small = $img->pixels($clear, 2);
    is_deeply([ @$small[0, 3] ], [ 2, 4 ], q(sips: MAX with alpha));
    like($small->[2], qr/\A(?:\xff\x00\x00[\x7f\x80])+\z/, q(sips: the alpha not premultiplied));
    is_deeply($img->pixels($opaque, 3), [3, 2, "\xff\x00\x00" x 6, 3], q(sips: not larger));
}

SKIP: {
    skip 'no magick', 6 unless Text::ANSI::Image::which('magick');
    no warnings 'once';
    local $Text::ANSI::Image::SIPS = '/nonexistent/sips';
    is_deeply($img->pixels($clear), [3, 2, "\xff\x00\x00\x80" x 6, 4], 'magick: RGBA');
    is_deeply($img->pixels($opaque), [3, 2, "\xff\x00\x00" x 6, 3], 'magick: RGB');
    my $small = $img->pixels($opaque, 2);
    is($small->[0], 2, q(magick: MAX));
    is(length $small->[2], 2 * $small->[1] * 3, q(magick: the data of MAX));
    # an image of frames, such as an animated GIF: the first of them
    my $anim = "$dir/anim.gif";
    system(Text::ANSI::Image::which('magick'), '-size', '4x2',
	   'xc:red', 'xc:lime', 'xc:blue', $anim) == 0 or die;
    is_deeply($img->pixels($anim), [4, 2, "\xff\x00\x00" x 8, 3], 'magick: the first frame');
    my $half = $img->pixels($anim, 2);
    is_deeply([ @$half[0, 1] ], [2, 1], 'magick: the first frame, made smaller');
}

{
    no warnings 'once';
    local $Text::ANSI::Image::SIPS = '/nonexistent/sips';
    local $ENV{PATH} = '/nonexistent';
    is($img->pixels($clear), undef, 'no converter: undef');
}

done_testing;
