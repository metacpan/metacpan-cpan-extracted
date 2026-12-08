#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Image::Pixels qw(decode_file encode encode_file metadata_file);

# What this module writes beside a picture's pixels, read by programs from
# outside. t/78-meta-write.t takes each file apart by a reader of its own,
# written from the papers. Here the readers are other people's: the common
# JPEG library's djpeg and rdjpgcom, ImageMagick, webpmux, gifsicle and
# pngcheck. Each is asked for the thing that was written, and must give it
# back, byte for byte where it gives bytes.
#
# And one file is held to a writer from outside: a JPEG with a profile and
# nothing else beside its pixels is the very file that cjpeg writes when it
# is handed the same pixels and the same profile.

my @homes = grep { -d } map { ("$_/jpeg-turbo/bin", "$_/giflib/bin") } '/opt/homebrew/opt', '/usr/local/opt';
local $ENV{PATH} = join ':', @homes, $ENV{PATH} // '';
for my $tool (qw(magick cjpeg djpeg rdjpgcom webpmux gifsicle pngcheck)) {
    my ($found) = grep { -x "$_/$tool" } split /:/, $ENV{PATH};
    plan skip_all => "$tool is not here to be asked" unless $found;
}
$ENV{LC_ALL} = 'C';

my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $kept = 't/data/meta';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub spew {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return $path;
}

# What a program prints, with no shell between and what it complains of
# thrown away. undef when it fails.
sub asked {
    my (@command) = @_;
    my $pid = open my $from, '-|';
    die "cannot fork: $!" unless defined $pid;
    if (!$pid) {
        open STDERR, '>', '/dev/null';
        exec { $command[0] } @command or exit 127;
    }
    binmode $from;
    my $said = do { local $/; <$from> };
    close $from;
    return $? ? undef : $said // '';
}

# What the corpus says: an Exif block, a profile and a packet that programs
# from outside have read already, when the corpus was made.
my $source  = metadata_file("$kept/jpeg-all.jpg");
my $long    = metadata_file("$kept/jpeg-icc-long.jpg")->{icc};
my $picture = decode_file("$kept/webp-plain.webp") or die 'the picture is not drawn';
delete $picture->{meta};
my %said = (%$source, text => [ { keyword => 'Comment', text => 'the first comment' }, { keyword => 'Comment', text => 'and a second' } ]);
is(join(' ', sort keys %$source), 'exif icc text xmp', 'there are an Exif block, a profile, a packet and a comment to write');

# ---- a JPEG ----------------------------------------------------------------------

{
    my $path = "$dir/said.jpg";
    encode_file($path, $picture, meta => \%said);
    asked('djpeg', '-icc', "$dir/back.icc", '-outfile', "$dir/back.ppm", $path);
    is(slurp("$dir/back.icc"), $said{icc}, 'djpeg reads the profile out of a JPEG written here');
    is(asked('rdjpgcom', '-raw', $path), "the first comment\nand a second\n", 'rdjpgcom reads its two comments, in their order');
    is(substr(asked('magick', $path, 'exif:-') // '', 6), $said{exif}, 'ImageMagick reads its Exif block');
    is(asked('magick', $path, 'xmp:-'), $said{xmp}, 'and its packet');
    is(asked('magick', 'identify', '-format', '%[EXIF:Make] %[EXIF:Orientation] %[EXIF:GPSLatitude]', $path), 'Imgpix 6 51/1,30/1,252/100', 'and what the block says');

    encode_file($path, $picture, meta => { icc => $long });
    unlink "$dir/back.icc";
    asked('djpeg', '-icc', "$dir/back.icc", '-outfile', "$dir/back.ppm", $path);
    is(slurp("$dir/back.icc"), $long, 'djpeg puts a profile of ' . length($long) . ' bytes together again from the two pieces it was cut into');

    # The same pixels and the same profile, written by cjpeg.
    my $ppm = "P6\n$picture->{width} $picture->{height}\n255\n" . join '', map { substr $picture->{rgba}, 4 * $_, 3 } 0 .. $picture->{width} * $picture->{height} - 1;
    spew("$dir/pixels.ppm", $ppm);
    spew("$dir/small.icc", $said{icc});
    spew("$dir/long.icc", $long);
    for my $profile ([ small => $said{icc} ], [ long => $long ]) {
        my ($name, $icc) = @$profile;
        for my $way ([ 'at the quality that is usual here', 85, [] ], [ 'at a quality of 40 with colour kept whole', 40, [ '-sample', '1x1' ] ]) {
            my ($what, $quality, $more) = @$way;
            asked('cjpeg', '-quality', $quality, @$more, '-icc', "$dir/$name.icc", '-outfile', "$dir/theirs.jpg", "$dir/pixels.ppm");
            is(encode($picture, format => 'jpeg', quality => $quality, (@$more ? (colour => 'full') : ()), meta => { icc => $icc }), slurp("$dir/theirs.jpg"),
                "a JPEG with the $name profile beside its pixels, $what, is byte for byte the file cjpeg -icc writes");
        }
    }
}

# ---- a PNG -----------------------------------------------------------------------

{
    my $path = "$dir/said.png";
    my %with = (%said, text => [ { keyword => 'Title', text => 'a gradient' }, { keyword => 'Author', text => "caf\xC3\xA9" }, { keyword => 'Comment', text => 'plain words' } ]);
    encode_file($path, $picture, meta => \%with);
    is(asked('pngcheck', '-q', $path), '', 'pngcheck finds no fault with a PNG written here that says all four');
    is(asked('magick', $path, 'icc:-'), $said{icc}, 'ImageMagick, which reads a PNG by the common PNG library, reads its profile');
    is(substr(asked('magick', $path, 'exif:-') // '', 6), $said{exif}, 'and its Exif block');
    is(asked('magick', $path, 'xmp:-'), $said{xmp}, 'and its packet');
    is(asked('magick', 'identify', '-format', '%[Title]|%[Author]|%[Comment]', $path), "a gradient|caf\xC3\xA9|plain words", 'and its text, the piece that is not ASCII as the UTF-8 it was written as');
    like(asked('pngcheck', '-v', $path) // '', qr/chunk iCCP.*chunk eXIf.*chunk iTXt.*keyword: XML:com\.adobe\.xmp.*chunk tEXt.*keyword: Title.*chunk iTXt.*keyword: Author.*chunk tEXt.*keyword: Comment.*chunk IDAT/s,
        'pngcheck names the chunks in the order they were written, each of the kind it should be');
}

# ---- a WebP ----------------------------------------------------------------------

{
    my $path = "$dir/said.webp";
    encode_file($path, $picture, meta => { %said, text => undef });
    for my $thing ([ icc => 'icc' ], [ exif => 'exif' ], [ xmp => 'xmp' ]) {
        my ($ours, $theirs) = @$thing;
        unlink "$dir/back";
        asked('webpmux', '-get', $theirs, $path, '-o', "$dir/back");
        is(-e "$dir/back" ? slurp("$dir/back") : undef, $said{$ours}, "webpmux reads the $ours out of a WebP written here");
    }
    like(asked('webpmux', '-info', $path) // '', qr/Features present: ICC profile EXIF metadata XMP metadata/, 'and says that all three are there');
    is(asked('magick', $path, '-depth', '8', 'rgba:-'), $picture->{rgba}, 'and ImageMagick, which reads a WebP by the WebP library, draws the picture that was written');
}

# ---- a GIF -----------------------------------------------------------------------

{
    my $path = "$dir/said.gif";
    encode_file($path, $picture, meta => { %said, exif => undef });
    my $told = asked('gifsicle', '--xinfo', $path) // '';
    like($told, qr/comment the first comment\n\s+comment and a second\n/, 'gifsicle reads the two comments of a GIF written here, in their order');
    like($told, qr/extension app 'XMP DataXMP' packetized/, 'and takes the packet for a packet');
    my $dump = join '', map { /^\s+[0-9a-f]{8}: ((?:[0-9a-f]{2,4} ?)+)/ ? $1 =~ s/ //gr : () } split /\n/, ($told =~ /XMP DataXMP' packetized\n(.*?)(?=\n\s+extension|\n\s+\+|\z)/s)[0] // '';
    is(index(pack('H*', $dump), $said{xmp} . "\x01\xFF\xFE"), 0, 'which is the packet that was written, and then the bytes that follow one');
    is(asked('magick', $path, 'icc:-'), $said{icc}, 'ImageMagick reads its profile');
}

done_testing;
