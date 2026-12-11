use v5.36;
no warnings 'experimental::builtin';
use Test::More;
use Scalar::Util qw(weaken isweak dualvar blessed);
use Steriol qw(encode_sereal looks_like_sereal);
use Steriol::Encoder::PP;
use Steriol::Decoder::PP;

# Sereal documents: written under format => 'sereal' and read by the
# decoders, pinned as hex. The bytes are Sereal::Encoder 7.012's, taken
# from it as a black box (xt/sereal_compat.t compares with it at large).

my @enc = ([ PP => 'Steriol::Encoder::PP' ]);
push @enc, [ XS => 'Steriol::Encoder::XS' ] if eval { require Steriol::Encoder::XS; 1 };
my @dec = ([ PP => 'Steriol::Decoder::PP' ]);
push @dec, [ XS => 'Steriol::Decoder::XS' ] if eval { require Steriol::Decoder::XS; 1 };
note('backends: ' . join ' ', map { $_->[0] } @enc);

package Fz {
    sub new ($c, $v) { bless { v => $v }, $c }
    sub FREEZE ($self, $ser) { ($ser, $self->{v}) }
    sub THAW ($c, $ser, @a) { bless { ser => $ser, v => $a[1] }, $c }
}

# --- writing ---------------------------------------------------------------

my $held = { a => 1 };    # held outside the data only
my $weak = [ $held, $held ];
weaken($_) for @$weak;
my @write = (
    [ plain   => '3df3726c0700282b03016361626351616b01', [ 1, 'abc', { k => 1 } ], {} ],
    [ header  => '3df3726c070801282a0161684101282b0101', [1], {}, { h => [1] } ],
    [ canon   => '3df3726c0700282a026161282b020203616201', { b => 1, a => [ 2, 3 ] }, { canonical => 1 } ],
    # Sereal's choice for a string that is also a number
    [ dualvar => '3df3726c0700282b0205220000c03f', [ dualvar(5, '16'), dualvar(1.5, '123456789') ], {} ],
    # a regexp is an OBJECT 'Regexp' of a REFN REGEXP; met again, a REFP
    [ regexp  => '3df3726c0700282b022c6652656765787028b163612b62627569290d',
        do { my $r = qr/a+b/i; [ $r, $r ] }, {} ],
    # FREEZE gets 'Sereal'; its results always as REFN ARRAY
    [ freeze  => '3df3726c0700282b013262467a282b026653657265616c05', [ Fz->new(5) ], { freeze_callbacks => 1 } ],
    # the last weak reference to what nothing holds strongly: a PAD
    [ weak    => '3df3726c0700282b023028aa016161013f2906', $weak, {} ],
    [ negzero => '3df3726c0700282b0322000000801f3cac02', [ -0.0, -1, -300 ], {} ],
);
for my $e (@enc) {
    my ($b, $class) = @$e;
    for my $w (@write) {
        my ($name, $hex, $data, $opt, @h) = @$w;
        is(unpack('H*', $class->new({ %$opt, format => 'sereal' })->encode($data, @h)), $hex, "$b: $name");
    }
    # a Math::BigInt is an object, as Sereal writes it (its insides are Math::BigInt's)
    like(unpack('H*', $class->new({ format => 'sereal' })->encode(Math::BigInt->new(5))),
        qr/\A3df3726c07002c6c4d6174683a3a426967496e74/, "$b: Math::BigInt is an object");
    is(unpack('H*', $class->new({ format => 'sereal' })->encode(2**64 * 4)), '3df3726c07002200008060', "$b: a float stays a float");
    my $e1 = eval { $class->new({ format => 'sereal', compress => 3 }); 1 } ? '' : $@;
    like($e1, qr/Sereal document compression is not built \(option 'compress'\)/, "$b: compress refused");
    my $e2 = eval { $class->new({ format => 'sereal', snappy_incr => 1 }); 1 } ? '' : $@;
    like($e2, qr/option 'snappy_incr'/, "$b: snappy_incr refused");
    ok(eval { $class->new({ format => 'sereal', compress => 0, compress_threshold => 10 }); 1 },
        "$b: compress => 0 is no compression");
    my $e3 = eval { $class->new({ compress => 0 }); 1 } ? '' : $@;
    like($e3, qr/unknown encoder option 'compress'/, "$b: compression options only under format => 'sereal'");
    my $e4 = eval { $class->new({ format => 'sereal', plugin => 'rud1' }); 1 } ? '' : $@;
    like($e4, qr/a Sereal document has only the Perl page/, "$b: no rud1 page in Sereal");
    my $e5 = eval { $class->new({ format => 'json' }); 1 } ? '' : $@;
    like($e5, qr/format is 'steriol' or 'sereal'/, "$b: unknown format");
    my $e6 = eval { $class->new({ format => 'sereal', no_bless_objects => 1, freeze_callbacks => 1 }); 1 } ? '' : $@;
    like($e6, qr/no_bless_objects and freeze_callbacks are mutually exclusive/, "$b: no_bless_objects with freeze_callbacks refused, as in Sereal");
    ok(eval { $class->new({ format => 'sereal', no_bless_objects => 1, freeze_callbacks => 0 }); $class->new({ format => 'sereal', no_bless_objects => 0, freeze_callbacks => 1 }); 1 },
        "$b: either alone is fine under format => 'sereal'");
    ok(eval { $class->new({ no_bless_objects => 1, freeze_callbacks => 1 }); 1 }, "$b: both together are fine for a Steriol document");
}
is(unpack('H*', encode_sereal([ 1, 2 ])), '3df3726c0700420102', 'encode_sereal');
is(looks_like_sereal(encode_sereal([1])), 7, 'looks_like_sereal');
is(looks_like_sereal(Steriol::encode_steriol([1])), '', 'a Steriol document is not Sereal');

# --- reading ---------------------------------------------------------------

my %read = (
    # protocol 1: offsets from 0 at the start of the document, no header data
    v1_mixed => '3d73726c01004a21d7041b220000c03f636162636361626351616b01512f190228ab0107292125',
    v2_mixed => '3d73726c020801516168282b01014a21d7041b220000c03f636162636361626351616b01512f140228ab0107291c25',
    v3_mixed => '3df3726c030801516168282b01014a21d7041b220000c03f636162636361626351616b01512f140228ab0107291c25',
    v7_mixed => '3df3726c070801516168282b01014a3cac021b220000c03f636162636361626351616b01512f140228ab0107291c25',
    v2_bools => '3d73726c0200440160283b2825',
    v5_bools => '3df3726c0500443534283b2839',
    v1_re    => '3d73726c0100412c66526567657870283163612b62627569',
    v7_re    => '3df3726c0700282b022c6652656765787028b163612b62627569290d',
    v5_vs    => '3df3726c05004127040116c58d',
    v7_vs    => '3df3726c0700413e270976312e32322e333333',
    v7_frz   => '3df3726c070041326346727a282b026653657265616c05',
    v7_weak  => '3df3726c0700282b023028aa016161013f2906',
);
package Frz { sub THAW ($c, $ser, @a) { bless { ser => $ser, v => $a[1] }, $c } }
for my $d (@dec) {
    my ($b, $class) = @$d;
    my $dec = $class->new;
    my $doc = sub ($k) { pack 'H*', $read{$k} };
    for my $v (qw(v1 v2 v3 v7)) {
        my ($data, $header) = $dec->decode_with_header($doc->("${v}_mixed"));
        is_deeply($data, [ -300, -5, 1.5, 'abc', 'abc', { k => 1 }, { k => 2 }, [7], [7], undef ], "$b: $v data");
        is($data->[7], $data->[8], "$b: $v shared reference");
        is_deeply($header, $v eq 'v1' ? undef : { h => [1] }, "$b: $v header");
    }
    for my $v (qw(v2 v5)) {
        my $x = $dec->decode($doc->("${v}_bools"));
        is_deeply([ map { ref $_ ? ref $_ : $_ } @$x ], $v eq 'v2' ? [ 1, '', 'SCALAR', 'SCALAR' ] : [ !!1, !!0, 'SCALAR', 'SCALAR' ],
            "$b: $v booleans");
        ok(builtin::is_bool($x->[0]), "$b: $v YES is a boolean") if $v eq 'v5';
        ok(${ $x->[2] } && !defined ${ $x->[3] }, "$b: $v references to true and undef");
    }
    for my $k (qw(v1_re v7_re)) {
        my $x = $dec->decode($doc->($k));
        is(ref $x->[0], 'Regexp', "$b: $k is a Regexp");
        ok('xAAB' =~ $x->[0] && 'x' !~ $x->[0], "$b: $k matches");
        is($x->[0], $x->[1], "$b: $k shared") if $k eq 'v7_re';
    }
    is($dec->decode($doc->('v5_vs'))->[0], "\x01\x16\x{14d}", "$b: v5 v-string as its string");
    my $vs = $dec->decode($doc->('v7_vs'))->[0];
    is(ref \$vs, 'VSTRING', "$b: v7 v-string");
    my $f = $dec->decode($doc->('v7_frz'));
    is_deeply($f, [ bless { ser => 'Sereal', v => 5 }, 'Frz' ], "$b: THAW gets 'Sereal'");
    my $w = $dec->decode($doc->('v7_weak'));
    ok(isweak($w->[0]) && !isweak($w->[1]) && $w->[0] == $w->[1], "$b: weak and the strong one");
    # a weak reference whose referent nothing holds: undef, as in Sereal
    my $u = $dec->decode(pack 'H*', '3df3726c0700413028aa00');
    is_deeply($u, [undef], "$b: a weak reference to nothing held is undef");
    # what is not built, and what is not Sereal
    for ([ '3df3726c27' . '00', qr/Sereal document type 2 \(compressed \(Snappy\)\)/ ],
         [ '3df3726c37' . '00', qr/Sereal document type 3 \(compressed \(zlib\)\)/ ],
         [ '3df3726c47' . '00', qr/Sereal document type 4 \(compressed \(Zstandard\)\)/ ],
         [ '3d73726c11' . '00', qr/Sereal document type 1 \(compressed \(Snappy\)\)/ ],
         [ '3df3726c87' . '00', qr/Sereal document type 8 \(a keyed checksum\)/ ],
         [ '3df3726c08' . '0001', qr/unsupported Sereal protocol version 8/ ],
         [ '3df3726c02' . '0001', qr/unsupported Sereal protocol version 2/ ],
         [ '3d73726c03' . '0001', qr/unsupported Sereal protocol version 3/ ]) {
        my ($hex, $re) = @$_;
        my $e = eval { $dec->decode(pack 'H*', $hex); 1 } ? '' : $@;
        like($e, $re, "$b: refused: $hex");
    }
}
is(Steriol::Decoder::PP->looks_like_sereal(pack 'H*', $read{v1_mixed}), 1, 'looks_like_sereal: 1');
is(Steriol::Decoder::PP->looks_like_sereal(pack 'H*', '3df3726c2700'), '', 'looks_like_sereal: raw only');

done_testing;
