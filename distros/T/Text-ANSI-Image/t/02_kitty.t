use strict;
use warnings;
use utf8;
use Test::More 0.98;
use File::Temp qw(tempdir);
use MIME::Base64 qw(encode_base64 decode_base64);
use Compress::Zlib ();
use File::Spec;

use lib 't/lib';
use Images;

use Text::ANSI::Image;

my $dir = tempdir(CLEANUP => 1);
my $tty = "$dir/tty";
sub sent { open my $fh, '<:raw', $tty or return ''; local $/; <$fh> }

my $PH = "\x{10EEEE}";
# the first of the combining characters for row and column numbers
my @D = map { chr hex } qw(0305 030D 030E 0310 0312);

sub kitty { Text::ANSI::Image->new(method => 'kitty', term => '80x24:16x34', tty => $tty, @_) }

my $a = png("$dir/a.png", 64, 68);	# 4 cells wide, 2 rows high

# the rows: placeholders with the row and the column, in the color of the id
{
    unlink $tty;
    my $img = kitty();
    my @rows = $img->rows($a);
    is(scalar @rows, 2, 'two rows');
    my($color) = $rows[0] =~ /^(\e\[38;2;\d+;\d+;\d+m)/;
    ok($color, 'a row has the id of the image as its color');
    for my $r (0, 1) {
	unlike($rows[$r], qr/\n/, "row $r: no newline");
	(my $cells = $rows[$r]) =~ s/\e\[[0-9;]*m//g;
	is($cells, join('', map { $PH . $D[$r] . $D[$_] } 0 .. 3), "row $r: 4 cells with row and column");
    }
    is(sent(), '', 'nothing is sent before flush');
    $img->flush;
    my($r, $g, $b) = $color =~ /(\d+);(\d+);(\d+)m/;
    my $id = ($r << 16) | ($g << 8) | $b;
    my $data = do { open my $fh, '<:raw', $a or die; local $/; encode_base64(<$fh>, '') };
    is(sent(), "\e_Ga=T,U=1,i=$id,f=100,q=2,c=4,r=2,m=0;$data\e\\", 'flush: the image with its id and size');
    $img->flush;
    is(length sent(), length("\e_Ga=T,U=1,i=$id,f=100,q=2,c=4,r=2,m=0;$data\e\\"), 'flush: once');

    my @again = $img->rows($a);
    isnt(($again[0] =~ /^(\e\[[0-9;]*m)/)[0], $color, 'another image has another id');
}

# osc: each row tells the id, the size and the file by a private OSC,
# for a program that draws the image itself, as ansi2pdf
{
    my @rows = kitty()->rows($a);
    unlike($rows[0], qr/\e\]/, 'no OSC by default');
    @rows = kitty(osc => 1)->rows($a);
    my($r, $g, $b) = $rows[0] =~ /\e\[38;2;(\d+);(\d+);(\d+)m/;
    my $id = ($r << 16) | ($g << 8) | $b;
    my $osc = "\e]7771;i=$id,c=4,r=2;" . File::Spec->rel2abs($a) . "\e\\";
    is(substr($rows[$_], 0, length $osc), $osc, "osc: row $_ begins with it") for 0, 1;
    png("$dir/a\eb.png", 64, 68);
    @rows = kitty(osc => 1)->rows("$dir/a\eb.png");
    is(scalar @rows, 2, 'a file name with a control character: rows');
    unlike($rows[0], qr/\e\]/, 'a file name with a control character: no OSC');
}

# the data is sent in chunks of 4096 bytes
{
    unlink $tty;
    my $big = png("$dir/big.png", 64, 68);
    open my $fh, '>>:raw', $big or die;
    print $fh "\0" x 8000;	# 10700 bytes of base64
    close $fh;
    my $img = kitty();
    $img->rows($big);
    $img->flush;
    my @apc = sent() =~ /\e_G([^;]*);/g;
    is(scalar @apc, 3, 'three chunks');
    like($apc[0], qr/^a=T,.*m=1$/, 'the first has the keys and more');
    is($apc[1], 'q=2,m=1', 'the second has more');
    is($apc[2], 'q=2,m=0', 'the last has no more');
}

# what is not shown
{
    unlink $tty;
    my $img = kitty();
    Images::write_file("$dir/fake.png", "not an image\n");
    is_deeply([ $img->rows("$dir/fake.png") ], [], 'not an image: no rows');
    is_deeply([ $img->rows("$dir/missing.png") ], [], 'no file: no rows');
    is_deeply([ $img->rows($a, types => ['jpeg']) ], [], 'a type not in types: no rows');
    is_deeply([ kitty(types => ['gif'])->rows($a) ], [], 'types given to new');
    is(scalar(() = kitty(types => ['gif'])->rows($a, types => ['png'])), 2, 'types given to rows take over');
    $img->flush;
    is(sent(), '', 'nothing sent for them');
}

# the size: width and rows, and the limit of the combining characters
{
    my $img = kitty(term => '400x400:16x34');
    png("$dir/wide.png", 16 * 400, 34);
    my @rows = $img->rows("$dir/wide.png");
    (my $cells = $rows[0]) =~ s/\e\[[0-9;]*m//g;
    is(length($cells) / 3, 297, 'no more columns than the combining characters');
    is(scalar(() = kitty()->rows($a, rows => 1)), 1, 'rows: one row');
}

# resend: the sequences which send them again by the path of the file
# (t=f), or of the PNG made from it, a temporary file kept for the
# terminal to read and remove (t=t), appended to the file of resend,
# besides the data sent to the tty; a stub of sips makes it here
my $resend = "$dir/resend";
sub resent { open my $fh, '<:raw', $resend or return ''; local $/; <$fh> }
{
    unlink $tty, $resend;
    my $img = kitty(resend => $resend);
    my @rows = $img->rows($a);
    my($r, $g, $b) = $rows[0] =~ /^\e\[38;2;(\d+);(\d+);(\d+)m/;
    my $id = ($r << 16) | ($g << 8) | $b;
    $img->flush;
    my $path = encode_base64(File::Spec->rel2abs($a), '');
    is(resent(), "\e_Ga=T,U=1,i=$id,f=100,t=f,q=2,c=4,r=2;$path\e\\", 'resend: the path of the file');
    like(sent(), qr/^\e_Ga=T,U=1,i=$id,f=100,q=2,c=4,r=2,m=0;/, 'resend: the data is sent to the tty as well');

    my $sips = "$dir/sips";
    open my $fh, '>', $sips or die;
    print $fh "#!/bin/sh\nwhile [ \$# -gt 1 ]; do shift; done\ncp '$a' \"\$1\"\n";
    close $fh;
    chmod 0755, $sips;
    no warnings 'once';
    local $Text::ANSI::Image::SIPS = $sips;
    unlink $tty, $resend;
    $img = kitty(resend => $resend);
    @rows = $img->rows(gif("$dir/c.gif", 64, 68));
    is(scalar @rows, 2, 'resend: the rows of a GIF');
    $img->flush;
    undef $img;
    my($t, $tmp) = resent() =~ /,t=(\w),.*;(\S+?)\e\\/;
    is($t, 't', 'resend: a temporary file for the PNG made');
    $tmp = MIME::Base64::decode_base64($tmp);
    ok(-s $tmp, 'resend: it is kept for the terminal');
    # kitty removes it, and iTerm2 reads it at all, only when its
    # path has this in it
    like($tmp, qr/tty-graphics-protocol/, 'resend: the name of the temporary file');
    unlink $tmp;
}

# without sips and ImageMagick, a large PNG is sent as it is, and a
# GIF, which must be made PNG, is not shown
{
    no warnings 'once';
    local $Text::ANSI::Image::SIPS = '/nonexistent/sips';
    local $ENV{PATH} = '/nonexistent';
    my $img = kitty();
    png("$dir/large.png", 4000, 2000);
    is($img->png("$dir/large.png", 4000, 'png', 1600), "$dir/large.png", 'no converter: a large PNG as it is');
    is($img->png(gif("$dir/b.gif", 64, 68), 64, 'gif', 1600), undef, 'no converter: no GIF');
    is_deeply([ $img->rows("$dir/b.gif") ], [], 'no converter: no rows for a GIF');
}

# inline: the APC which sends the image is put in the rows, so that
# it is sent again whenever they are shown; flush sends nothing
my $id_of = sub { my($r, $g, $b) = $_[0] =~ /\e\[38;2;(\d+);(\d+);(\d+)m/; ($r << 16) | ($g << 8) | $b };
my $apcs = sub { [ $_[0] =~ /\G\e_G([^;]*);([^\e]*)\e\\/gc ] };
{
    # file: the path of the PNG in the first row
    unlink $tty;
    my $img = kitty(inline => 'file');
    my @rows = $img->rows($a);
    is(scalar @rows, 2, 'file: two rows');
    my $id = $id_of->($rows[0]);
    my $path = encode_base64(File::Spec->rel2abs($a), '');
    my $apc = "\e_Ga=T,U=1,i=$id,f=100,t=f,q=2,c=4,r=2;$path\e\\";
    is(substr($rows[0], 0, length $apc), $apc, 'file: the first row begins with it');
    unlike($rows[1], qr/\e_G/, 'file: not in the second row');
    (my $cells = substr $rows[0], length $apc) =~ s/\e\[[0-9;]*m//g;
    is($cells, join('', map { $PH . $D[0] . $D[$_] } 0 .. 3), 'file: the cells follow');
    $img->flush;
    is(sent(), '', 'file: flush sends nothing');

    # data: the PNG itself, in chunks
    my $big = png("$dir/inline-big.png", 64, 68);
    open my $fh, '>>:raw', $big or die;
    print $fh "\0" x 8000;
    close $fh;
    $img = kitty(inline => 'data');
    @rows = $img->rows($big);
    $id = $id_of->($rows[0]);
    my @apc = @{ $apcs->($rows[0]) };
    is(scalar @apc, 6, 'data: three chunks in the first row');
    is($apc[0], "a=T,U=1,i=$id,f=100,q=2,c=4,r=2,m=1", 'data: the keys in the first');
    is_deeply([ @apc[2, 4] ], [ 'q=2,m=1', 'q=2,m=0' ], 'data: the rest');
    my $data = do { open my $fh, '<:raw', $big or die; local $/; <$fh> };
    is(decode_base64(join '', @apc[1, 3, 5]), $data, 'data: the file');
    unlike($rows[1], qr/\e_G/, 'data: not in the second row');
    $img->flush;
    is(sent(), '', 'data: flush sends nothing');

    # data: made no wider than the pixels of its cells, as all of it is
    # sent again whenever it is shown; a stub of sips tells the width
    {
	my $args = "$dir/sips-args";
	my $stub = "$dir/sips-width";
	open my $fh, '>', $stub or die;
	print $fh "#!/bin/sh\necho \"\$@\" > '$args'\nwhile [ \$# -gt 1 ]; do shift; done\ncp '$a' \"\$1\"\n";
	close $fh;
	chmod 0755, $stub;
	no warnings 'once';
	local $Text::ANSI::Image::SIPS = $stub;
	my $wide = png("$dir/inline-wide.png", 256, 68);
	for ([ data => 64 ], [ undef, 128 ]) {
	    my($inline, $max) = @$_;
	    unlink $args;
	    kitty(inline => $inline, width => 4)->rows($wide);
	    my $got = do { open my $fh, '<', $args or die; local $/; <$fh> };
	    like($got, qr/--resampleWidth $max /, 'resolution: ' . ($inline // 'default'));
	}
    }

    # file: a GIF, which is made PNG in a temporary file, as data
    my $sips = "$dir/sips-inline";
    open $fh, '>', $sips or die;
    print $fh "#!/bin/sh\nwhile [ \$# -gt 1 ]; do shift; done\ncp '$a' \"\$1\"\n";
    close $fh;
    chmod 0755, $sips;
    {
	no warnings 'once';
	local $Text::ANSI::Image::SIPS = $sips;
	@rows = kitty(inline => 'file')->rows(gif("$dir/inline.gif", 64, 68));
	like($rows[0], qr/\A\e_Ga=T,U=1,i=\d+,f=100,q=2,c=4,r=2,m=0;/, 'file: a GIF as data');
	# with cache, the PNG is kept in it and sent by its path
	my $cache = "$dir/cache-file";
	mkdir $cache or die;
	my $gif = gif("$dir/inline2.gif", 64, 68);
	@rows = kitty(inline => 'file', cache => $cache)->rows($gif);
	my($path) = $rows[0] =~ /\A\e_Ga=T,U=1,i=\d+,f=100,t=f,q=2,c=4,r=2;([^\e]*)\e\\/;
	ok(defined $path, 'file, cache: a GIF by the path');
	$path = decode_base64($path // '');
	like($path, qr/\A\Q$cache\E\/[^\/]+\.png\z/, 'file, cache: the PNG in the cache');
	ok(-s $path, 'file, cache: the PNG is there');
	local $Text::ANSI::Image::SIPS = '/nonexistent/sips';
	local $ENV{PATH} = '/nonexistent';
	my @again = kitty(inline => 'file', cache => $cache)->rows($gif);
	is($again[0] =~ /;([^\e]*)\e\\/ ? decode_base64($1) : '', $path, 'file, cache: the same PNG again, without a converter');
    }

    # rows: each row has its own image, a slice of the pixels; the
    # slices have the shape of a row of cells (16x34 here), so that the
    # terminal fills the cells with them, the image padded with
    # transparent pixels to the right and the bottom for it
    no warnings qw(redefine once);
    my $pix;
    local *Text::ANSI::Image::pixels = sub { $pix };
    my $rgb = sub { my($w, $h) = @_; join '', map { pack 'C3', $_ % 251, ($_ * 7) % 253, ($_ * 13) % 255 } 0 .. $w * $h - 1 };
    my $rgba = sub { join '', map { $_ . "\xff" } unpack '(a3)*', shift };
    my $clear = sub { "\0" x (4 * shift) };
    my $slices = sub {
	my @rows = kitty(inline => 'rows')->rows($a);
	map {
	    my @apc = @{ $apcs->($_) };
	    (my $cells = $_) =~ s/\e_G[^\e]*\e\\//g;
	    $cells =~ s/\e\[[0-9;]*m//g;
	    { id => $id_of->($_), keys => $apc[0], cells => $cells,
	      data => Compress::Zlib::uncompress(decode_base64(join '', @apc[grep { $_ % 2 } 1 .. $#apc])) };
	} @rows;
    };

    # 64x68 pixels in 4x2 cells: two slices of 64x34
    my $px = $rgb->(64, 68);
    $pix = [64, 68, $px, 3];
    my @s = $slices->();
    is(scalar @s, 2, 'rows: two rows');
    for my $r (0, 1) {
	like($s[$r]{keys}, qr/\Aa=T,U=1,i=$s[$r]{id},f=24,o=z,s=64,v=34,q=2,c=4,r=1,m=[01]\z/, "rows: row $r keys");
	is($s[$r]{data}, substr($px, $r * 64 * 34 * 3, 64 * 34 * 3), "rows: row $r pixels");
	is($s[$r]{cells}, join('', map { $PH . $D[0] . $D[$_] } 0 .. 3), "rows: row $r cells are row 0 of its image");
    }
    isnt($s[0]{id}, $s[1]{id}, 'rows: another id for each row');

    # 64x60: the last slice is padded at the bottom
    $px = $rgb->(64, 60);
    $pix = [64, 60, $px, 3];
    @s = $slices->();
    like($s[0]{keys}, qr/,f=24,o=z,s=64,v=34,/, 'rows: short: the first slice');
    like($s[1]{keys}, qr/,f=32,o=z,s=64,v=34,/, 'rows: short: the last slice, of the same shape');
    is($s[1]{data}, $rgba->(substr $px, 64 * 34 * 3) . $clear->(64 * 8), 'rows: short: padded at the bottom');

    # 32x68: padded to the right
    $px = $rgb->(32, 68);
    $pix = [32, 68, $px, 3];
    @s = $slices->();
    like($s[0]{keys}, qr/,f=32,o=z,s=64,v=34,/, 'rows: narrow: the shape of the cells');
    is($s[0]{data}, join('', map { $rgba->(substr $px, $_ * 32 * 3, 32 * 3) . $clear->(32) } 0 .. 33), 'rows: narrow: padded to the right');

    # fewer pixels than rows
    $pix = [1, 1, "\1\2\3\4", 4];
    @s = $slices->();
    like($s[$_]{keys}, qr/,f=32,o=z,s=2,v=1,/, "rows: fewer pixels than rows, row $_") for 0, 1;
    is($s[0]{data}, "\1\2\3\4" . $clear->(1), 'rows: fewer pixels: the pixel');
    is($s[1]{data}, $clear->(2), 'rows: fewer pixels: nothing below');

    # rows with cache: each slice is a PNG in it, and the row has its
    # path; the files are named by the image and the cells, and used
    # again
    my $png_of = sub {
	my $data = Text::ANSI::Image::slurp(shift) // return {};
	my($w, $h, $depth, $type) = unpack 'NNCC', substr $data, 16, 10;
	my $idat = '';
	while ($data =~ /\G.*?(....)IDAT/gs) {
	    my $len = unpack 'N', $1;
	    $idat .= substr $data, pos($data), $len;
	}
	my $ch = $type == 6 ? 4 : 3;
	my $raw = Compress::Zlib::uncompress($idat);
	{ w => $w, h => $h, depth => $depth, ch => $ch,
	  filters => join('', map { substr $raw, $_ * ($w * $ch + 1), 1 } 0 .. $h - 1),
	  data => join('', map { substr $raw, $_ * ($w * $ch + 1) + 1, $w * $ch } 0 .. $h - 1) };
    };
    my $n = 0;
    my $files = sub {
	my $cache = shift // do { my $d = "$dir/cache" . ++$n; mkdir $d or die; $d };
	map {
	    my($keys, $path) = /\A\e_G([^;]*);([^\e]*)\e\\/ or return ();
	    unlike(substr($_, length "\e_G$keys;$path\e\\"), qr/\e_G/, 'rows, cache: one APC in a row');
	    { id => $id_of->($_), keys => $keys, path => decode_base64($path), cache => $cache };
	} kitty(inline => 'rows', cache => $cache)->rows($a);
    };
    $px = $rgb->(64, 68);
    $pix = [64, 68, $px, 3];
    my @f = $files->();
    my $cache = $f[0]{cache};
    is(scalar @f, 2, 'rows, cache: two rows');
    for my $r (0, 1) {
	is($f[$r]{keys}, "a=T,U=1,i=$f[$r]{id},f=100,t=f,q=2,c=4,r=1", "rows, cache: row $r keys");
	like($f[$r]{path}, qr/\A\Q$cache\E\/[^\/]+\.png\z/, "rows, cache: row $r file in the cache");
	my $p = $png_of->($f[$r]{path});
	is_deeply([ @$p{qw(w h depth ch filters)} ], [ 64, 34, 8, 3, "\0" x 34 ], "rows, cache: row $r PNG of RGB");
	is($p->{data}, substr($px, $r * 64 * 34 * 3, 64 * 34 * 3), "rows, cache: row $r pixels");
    }
    isnt($f[0]{path}, $f[1]{path}, 'rows, cache: a file for each row');
    # again: the files in the cache, without the pixels
    $pix = undef;
    my @again = $files->($cache);
    is_deeply([ map { $_->{path} } @again ], [ map { $_->{path} } @f ], 'rows, cache: the same files again, without the pixels');
    # another time of the file: made again
    $pix = [64, 68, $px, 3];
    utime time, time + 10, $a;
    my @new = $files->($cache);
    isnt($new[0]{path}, $f[0]{path}, 'rows, cache: another file when the image changes');
    # a short image, padded at the bottom
    $px = $rgb->(64, 60);
    $pix = [64, 60, $px, 3];
    @f = $files->();
    my $p = $png_of->($f[1]{path});
    is_deeply([ @$p{qw(w h ch)} ], [ 64, 34, 4 ], 'rows, cache: short: PNG of RGBA');
    is($p->{data}, $rgba->(substr $px, 64 * 34 * 3) . $clear->(64 * 8), 'rows, cache: short: padded at the bottom');
    ok(!eval { kitty(inline => 'rows', cache => "$dir/none"); 1 }, 'cache: one which is not there dies');

    $pix = undef;
    is_deeply([ kitty(inline => 'rows')->rows($a) ], [], 'rows: no pixels, no rows');

    ok(!eval { kitty(inline => 'other'); 1 }, 'inline: an unknown one dies');
}

# the temporary files of png are let go when the images are in the
# rows, as by flush when they are not
{
    my $sips = "$dir/sips-temp";
    open my $fh, '>', $sips or die;
    print $fh "#!/bin/sh\nwhile [ \$# -gt 1 ]; do shift; done\ncp '$a' \"\$1\"\n";
    close $fh;
    chmod 0755, $sips;
    no warnings 'once';
    local $Text::ANSI::Image::SIPS = $sips;
    for my $inline (undef, 'data') {
	my $img = kitty(inline => $inline);
	$img->rows(gif("$dir/temp.gif", 64, 68));
	$img->flush;
	is(scalar @{$img->{_temp} // []}, 0, 'temporary files let go: ' . ($inline // 'default'));
    }
}

# the id of an image in the default way has 16 bits of the process,
# so that another process is not likely to take it
{
    my @rows = kitty()->rows($a);
    is(($id_of->($rows[0]) >> 8) & 0xffff, ($$ & 0xffff) | 0x100, 'id: of the process');
}

# the terminals which support it
{
    my $K = 'Text::ANSI::Image::kitty';
    local %ENV = %ENV;
    delete @ENV{qw(TERM_PROGRAM TERM_PROGRAM_VERSION)};
    $ENV{TERM} = 'xterm-256color';
    ok(!$K->supported, 'not in a usual terminal');
    $ENV{TERM} = 'xterm-kitty';
    ok($K->supported, 'kitty');
    $ENV{TERM} = 'xterm-256color';
    $ENV{TERM_PROGRAM} = 'ghostty';
    ok($K->supported, 'Ghostty');
    $ENV{TERM_PROGRAM} = 'iTerm.app';
    for ([ '3.7.3', 1 ], [ '3.7.9', 1 ], [ '3.10.0', 1 ], [ '3.6.0beta2', 0 ], [ '3.7.2', 0 ], [ '', 0 ]) {
	$ENV{TERM_PROGRAM_VERSION} = $_->[0];
	is(!!$K->supported, !!$_->[1], "iTerm2 '$_->[0]'");
    }
    $ENV{TERM_PROGRAM} = 'Apple_Terminal';
    ok(!$K->supported, 'Terminal.app');
}

# a path of characters which are not ASCII, as a decoded string: sent,
# and named in cache, as its bytes of UTF-8
{
    my $jp = png("$dir/画像.png", 64, 68);
    my @warn;
    local $SIG{__WARN__} = sub { push @warn, @_ };
    my @rows = eval { kitty(inline => 'file')->rows($jp) };
    my($b64) = ($rows[0] // '') =~ /,t=f,[^;]*;([^\e]*)/;
    my $bytes = File::Spec->rel2abs($jp);
    utf8::encode($bytes);
    is(decode_base64($b64 // ''), $bytes, 'non-ASCII path: file');
    my $cache = "$dir/cache-jp";
    mkdir $cache;
    no warnings 'redefine';
    local *Text::ANSI::Image::pixels = sub { [ 64, 68, "\0" x (64 * 68 * 3), 3 ] };
    @rows = eval { kitty(inline => 'rows', cache => $cache)->rows($jp) };
    is(scalar(@rows), 2, 'non-ASCII path: rows with cache');
    is_deeply(\@warn, [], 'non-ASCII path: no warning');
}

# a cache which can not be written: no file, and no death
ok(!eval { Text::ANSI::Image::kitty::write_file("$dir/no/such/dir/x.png", "x") } && !$@,
   'write_file: false in a directory which is not there');

# rows: the data itself when the cache can not be written
{
    no warnings 'redefine';
    local *Text::ANSI::Image::pixels = sub { [ 64, 68, "\0" x (64 * 68 * 3), 3 ] };
    my $ro = "$dir/cache-ro";
    mkdir $ro; chmod 0555, $ro;
    my @rows = kitty(inline => 'rows', cache => $ro)->rows(png("$dir/ro.png", 64, 68));
    chmod 0755, $ro;
    is(scalar(@rows), 2, 'rows: a cache not written');
    like($rows[0] // '', qr/,o=z,/, 'rows: the data when not in cache');
}

# tmux: the sequences in the passthrough sequence of tmux, their ESCs
# doubled, and the rows as they are
{
    my $plain = sub {
	my $s = shift;
	$s =~ s{\ePtmux;((?:[^\e]++|\e\e)*)\e\\}{ $1 =~ s/\e\e/\e/gr }ger;
    };
    my $count = sub { scalar(() = $_[0] =~ /$_[1]/g) };
    for my $opt ([], [ inline => 'data' ], [ inline => 'file' ]) {
	my $name = "tmux: @$opt";
	unlink $tty;
	my $img = kitty(tmux => 1, @$opt);
	my @rows = $img->rows($a);
	$img->flush;
	my $s = join('', @rows) . sent();
	my $apc = $count->($s, qr/_G/);
	cmp_ok($apc, '>', 0, "$name: the image is sent");
	is($count->($s, qr/\ePtmux;(?:\e\e_G[^\e]*\e\e\\)+\e\\/), 1, "$name: the sequences passed by tmux in one");
	is($count->($plain->($s), qr/\e_G[^\e]*\e\\/), $apc, "$name: the sequence itself in it");
	is($count->(join('', @rows), qr/$PH/), 8, "$name: the cells");
    }
    unlink $tty;
    # tmux drops a sequence of more than 1 MB
    my $big = join '', map { "\e_Gm=1;" . 'A' x 4096 . "\e\\" } 1 .. 300;
    my @dcs = kitty(tmux => 1)->pass("x${big}y") =~ /(\ePtmux;(?:[^\e]++|\e\e)*\e\\)/g;
    ok(@dcs == 3 && !(grep { length > 510_000 } @dcs), 'tmux: long ones in some sequences');
    ok($plain->(kitty(tmux => 1)->pass("x${big}y")) eq "x${big}y", 'tmux: nothing lost');
    my $img = kitty(tmux => 'file');
    my @rows = $img->rows($a);
    unlike($rows[0], qr/_G/, 'tmux => file: not in the rows');
    $img->flush;
    my($path) = $plain->(sent()) =~ /\A\e_Ga=T,U=1,i=\d+,f=100,t=f,q=2,c=4,r=2;([^\e]+)\e\\\z/;
    is(decode_base64($path // ''), File::Spec->rel2abs($a), 'tmux => file: flush sends the path');
}

done_testing;
