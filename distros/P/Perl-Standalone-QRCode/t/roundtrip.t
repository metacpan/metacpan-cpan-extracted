use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Test::More;
use Perl::Standalone::QRCode;
use lib 't/lib';
use QRCodeTest ();

my $class = 'Perl::Standalone::QRCode';
my $target = QRCodeTest::require_target();
my $qr = $class->new('https://github.com/skaji');
is $qr->size, 25, 'smallest version for a 24-byte URL at level M';
is length($qr->bitmap), 79, 'one continuous packed bit string';
is substr(unpack('b*', $qr->bitmap), 0, 8), '11111110', 'top left finder pattern';
is $qr->bitmap, $class->new('https://github.com/skaji', ecc => 'M')->bitmap, 'defaults to M';
ok exists $INC{"Perl/Standalone/QRCode/Encoder/$target.pm"}, 'loaded the matching encoder';
ok !exists $INC{"Perl/Standalone/QRCode/Decoder/$target.pm"}, 'decoder still unloaded';
is $class->decode($qr->png), 'https://github.com/skaji', 'URL';
ok exists $INC{"Perl/Standalone/QRCode/Decoder/$target.pm"}, 'loaded the matching decoder';

for my $bytes ('', '0', "\0\xff\x80\0", pack('C*', 0 .. 255), pack('C*', 255, 0) x 500) {
    my $image = $class->new($bytes)->png(scale => 5);
    my $decoded = $class->decode($image);
    is $decoded, $bytes, 'round trip of ' . length($bytes) . ' bytes';
    ok !utf8::is_utf8($decoded), 'returns bytes';
}

my %max = (L => 2953, M => 2331, Q => 1663, H => 1273);
for my $level (sort keys %max) {
    my $bytes = pack 'C*', map { ($_ * 173) % 256 } 1 .. $max{$level};
    my $code = $class->new($bytes, ecc => $level);
    is $code->size, 177, "version 40 at level $level";
    is $class->decode($code->png(scale => 4)), $bytes, "maximum payload at level $level";
    eval { $class->new($bytes . 'x', ecc => $level) };
    like $@, qr/too long/, "reject one extra byte at level $level";
}

for my $case ([undef], [[]], ["\x{2603}"], ['x', ecc => 'A'], ['x', ecc => ''],
              ['x', ecc => undef], ['x', 'ecc'], ['x', typo => 1]) {
    ok !eval { $class->new(@$case); 1 }, 'invalid constructor arguments throw';
}

for my $width (0, -1, 1.1, 8193, 4294967297) {
    is $class->decode_gray("\x00", width => $width, height => 1), undef, "reject width $width";
}

done_testing;
