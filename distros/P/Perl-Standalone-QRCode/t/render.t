use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Compress::Raw::Zlib qw(crc32 Z_STREAM_END);
use Test::More;
use Perl::Standalone::QRCode;

# A small asymmetric pattern lets us check individual pixels and all four
# terminal glyphs independently of the encoder and decoder.
my $qr = bless {
    size   => 3,
    bitmap => pack('b*', '101' . '110' . '001'),
}, 'Perl::Standalone::QRCode';

my $pbm = $qr->pbm(scale => 1, margin => 0);
is $pbm, "P4\n3 3\n\xa0\xc0\x20", 'PBM pads rows separately, most significant bit first';
is $qr->pbm(scale => 2, margin => 1),
    "P4\n10 10\n" . pack('n*', 0, 0, 0x3300, 0x3300, 0x3c00, 0x3c00, 0x0300, 0x0300, 0, 0),
    'PBM scales modules and margins';

my $png = $qr->png(scale => 2, margin => 1);
ok !utf8::is_utf8($png), 'PNG is a byte string';
is substr($png, 0, 8, ''), "\x89PNG\r\n\x1a\n", 'PNG signature';
my %chunks;
while (length $png) {
    my ($len, $type) = unpack 'Na4', substr($png, 0, 8, '');
    my $data = substr($png, 0, $len, '');
    is unpack('N', substr($png, 0, 4, '')), crc32($type . $data), "$type CRC";
    $chunks{$type} .= $data;
}
is $chunks{IHDR}, pack('NNCCCCC', 10, 10, 1, 0, 0, 0, 0), '1-bit grayscale PNG';
is $chunks{IEND}, '', 'empty end chunk';
my $stream = Compress::Raw::Zlib::Inflate->new;
my $raw = '';
ok $stream->inflate($chunks{IDAT}, $raw) == Z_STREAM_END, 'valid compressed image data';
is $raw, join('', map { pack('Cn', 0, $_) x 2 } 0xffc0, 0xccc0, 0xc3c0, 0xfcc0, 0xffc0),
    'PNG uses white bits for the background and unfiltered scanlines';

my $svg = $qr->svg;
like $svg, qr{width="88" height="88" viewBox="0 0 11 11"}, 'SVG defaults to scale 8 and margin 4';
like $svg, qr{d="M4 4h1v1H4zM6 4h1v1H6zM4 5h2v1H4zM6 6h1v1H6z"}, 'SVG draws horizontal runs';
like $qr->svg(scale => 3, margin => 0), qr{width="9" height="9" viewBox="0 0 3 3"}, 'custom SVG size';

my ($full, $top, $bottom) = ("\x{2588}", "\x{2580}", "\x{2584}");
is $qr->terminal(margin => 0), "$full$bottom$top\n  $top\n", 'terminal pads the last half-row';
is $qr->terminal(margin => 0, invert => 1), " $top$bottom\n$full$full$bottom\n", 'inverted terminal';
is $qr->terminal(margin => 1), " $bottom $bottom \n $top$top$bottom \n     \n", 'odd terminal margin';
is $qr->terminal, $qr->terminal(margin => 4), 'terminal defaults to margin 4';

for my $method (qw(png pbm svg)) {
    is $qr->$method(), $qr->$method(scale => 8, margin => 4), "$method defaults";
}
for my $case (
    [png => scale => 0],
    [pbm => scale => 1.5],
    [svg => scale => undef],
    [terminal => scale => 2],
    [terminal => invert => 2],
    [png => margin => -1],
    [pbm => margin => 10_000],
    [png => scale => 4_000],
    [svg => 'margin'],
    [png => foo => 1],
) {
    my ($method, @args) = @$case;
    ok !eval { $qr->$method(@args); 1 }, "$method rejected invalid $args[0]";
}

done_testing;
