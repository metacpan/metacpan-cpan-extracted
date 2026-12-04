use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use Config;
use Scalar::Util 'refaddr';
use Crypt::SecretBuffer qw( secret );

# Return the bytes of a SecretBuffer or Span, or a plain scalar unchanged
sub bytes_of {
   my $x= shift;
   return $x unless ref $x;
   return secret($x)->unmask_to(sub { $_[0] });
}
sub packed { my $buf= secret; $buf->append_pack(@_); bytes_of($buf) }

# Formats where append_pack must match perl's pack, and unpack must match perl's unpack.
# Formats which perl 5.8 can't pack are pre-encoded in the 3rd column.
my @roundtrip= (
   [ 'C c C c',      [ 0, -1, 255, -128 ] ],
   [ 's< S>',        [ -2, 0xFFFE ],          "\xFE\xFF\xFF\xFE" ],
   [ 'l> L<',        [ -2, 0xFFFFFFFE ],      "\xFF\xFF\xFF\xFE\xFE\xFF\xFF\xFF" ],
   [ 'n v N V',      [ 1, 2, 3, 4 ] ],
   [ 'w3',           [ 0, 127, 0xFFFFFFFF ] ],
   [ 'x2 C',         [ 9 ] ],
   [ '(n v)2',       [ 1, 2, 3, 4 ] ],
   [ '(s l)>',       [ -1, 2 ],               "\xFF\xFF\0\0\0\2" ],
   [ 'a3',           [ 'abc' ] ],
   [ 'a* ',          [ "a\0b" ] ],
   [ 'N/a*',         [ 'hello' ] ],
   [ 'n/a C/a* w/a', [ 'x', '', 'y' x 200 ] ],
   [ '(C/a*)*',      [ 'a', 'bc', 'def' ] ],
   [ 'C/a* N',       [ 'abc', 7 ] ],
   [ 'Q< q>',        [ 1, -1 ],               "\1\0\0\0\0\0\0\0" . "\xFF" x 8 ],
);

subtest roundtrip => sub {
   for (@roundtrip) {
      my ($fmt, $vals, $expected)= @$_;
      $expected= pack($fmt, @$vals) unless defined $expected;
      is( escape_nonprintable(packed($fmt, @$vals)), escape_nonprintable($expected), "append_pack '$fmt'" );
      my $span= secret($expected)->span;
      is( [ map bytes_of($_), $span->parse_packed($fmt) ], $vals, "parse_packed '$fmt'" );
      is( $span->len, 0, "consumed all bytes" );
   }
};

# 'W' is the ASN.1 DER length, which is not what perl's 'W' means
subtest der_length => sub {
   my @lens= (0, 1, 127, 128, 255, 256, 65535, 65536);
   my $expected= secret;
   $expected->append_asn1_der_length($_) for @lens;
   is( escape_nonprintable(packed('W*', @lens)), escape_nonprintable(bytes_of($expected)), 'W matches append_asn1_der_length' );
   is( [ secret($expected)->span->unpack('W*') ], \@lens, 'unpack W' );
   is( escape_nonprintable(packed('W', 128)), escape_nonprintable("\x81\x80"), 'long form' );
   my $long= 'z' x 300;
   is( escape_nonprintable(packed('W/a*', $long)), escape_nonprintable("\x82\x01\x2C" . $long), 'W/a*' );
   like( dies { packed('W<', 1) }, qr/allowed only after/, 'W takes no endian modifier' );
};

subtest base128_endian => sub {
   my ($le, $be)= (secret, secret);
   $le->append_base128le(300);
   $be->append_base128be(300);
   is( escape_nonprintable(packed('w<', 300)), escape_nonprintable(bytes_of($le)), 'w< is base128le' );
   is( escape_nonprintable(packed('w>', 300)), escape_nonprintable(bytes_of($be)), 'w> is base128be' );
   is( escape_nonprintable(packed('w', 300)),  escape_nonprintable(bytes_of($be)), 'w defaults to base128be' );
   is( [ $le->span->unpack('w<') ], [ 300 ], 'unpack w<' );
   is( [ secret(packed('(w C)<', 300, 1))->span->unpack('(w C)<') ], [ 300, 1 ], 'group endian applies to w' );
};

subtest unpack_a_returns_spans => sub {
   my $buf= secret("\x03abcdef");
   my ($span, $rest)= $buf->span->unpack('C/a a*');
   ok( $span->isa('Crypt::SecretBuffer::Span'), 'is a Span' );
   is( refaddr($span->buf), refaddr($buf), 'Span refers to the original buffer' );
   is( [ $span->pos, $span->lim ], [ 1, 4 ], 'pos and lim' );
   is( bytes_of($rest), 'def', 'a* takes the rest' );
};

subtest slash_counts => sub {
   is( [ map bytes_of($_), secret("\x02\x01a\x01b")->span->unpack('C/(C/a*)') ], [ 'a', 'b' ],
      'count before a group' );
   is( [ secret("\x03\0\1\0\2\0\3")->span->unpack('C/n') ], [ 1, 2, 3 ], 'count before an integer' );
   is( [ map bytes_of($_), secret("\x00")->span->unpack('C/a*') ], [ '' ], 'zero length' );
};

# Perl's unpack quietly returns truncated data; these must fail instead, and leave pos alone.
subtest strict_unpack => sub {
   my @fail= (
      [ 'C/a*',     "\x05abc",           qr/end of Span/i, 'length past end' ],
      [ '(C/a*)*',  "\x01a\x05bc",       qr/end of Span/i, 'last record truncated' ],
      [ '(C/a*)3',  "\x01a",             qr/end of span/i, 'too few records' ],
      [ 'N*',       "\0\0\0\1\0",        qr/end of span/i, 'partial integer under *' ],
      [ 'a4',       "abc",               qr/end of Span/i, 'fixed length past end' ],
      [ 'q</a*',    "\xFF" x 8 . "ab",   qr/negative/i,    'negative length' ],
   );
   for (@fail) {
      my ($fmt, $data, $err_re, $name)= @$_;
      my $span= secret($data)->span;
      is( [ $span->parse_packed($fmt) ], [], "$name: fails" );
      is( $span->pos, 0, "$name: pos unchanged" );
      like( $span->last_error, $err_re, "$name: last_error" );
   }
};

subtest parse_lenprefixed => sub {
   my $span= secret(pack('w/a*', 'abc'))->span;
   is( [ $span->parse_lenprefixed(3) ], [], 'count larger than available fails' );
   is( $span->pos, 0, 'pos unchanged' );
   ok( $span->last_error, 'last_error set' );

   $span= secret('')->span;
   is( [ $span->parse_lenprefixed ], [], 'empty span with count 1 fails' );
   ok( $span->last_error, 'last_error set' );
   is( [ $span->parse_lenprefixed(-1) ], [], 'empty span with count -1 succeeds' );
   is( $span->last_error, undef, 'with no error' );

   $span= secret(pack('(w/a*)*', 'ab', 'cd', 'ef'))->span;
   is( [ map bytes_of($_), $span->parse_lenprefixed(undef) ], [ 'ab' ], 'undef count means 1' );
   is( [ map bytes_of($_), $span->parse_lenprefixed(0) ], [], 'count 0' );
   is( $span->last_error, undef, 'with no error' );
   is( [ map bytes_of($_), $span->parse_lenprefixed(2) ], [ 'cd', 'ef' ], 'count 2' );
   is( $span->len, 0, 'pos advanced' );

   like( dies { $span->parse_lenprefixed(-2) }, qr/Invalid count/, 'count below -1' );
   like( dies { $span->parse_lenprefixed('N') }, qr/Invalid count/, 'non-numeric count' );
   # other length encodings use parse_packed
   my $data= packed('(W/a*)*', 'one', 'x' x 200);
   is( [ map bytes_of($_), secret($data)->span->parse_packed('(W/a*)*') ], [ 'one', 'x' x 200 ],
      'W length prefix via parse_packed' );
};

subtest append_pack_bytes => sub {
   is( escape_nonprintable(packed('a5', 'ab')), 'ab\x00\x00\x00', 'a5 pads with NUL' );
   is( packed('a2', 'abcdef'), 'ab', 'a2 truncates' );
   is( packed('a', 'abc'), 'a', 'bare a is one byte, like perl' );
   is( escape_nonprintable(packed('n/a*', secret('pw'))), '\x00\x02pw', 'SecretBuffer argument' );
   my $buf= secret('0123456789');
   is( escape_nonprintable(packed('C/a*', $buf->span(2, 3))), '\x03234', 'Span argument' );
};

subtest append_pack_self => sub {
   my $buf= secret('abc');
   $buf->append_pack('C/a* C/a*', $buf, $buf->span(1));
   is( escape_nonprintable(bytes_of($buf)), escape_nonprintable("abc\x03abc\x02bc"), 'arguments referring to the buffer' );

   # The buffer as an argument means its content before the call, each time it is used
   $buf= secret('abc');
   $buf->append_pack('a* a*', $buf, $buf);
   is( bytes_of($buf), 'abc' x 3, 'buffer argument used twice' );

   # Large enough that the buffer must be reallocated while its own bytes are the source
   my $orig= join '', map chr(65 + $_ % 26), 0..999;
   $buf= secret($orig);
   $buf->append_pack('N/a* n/a*', $buf, $buf->span(990));
   ok( bytes_of($buf) eq $orig . pack('N/a* n/a*', $orig, substr($orig, 990)), 'self argument across reallocation' );
};

# On failure the buffer returns to its original length, and the partial output is wiped
subtest append_pack_rollback => sub {
   my $buf= secret('keep');
   like( dies { $buf->append_pack('a* C', 'SECRET', 999) }, qr/out of range/, 'fails after writing bytes' );
   is( bytes_of($buf), 'keep', 'length restored' );
   $buf->length(10); # expose the bytes following the original length
   is( escape_nonprintable(bytes_of($buf)), 'keep' . '\x00' x 6, 'partial output was wiped' );
};

subtest lenprefixed_folded => sub {
   my $buf= secret('x');
   is( refaddr($buf->append_lenprefixed('ab', secret('cd'))), refaddr($buf), 'append_lenprefixed returns the buffer' );
   is( escape_nonprintable(bytes_of($buf)), escape_nonprintable("x\x02ab\x02cd"), 'same bytes as before' );
   $buf->append_lenprefixed();
   is( $buf->length, 7, 'no arguments appends nothing' );
   is( [ map bytes_of($_), $buf->span(1)->parse_lenprefixed(-1) ], [ 'ab', 'cd' ], 'parse_lenprefixed reads it back' );
};

subtest append_pack_ranges => sub {
   is( escape_nonprintable(packed('c C s S', -128, 255, -32768, 65535)),
      escape_nonprintable(pack('c C s S', -128, 255, -32768, 65535)), 'limits accepted' );
   is( escape_nonprintable(packed('l> L<', -2147483648, 4294967295)),
      escape_nonprintable("\x80\0\0\0\xFF\xFF\xFF\xFF"), '32-bit limits accepted' );
   if ($Config{uvsize} >= 8) {
      is( escape_nonprintable(packed('Q> q<', ~0, -1)), escape_nonprintable("\xFF" x 16), '64-bit limits accepted' );
   }
   require Math::BigInt;
   is( escape_nonprintable(packed('n', Math::BigInt->new(258))), '\x01\x02', 'Math::BigInt value' );
   my @bad= (
      [ [ 'C', 256 ],      qr/out of range/ ],
      [ [ 'C', -1 ],       qr/out of range/ ],
      [ [ 'c', 128 ],      qr/out of range/ ],
      [ [ 'c', -129 ],     qr/out of range/ ],
      [ [ 'n', 65536 ],    qr/out of range/ ],
      [ [ 'w', -1 ],       qr/negative/i ],
      [ [ 'N', 'abc' ],    qr/not a number/ ],
      [ [ 'N', 1.5 ],      qr/not an integer/ ],
      [ [ 'N', undef ],    qr/not a number/ ],
      [ [ 'C/a*', 'x' x 256 ], qr/out of range/ ],
   );
   for (@bad) {
      my ($args, $re)= @$_;
      like( dies { packed(@$args) }, $re, "rejects ".join(', ', map escape_nonprintable(defined $_? substr($_,0,8) : 'undef'), @$args) );
   }
};

subtest append_pack_errors => sub {
   my $buf= secret('keep');
   like( dies { $buf->append_pack('C C', 1) },    qr/Not enough arguments/, 'too few arguments' );
   is( bytes_of($buf), 'keep', 'buffer unchanged after croak' );
   like( dies { $buf->append_pack('C', 1, 2) },   qr/Too many arguments/, 'too many arguments' );
   is( bytes_of($buf), 'keep', 'buffer unchanged after croak' );
   like( dies { $buf->append_pack('x*') },        qr/x\*/, 'x* unsupported' );
   like( dies { $buf->append_pack('N/C', 1) },    qr/only supports 'a' after '\/'/, 'N/C unsupported in pack' );
   like( dies { $buf->append_pack('N/a3', 'x') }, qr/Count after length/, 'count after /' );
   like( dies { $buf->append_pack('N2/a', 'x') }, qr/single integer item/, 'count before /' );
   like( dies { $buf->append_pack('N/', 'x') },   qr/Code missing/, 'nothing after /' );
   like( dies { $buf->append_pack('N<', 1) },     qr/allowed only after/, 'N< rejected, like perl' );
   like( dies { $buf->append_pack('()*', 1) },    qr/must consume/, 'empty group with *' );
   like( dies { secret('a')->span->unpack('()*') }, qr/must consume/, 'empty group with * in unpack' );
   is( packed('C0 a0', 'x'), '', 'zero counts are allowed' );
};

# After a failure caused by the end of the span, bytes_needed is the minimum additional bytes
subtest bytes_needed => sub {
   my @tests= (
      # method,             args,          data,                 bytes_needed
      [ parse_packed       => [ 'N' ],     "\0",                 3, 'partial integer' ],
      [ parse_packed       => [ 'N/a*' ],  "",                   4, 'missing length' ],
      [ parse_packed       => [ 'C/a*' ],  "\x05abc",            2, 'partial body' ],
      [ parse_packed       => [ 'a8' ],    "abc",                5, 'fixed-length bytes' ],
      [ parse_packed       => [ 'x4' ],    "a",                  3, 'skipped bytes' ],
      [ parse_packed       => [ 'w' ],     "\x81",               1, 'partial base128be' ],
      [ parse_packed       => [ 'w<' ],    "\x81",               1, 'partial base128le' ],
      [ parse_packed       => [ 'W' ],     "\x83\x01",           2, 'partial DER length' ],
      [ parse_packed       => [ 'W/a*' ],  "\x82\x01\x00abc",  253, 'partial DER body' ],
      [ parse_packed       => [ '(n/a*)2' ], "\0\1a\0\3b",       2, 'second of two records' ],
      [ parse_packed       => [ 'q</a*' ], "\xFF" x 8,           0, 'negative length is not truncation' ],
      [ parse_packed       => [ 'w' ],     "\x80\x01",           0, 'over-long base128 is not truncation' ],
      [ parse_lenprefixed  => [ 2 ],       "\x01a\x05bc",        3, 'parse_lenprefixed' ],
      [ parse_base128be    => [],          "\x81\x82",           1, 'parse_base128be' ],
      [ parse_base128le    => [],          "",                   1, 'parse_base128le on empty span' ],
      [ parse_asn1_der_length => [],       "\x84\x01",           3, 'parse_asn1_der_length' ],
      [ parse_asn1_der_length => [],       "\x80",               0, 'indefinite DER length is not truncation' ],
   );
   for (@tests) {
      my ($method, $args, $data, $need, $name)= @$_;
      my $span= secret($data)->span;
      my @ret= grep defined, $span->$method(@$args);
      is( \@ret, [], "$name: fails" );
      ok( defined $span->last_error, "$name: last_error set" );
      is( $span->bytes_needed, $need, "$name: bytes_needed" );
   }

   # cleared along with last_error
   my $span= secret("\0\0")->span;
   $span->parse_packed('N');
   is( $span->bytes_needed, 2, 'set by failure' );
   is( [ $span->parse_packed('n') ], [ 0 ], 'then a success' );
   is( [ $span->last_error, $span->bytes_needed ], [ undef, 0 ], 'clears both' );

   # read a message in pieces, asking for only what is needed
   my $stream= pack('C N/a*', 7, 'x' x 1000) . 'next message';
   my $buf= secret;
   my @reads;
   $span= $buf->span;
   my @msg;
   until (@msg= $span->parse_packed('C N/a*')) {
      my $n= $span->bytes_needed or die $span->last_error;
      push @reads, $n;
      $buf->append(substr($stream, $buf->length, $n));
      $span->lim($buf->length);
   }
   is( \@reads, [ 1, 4, 1000 ], 'requested exactly the bytes of the message' );
   is( [ $msg[0], bytes_of($msg[1]) ], [ 7, 'x' x 1000 ], 'message decoded' );
};

done_testing;
