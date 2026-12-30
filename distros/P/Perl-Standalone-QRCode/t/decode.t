use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Test::More;
use Compress::Raw::Zlib ();
use File::Temp ();
use Perl::Standalone::QRCode;
use lib 't/lib';
use QRCodeTest ();

QRCodeTest::require_target();

my $class = 'Perl::Standalone::QRCode';
my $payload = "perl\x00QR\xff";

my sub slurp ($path) {
    open my $fh, '<:raw', $path or die "open $path: $!";
    local $/;
    return scalar <$fh>;
}

# These fixtures use a different encoder. See t/data/README.md.
for my $name (qw(palette.png rgba.png rotated.jpg)) {
    my $path = "t/data/$name";
    my $bytes = slurp($path);
    is $class->decode($bytes), $payload, "decode $name";
    is $class->decode_file($path), $payload, "decode_file $name";
    is $class->decode(substr($bytes, 0, 12)), undef, "truncated $name";
}

is $class->decode_file('t/data/blank.png'), undef, 'valid PNG without a code';
is $class->decode('t/data/rgba.png'), undef, 'decode takes bytes, not a path';
is $class->decode(''), undef, 'empty image';
eval { $class->decode_file('t/data/missing.png') };
ok $@, 'opening a missing file throws';

# Use a rectangular canvas to exercise the row stride and dimension order.
my @rows = split /\r?\n/, slurp('t/data/modules.txt');
my $white = "\xff" x 24;
my $width = 2 * length($white) + 4 * length($rows[0]);
my $border = "\xff" x ($width * 16);
my $gray = $border;
my $mirror = $border;
for my $row (@rows) {
    $row =~ tr/.#/\xff\x00/;
    $row =~ s/(.)/$1 x 4/ge;
    $row = $white . $row . $white;
    $gray .= $row x 4;
    $mirror .= (reverse $row) x 4;
}
$gray .= $border;
$mirror .= $border;
my %size = (width => $width, height => length($gray) / $width);

is $class->decode_gray($gray, %size), $payload, 'grayscale pixels';
is $class->decode_gray($mirror, %size), $payload, 'mirrored grayscale pixels';
is $class->decode_gray(substr($gray, 1), %size), undef, 'short pixel buffer';
is $class->decode_gray($gray . "\0", %size), undef, 'long pixel buffer';
is $class->decode_gray("\xff" x length($gray), %size), undef, 'blank pixels';

# Add an ancillary chunk to exercise multiple reads from the file.
my $png = slurp('t/data/rgba.png');
my $text = "tEXtComment\0" . ('a' x 70_000);
substr($png, 33, 0) = pack('N', length($text) - 4) . $text
    . pack('N', Compress::Raw::Zlib::crc32($text));
my $file = File::Temp->new;
binmode $file;
print {$file} $png or die $!;
close $file or die $!;
is $class->decode_file($file->filename), $payload, 'PNG spanning multiple reads';

done_testing;
