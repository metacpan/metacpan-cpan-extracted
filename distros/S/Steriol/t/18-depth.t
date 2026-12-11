use v5.36;
use Test::More;
use Scalar::Util qw(weaken);
use Steriol::Encoder::PP;
use Steriol::Decoder::PP;
use Steriol::Exact;
use Steriol::Typed;
use Steriol::State;
use Steriol::Bytes;
use Math::BigInt;
use Math::BigRat;

# One measure of depth for encoders and decoders, the decoder's: REFN,
# ARRAY, HASH, ARRAYREF_n, HASHREF_n, WEAKEN, OBJECT(V) and
# OBJECT(V)_FREEZE each enter one level (so REFN ARRAY counts 2, as in
# Sereal), and on the rud1 page ARRAY, HASH, ARRAYREF_n, HASHREF_n, EXACT,
# TYPED and STATE. For every value, the smallest max_recursion_depth the
# encoder accepts is the smallest the decoder accepts for its document:
# what an encoder writes, a decoder with the same limit reads.

my @enc = ([ PP => 'Steriol::Encoder::PP' ]);
my @dec = ([ PP => 'Steriol::Decoder::PP' ]);
if (eval { require Steriol::Encoder::XS; require Steriol::Decoder::XS; 1 }) {
    push @enc, [ XS => 'Steriol::Encoder::XS' ];
    push @dec, [ XS => 'Steriol::Decoder::XS' ];
}

package Fz {
    sub FREEZE ($self, $s) { ($self->{x}, [ $self->{x} ]) }
    sub THAW ($class, $s, $x, @) { bless { x => $x }, $class }
}

sub least ($ok) {    # the smallest limit in 1 .. 64 that $ok accepts
    for my $m (1 .. 64) { return $m if $ok->($m) }
    return 'none';
}

my $seed = $ENV{STERIOL_FUZZ_SEED} // 20261210;
srand($seed);
note("seed $seed");

sub rnd ($d) {
    my $k = $d > 5 ? 0 : int rand 10;
    return (1, 'x', 0.5, undef, !!1)[ rand 5 ] if $k <= 1;
    return [ map { rnd($d + 1) } 0 .. rand 3 ]          if $k == 2;
    return { map { ("k$_" => rnd($d + 1)) } 0 .. rand 3 } if $k == 3;
    if ($k == 4) { my $v = rnd($d + 1); return \$v }
    if ($k == 5) { my $s = rnd($d + 1); return [ \$s, \$s ] }           # REFN, REFP
    if ($k == 6) { my $a = [ rnd($d + 1) ]; return [ $a, $a ] }        # REFN ARRAY
    if ($k == 7) {
        my $a = [ rnd($d + 1) ];
        my $in = [$a];
        weaken($in->[0]);
        return [ $a, $in ];                                             # WEAKEN
    }
    if ($k == 8) { return bless { x => rnd($d + 1) }, (qw(Foo Bar))[ rand 2 ] }
    my $o = bless { x => rnd($d + 1) }, 'Fz';
    return rand 2 < 1 ? $o : [ $o, $o ];
}

my @perl = (
    [ 'a scalar'              => 1 ],
    [ 'short arrays'          => do { my $v = 1; $v = [$v] for 1 .. 5; $v } ],
    [ 'long arrays'           => do { my $v = 1; for (1 .. 5) { my $a = [$v]; $v = [ $a, $a ] } $v } ],
    [ 'a scalar ref chain'    => do { my $v = 1; $v = \(my $x = $v) for 1 .. 4; $v } ],
    [ 'immortals'             => [ [ \undef ], \!!1 ] ],
    [ 'a weak ref'            => do { my $a = [1]; my $in = [$a]; weaken($in->[0]); [ $a, [ $in ] ] } ],
    [ 'objects'               => [ bless([ bless({}, 'Foo') ], 'Foo') ] ],
    [ 'a blessed regexp'      => [ [ bless qr/x/, 'Foo' ] ] ],
    [ 'a frozen object'       => [ bless({ x => [ 1 ] }, 'Fz') ] ],
    [ 'a frozen object twice' => do { my $o = bless { x => 1 }, 'Fz'; [ $o, [ $o ] ] } ],
    [ 'a BigInt'              => [ [ Math::BigInt->new('1' . '0' x 30) ] ] ],
    [ 'a plain regexp'        => [ [ qr/x/ ] ] ],
);
push @perl, map { [ "random $_" => rnd(0) ] } 1 .. 150;

my @rud1 = (
    [ 'arrays'       => [ [ [ 1 ] ] ] ],
    [ 'a float'      => [ [ 0.5 ] ] ],
    [ 'infinity'     => [ [ 9**9**9 ] ] ],
    [ 'a BigRat'     => [ Math::BigRat->new('1/3') ] ],
    [ 'bytes'        => [ Steriol::Bytes->new("\x00") ] ],
    [ 'typed'        => [ Steriol::Typed->new('u8', 7) ] ],
    [ 'typed f64'    => [ Steriol::Typed->new('f64', 0.25) ] ],
    [ 'an exact'     => [ Steriol::Exact->plus(Steriol::Exact->root(2, 3), 1) ] ],
    [ 'a state'      => [ Steriol::State->new(name => 'e', origin => [ 'f', 1, 2 ], data => [ 1 ]) ] ],
    [ 'a bare state' => [ Steriol::State->new(name => 'e', data => 1) ] ],
);

for my $case ((map { [ @$_, {} ] } @perl), (map { [ "rud1 $_->[0]", $_->[1], { plugin => 'rud1' } ] } @rud1)) {
    my ($what, $v, $opt) = @$case;
    for my $e (@enc) {
        my ($eb, $ec) = @$e;
        my $doc = $ec->new({ %$opt, max_recursion_depth => 1000 })->encode($v);
        my $em = least(sub ($m) { eval { $ec->new({ %$opt, max_recursion_depth => $m })->encode($v); 1 } });
        for my $d (@dec) {
            my ($db, $dc) = @$d;
            my $dm = least(sub ($m) { eval { $dc->new({ max_recursion_depth => $m })->decode($doc); 1 } });
            is($em, $dm, "$what: $eb encoder and $db decoder take the same least depth");
        }
    }
}

# At the default limit (10000): REFN ARRAY all the way down, 5000 arrays
# held twice each, is 10000 levels: written and read by every pair; one
# level more is refused by the encoders.
{
    my @keep;
    my $v = 1;
    for (1 .. 5000) { my $a = [$v]; push @keep, $a; $v = $a }
    for my $e (@enc) {
        my ($eb, $ec) = @$e;
        my $doc = eval { $ec->new->encode($v) };
        ok(defined $doc, "$eb encoder: 10000 levels at the default limit") or diag($@);
        for my $d (@dec) {
            my ($db, $dc) = @$d;
            ok(eval { $dc->new->decode($doc); 1 }, "$eb encoder, $db decoder: read at the default limit") or diag($@);
        }
        eval { $ec->new->encode([$v]) };
        like($@, qr/\ASteriol: nesting deeper than max_recursion_depth \(10000\) at \$data->\[0\]/,
            "$eb encoder: 10001 levels refused");
    }
}

done_testing;
