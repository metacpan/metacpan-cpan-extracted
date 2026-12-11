#!/usr/bin/env perl
# Writes t/data/*.hex: one document per case, with its source value, the
# encoder options, and show() of the decoded value. Run from the
# distribution root after a deliberate format change, then review the
# diff with steriol_dump --hex.
use v5.36;
use lib 'lib', 't/lib';
use Steriol::Encoder;
use Steriol::Decoder;
use Steriol::Test qw(show bin2hex);

my @CASES = (
    # name, value expression, encoder options
    [ perl_pos_small    => '5' ],
    [ perl_neg_small    => '-3' ],
    [ perl_varint       => '300' ],
    [ perl_neg_varint   => '-300' ],
    [ perl_uv_max       => '~0' ],
    [ perl_iv_min       => '-9223372036854775807 - 1' ],
    [ perl_bigint       => 'Math::BigInt->new("340282366920938463463374607431768211456")' ],
    [ perl_bigint_neg   => 'Math::BigInt->new("-18446744073709551616")' ],
    [ perl_double       => '0.1' ],
    [ perl_float        => '0.5' ],
    [ perl_float_inf    => '-9**9**9' ],
    [ perl_float_nan    => '9**9**9 / 9**9**9' ],
    [ perl_float_max    => '[ 3.4028234663852886e38, 1e-45, 1e300 ]' ],
    [ perl_binary       => '"abc"' ],
    [ perl_binary_long  => '"x" x 40' ],
    [ perl_utf8         => '"caf\x{e9} \x{263a} \x{1F600}"' ],
    [ perl_booleans     => '[!!1, !!0, undef]' ],
    [ perl_nested       => '[1, [2, [3, []]], {}]' ],
    [ perl_hash_sorted  => '{ beta => 2, alpha => 1, gamma => [3] }', { canonical => 1 } ],
    [ perl_hash_copy    => '[ { name => 1 }, { name => 2 } ]', { canonical => 1 } ],
    [ perl_short_keys   => '[ { id => 1 }, { id => 2 }, { a => 3 }, { a => 4 } ]' ],
    [ perl_array_16     => '[ 0 .. 15 ]' ],
    [ perl_shared       => 'do { my $s = [1]; [ $s, $s ] }' ],
    [ perl_shared_hash  => 'do { my $h = { a => 1 }; [ $h, $h ] }' ],
    [ perl_short_forms  => '[ [ 1, 2 ], { a => [] }, \\[ 3 ] ]' ],
    [ perl_long_array   => '[ 0 .. 16 ]' ],
    [ perl_shared_scalar => 'do { my $x = 7; [ \\$x, \\$x ] }' ],
    [ perl_cycle        => 'do { my $a = []; push @$a, $a; $a }' ],
    [ perl_weak         => 'do { my $h = { }; $h->{me} = $h; Scalar::Util::weaken($h->{me}); $h }' ],
    [ perl_alias        => 'do { my $a = [ 5, 6 ]; \$a->[1] = \$a->[0]; $a }' ],
    [ perl_object       => 'bless { x => 1 }, "Point"', { canonical => 1 } ],
    [ perl_objectv      => '[ bless([1], "Point"), bless([2], "Point") ]' ],
    [ perl_regexp       => 'qr/a+b/i' ],
    [ perl_vstring      => 'v1.22.333' ],
    [ perl_refs         => '\\\\"x"' ],
    [ perl_immortals    => '[ \undef, \!!1, \!!0 ]' ],
    [ rud1_ints         => '[ 1, -5, 300, -300, Math::BigInt->new("100000000000000000000") ]', { plugin => 'rud1' } ],
    [ rud1_rational     => 'Math::BigRat->new("22/7")', { plugin => 'rud1' } ],
    [ rud1_exact        => 'Steriol::Exact->plus(Steriol::Exact->root(2, 3), 1)', { plugin => 'rud1' } ],
    [ rud1_exact_pi     => 'Steriol::Exact->times(Math::BigRat->new("1/2"), Steriol::Exact->pi)', { plugin => 'rud1' } ],
    [ rud1_infinities   => '[ 9**9**9, -9**9**9 ]', { plugin => 'rud1' } ],
    [ rud1_f64          => '[ 0.1, 0.5, -2.0 ]', { plugin => 'rud1' } ],
    [ rud1_typed        => 'Steriol::Typed->new("u8", 7)', { plugin => 'rud1' } ],
    [ rud1_state        => 'Steriol::State->new(name => "not_found", origin => ["main.rud", 3, 7], message_id => "E0042", data => "x.txt")', { plugin => 'rud1' } ],
    [ rud1_packed       => 'Steriol::Packed->new("i16", 1, -2, 300)', { plugin => 'rud1' } ],
    [ rud1_record       => 'do { tie my %r, "Steriol::Hash::Ordered", zeta => 1, alpha => "a"; \%r }', { plugin => 'rud1' } ],
    [ rud1_record_plain => '{ b => 1, a => [ !!1, !!0, undef ] }', { plugin => 'rud1' } ],
    [ rud1_str_bytes    => '[ "abc", Steriol::Bytes->new("\x00\xff") ]', { plugin => 'rud1' } ],
    [ rud1_sint         => '[ Steriol::Sint->new(5), Steriol::Sint->new(-3), Steriol::Sint->new(0), Steriol::Sint->new(Math::BigInt->new("-100000000000000000000")), 5, -3 ]', { plugin => 'rud1' } ],
    [ rud1_chunked_str  => '[ "caf\x{e9} \x{263a} \x{1F600}!", "abcd" ]', { plugin => 'rud1', chunk_size => 4 } ],
    [ rud1_chunked_bin  => 'Steriol::Bytes->new("0123456789")', { plugin => 'rud1', chunk_size => 4 } ],
);

# Documents the Steriol encoders never write, which decoders must read:
# name, note, body hex (Perl page). No value line: t/01-golden.t decodes
# them only.
my @DECODE_ONLY = (
    [ perl_tracked_pad => 'a tracked PAD before a value; a REFP to the PAD offset',
        '42 bf 01 29 02' ],
    [ perl_tracked_pads => 'three PADs, two tracked, before a value; REFP and ALIAS to each tracked PAD',
        '45 bf 3f bf 01 29 02 29 04 2e 02 2e 04' ],
    [ perl_tracked_pad_array => 'two tracked PADs between REFN and ARRAY; a REFP to each, from inside the array and after it',
        '42 28 bf bf 2b 01 29 03 29 04' ],
    [ perl_tracked_class => 'OBJECT with a tracked class name; OBJECTV and COPY to it',
        '43 2c e3 46 6f 6f 28 2b 00 2d 03 28 2b 00 2f 03' ],
);

require Math::BigInt; require Math::BigRat; require Scalar::Util;
require Steriol::Exact; require Steriol::Typed; require Steriol::State;
require Steriol::Packed; require Steriol::Bytes; require Steriol::Hash::Ordered;
require Steriol::Sint;

for my $case (@CASES) {
    my ($name, $expr, $opt) = @$case;
    my $value = eval "use v5.36; use feature 'refaliasing'; no warnings; $expr" // die "$name: $@";
    my $doc   = Steriol::Encoder->new($opt)->encode($value);
    my $back  = Steriol::Decoder->new->decode($doc);
    my $hex   = bin2hex($doc);
    my $head  = substr($hex, 0, 14, '');
    my $text  = "# value: $expr\n";
    $text .= '# options: ' . join(', ', map { "$_ => $opt->{$_}" } sort keys %$opt) . "\n" if $opt;
    $text .= '# show: ' . show($back) . "\n";
    $text .= join(' ', unpack '(A8)*', $head) . "\n";
    $text .= join(' ', unpack '(A2)*', $_) . "\n" for unpack '(A32)*', $hex;
    open my $fh, '>', "t/data/$name.hex" or die $!;
    print $fh $text;
}
for my $case (@DECODE_ONLY) {
    my ($name, $note, $body) = @$case;
    my $doc  = "=\xF3tl\x01\x00\x00" . pack('H*', $body =~ s/\s+//gr);
    my $back = Steriol::Decoder->new->decode($doc);
    my $hex  = substr(bin2hex($doc), 14);
    my $text = "# note: $note\n# show: " . show($back) . "\n3df3746c 010000\n";
    $text .= join(' ', unpack '(A2)*', $_) . "\n" for unpack '(A32)*', $hex;
    open my $fh, '>', "t/data/$name.hex" or die $!;
    print $fh $text;
}
say scalar(@CASES) + scalar(@DECODE_ONLY), ' golden files written';
