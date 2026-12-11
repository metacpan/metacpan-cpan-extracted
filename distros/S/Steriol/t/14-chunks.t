use v5.36;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Steriol::Test qw(show);
use Steriol::Encoder;
use Steriol::Decoder;
use Steriol::Bytes;

# Chunked strings and byte strings on the rud1 page: CHUNKED_STR_UTF8
# (0x3a) and CHUNKED_BINARY (0x39), a count, then that many STR_UTF8 or
# BINARY items.

my $dec = Steriol::Decoder->new;
my $R   = "=\xF3tl\x01\x04\x00";
sub enc ($cs, $v) { Steriol::Encoder->new({ plugin => 'rud1', chunk_size => $cs })->encode($v) }

# --- the option ----------------------------------------------------------------
for my $bad (-1, 1, 3, 'x', '4.5', '') {
    eval { Steriol::Encoder->new({ chunk_size => $bad }) };
    like($@, qr/\ASteriol: chunk_size is 0 or a whole number of at least 4 at /, "chunk_size '$bad' refused");
}
ok(Steriol::Encoder->new({ chunk_size => $_ }), "chunk_size $_") for 0, 4, 1048576;

# --- writing ---------------------------------------------------------------------
is(unpack('H*', substr(enc(4, Steriol::Bytes->new('0123456789')), 7)),
    '3903' . '260430313233' . '260434353637' . '26023839', 'bytes in chunks of 4');
is(unpack('H*', substr(enc(4, Steriol::Bytes->new('0123')), 7)), '6430313233', 'at most chunk_size: one piece');
is(unpack('H*', substr(enc(4, "\x{263a}\x{263a}"), 7)),
    '3a02' . '2703e298ba' . '2703e298ba', 'a string cuts on whole code points');
like(unpack('H*', substr(enc(0, 'x' x 10), 7)), qr/\A270a(?:78){10}\z/, 'chunk_size 0: one piece');
my $big = "\x{e9}" x 1_000_000;    # 2 MB of UTF-8
my $doc = Steriol::Encoder->new({ plugin => 'rud1' })->encode($big);
is(substr($doc, 7, 2), "\x3a\x02", 'the default chunk_size, 1 MiB: two chunks');
is($dec->decode($doc), $big, 'and back');
my $bytes = Steriol::Bytes->new("\xff" x 3_000_000);
my $back = $dec->decode(Steriol::Encoder->new({ plugin => 'rud1' })->encode($bytes));
isa_ok($back, 'Steriol::Bytes');
is(length $back->bytes, 3_000_000, 'bytes back');

for my $cs (4, 5, 7, 64) {
    my $s = join '', map { chr(32 + $_ * 37 % 0x2fff) } 1 .. 300;
    is($dec->decode(enc($cs, $s)), $s, "text through chunk_size $cs");
    my $b = join '', map { chr($_ * 7 % 256) } 1 .. 300;
    is($dec->decode(enc($cs, Steriol::Bytes->new($b)))->bytes, $b, "bytes through chunk_size $cs");
}
eval { enc(4, "abcd\x{d800}ef") };
like($@, qr/\ASteriol: a string with a surrogate/, 'a surrogate is refused before chunking');

# --- reading ---------------------------------------------------------------------
is($dec->decode("$R\x3a\x00"), '', 'no chunks: the empty string');
my @bad = (
    [ 'a BINARY chunk in a string', "$R\x3a\x02\x27\x01a\x26\x01b", 'chunk 2 of CHUNKED_STR_UTF8 is not STR_UTF8', 12 ],
    [ 'a STR_UTF8 chunk in bytes',  "$R\x39\x01\x27\x01a",          'chunk 1 of CHUNKED_BINARY is not BINARY', 9 ],
    [ 'a short form chunk',         "$R\x39\x01\x61a",              'chunk 1 of CHUNKED_BINARY is not BINARY', 9 ],
    [ 'a chunk split inside UTF-8', "$R\x3a\x02\x27\x01\xc3\x27\x01\xa9", 'invalid UTF-8', 11 ],
    [ 'too many chunks',            "$R\x3a\x05\x27\x00",           'chunk count 5 does not fit', 8 ],
    [ 'truncated',                  "$R\x3a\x02\x27\x01a",          'truncated document', 12 ],
);
for my $c (@bad) {
    my ($name, $d, $msg, $off) = @$c;
    eval { $dec->decode($d) };
    like($@, qr/\ASteriol: \Q$msg\E.* at byte offset $off at /, $name);
}
eval { Steriol::Decoder->new({ max_string_length => 5 })->decode(enc(4, Steriol::Bytes->new('0123456'))) };
like($@, qr/\ASteriol: string of 7 bytes is longer than max_string_length \(5\) at byte offset 7 at /,
    'max_string_length counts all chunks');
eval { $dec->decode("=\xF3tl\x01\x00\x00\x39\x00") };
like($@, qr/\ASteriol: /, 'no chunks on the Perl page');

done_testing;
