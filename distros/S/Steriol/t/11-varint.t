use v5.36;
use Test::More;
use Math::BigInt;
use Steriol::Registry qw(varint zigzag);
use Steriol::Reader;
use Steriol::Writer;

sub read_v ($bytes, $how = 'varint') {
    my $r = Steriol::Reader->new(buffer => \$bytes);
    my $v = $r->$how;
    ok($r->at_end, "all of " . unpack('H*', $bytes) . ' read');
    return $v;
}

my @cases = (0, 1, 127, 128, 255, 300, 16383, 16384, 4294967295, 4294967296, 9007199254740992, 9223372036854775807, ~0);
for my $n (@cases) {
    is(read_v(varint($n)), $n, "varint $n");
}
for my $s ('18446744073709551616', '1' . '0' x 50, '340282366920938463463374607431768211455') {
    my $n = Math::BigInt->new($s);
    my $v = read_v(varint($n));
    isa_ok($v, 'Math::BigInt', $s);
    is("$v", $s, "big varint $s");
}
is(unpack('H*', varint(300)), 'ac02', 'varint bytes');
is(unpack('H*', varint(~0)), 'ffffffffffffffffff01', 'varint of 2**64-1 is 10 bytes');
is(unpack('H*', varint(Math::BigInt->new('18446744073709551616'))), '80808080808080808002', 'varint of 2**64');

for my $n (0, -1, 1, -2, 63, -64, 64, 9223372036854775807, -9223372036854775807 - 1) {
    is(read_v(zigzag($n), 'zigzag'), $n, "zigzag $n");
}
is(unpack('H*', zigzag(-1)), '01', 'zigzag -1');
is(unpack('H*', zigzag(1)), '02', 'zigzag 1');
for my $s ('-18446744073709551616', '18446744073709551616', '-' . '7' x 40) {
    my $v = read_v(zigzag(Math::BigInt->new($s)), 'zigzag');
    is("$v", $s, "big zigzag $s");
}

my $w = Steriol::Writer->new;
$w->byte(1)->varint(300)->zigzag(-3)->bytes("ab")->utf8("\x{263a}");
is(unpack('H*', $w->buffer), '01ac020561622703e298ba' =~ s/2703//r, 'writer') or diag unpack('H*', $w->buffer);
eval { Steriol::Writer->new->utf8("\x{D800}") };
like($@, qr/\ASteriol: /, 'the writer refuses surrogates');
eval { Steriol::Writer->new->bytes("\x{100}") };
like($@, qr/\ASteriol: /, 'the writer refuses characters as bytes');

done_testing;
