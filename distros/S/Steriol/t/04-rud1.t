use v5.36;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Steriol::Test qw(show);
use Steriol::Encoder;
use Steriol::Decoder;
use Steriol::Exact;
use Steriol::Typed;
use Steriol::State;
use Steriol::Packed;
use Steriol::Bytes;
use Steriol::Hash::Ordered;
use Math::BigInt;
use Math::BigRat;
use Scalar::Util qw(weaken);

my $enc = Steriol::Encoder->new({ plugin => 'rud1' });
my $dec = Steriol::Decoder->new;
is($enc->page, 4, 'the rud1 page');
is(Steriol::Encoder->new({ plugin => 4 })->page, 4, 'the rud1 page by its byte');
sub rt ($v) { $dec->decode($enc->encode($v)) }

is(substr($enc->encode(1), 0, 7), "=\xF3tl\x01\x04\x00", 'header names page 0x04');

# --- values ------------------------------------------------------------------
is(show(rt($_)), show($_), "integer $_") for 0, -1, 300, -300, ~0, -9223372036854775807 - 1;
is(rt(Math::BigInt->new('1' . '0' x 40)), '1' . '0' x 40, 'big integer');
is(rt(Math::BigRat->new('-1/3')), '-1/3', 'rational');
is(rt(9**9**9), 9**9**9, '+oo');
is(rt(-9**9**9), -9**9**9, '-oo');
{
    my $bi = rt(Math::BigInt->binf('-'));
    is($bi, -9**9**9, 'a Math::BigInt -inf is -oo');
}
for my $x (0.1, -2.5, 1e300, 5e-324, 2**-1074, 1.0, 0.0) {
    my $doc = $enc->encode($x);
    like($doc, qr/\x2d\x27\x03f64/, "$x is written as TYPED f64");
    my $back = $dec->decode($doc);
    is(show($back), show(unpack(q(d<), pack(q(d<), $x))), "f64 $x comes back as the same double");
}
{
    my $u = "caf\x{e9}";
    utf8::upgrade($u);
    is(show(rt("caf\x{e9}")), show($u), q(str));
}
{
    my $s = rt('plain');
    ok(utf8::is_utf8($s), 'a str decodes with the UTF-8 flag');
    my $b = rt(Steriol::Bytes->new("\x00\xff"));
    isa_ok($b, 'Steriol::Bytes');
    is($b->bytes, "\x00\xff", 'bytes');
}
is(show(rt([ !!1, !!0, undef ])), show([ !!1, !!0, undef ]), 'booleans and the empty value');

# --- records -----------------------------------------------------------------
{
    my $r = rt({ b => 1, a => 2, c => [3] });
    my $t = tied %$r;
    isa_ok($t, 'Steriol::Hash::Ordered', 'records decode ordered');
    is_deeply([ $t->keys_in_order ], [qw(a b c)], 'plain hashes are written sorted');
    tie my %o, 'Steriol::Hash::Ordered', zeta => 1, alpha => 2, mid => 3;
    my $back = rt(\%o);
    is_deeply([ tied(%$back)->keys_in_order ], [qw(zeta alpha mid)], 'ordered hashes keep their order');
    my $plain = Steriol::Decoder->new({ ordered_hashes => 0 })->decode($enc->encode(\%o));
    ok(!tied %$plain, 'ordered_hashes => 0 gives plain hashes');
    is_deeply($plain, { zeta => 1, alpha => 2, mid => 3 }, 'same content');
}

# --- rud1 types --------------------------------------------------------------
{
    my $x = Steriol::Exact->plus(Steriol::Exact->root(2, 3), 1);
    my $b = rt($x);
    isa_ok($b, 'Steriol::Exact');
    is("$b", '2^(1/3) + 1', 'exact tree');
    is(rt(Steriol::Exact->times(Math::BigRat->new('1/2'), Steriol::Exact->pi)) . '', q(1/2 * Pi), q(exact with a rational));
    my $t = rt(Steriol::Typed->new('u8', 200));
    isa_ok($t, 'Steriol::Typed');
    is($t->type . ':' . $t->value, 'u8:200', 'typed');
    my $nested = rt(Steriol::Typed->new('f64', Math::BigRat->new('1/3')));
    isa_ok($nested, 'Steriol::Typed', 'an f64 that is no double stays typed');
    is($nested->value, '1/3', 'its exact value');
    my $s = rt(Steriol::State->new(name => 'eof', origin => [ 'a.rud', 1, 2 ], message_id => 'E1', data => [1]));
    isa_ok($s, 'Steriol::State');
    my ($file, $id) = (q(a.rud), q(E1));
    utf8::upgrade($_) for $file, $id;
    is(show($s), show(Steriol::State->new(name => q(eof), origin => [ $file, 1, 2 ], message_id => $id, data => [1])), q(state: strings come back as str));
    my $s2 = rt(Steriol::State->new(name => 'bare'));
    ok(!defined $s2->origin && !defined $s2->message_id && !defined $s2->data, 'state with only a name');
    my $p = rt(Steriol::Packed->new('f32', 1.5, -2, 0.25));
    isa_ok($p, 'Steriol::Packed');
    is_deeply([ $p->list ], [ 1.5, -2, 0.25 ], 'packed f32');
    is_deeply([ rt(Steriol::Packed->new('u64', 0, ~0))->list ], [ 0, ~0 ], 'packed u64');
}

# --- what the rud1 page refuses ------------------------------------------------
my @refused = (
    [ 'NaN',               9**9**9 / 9**9**9,               qr/no form for NaN at \$data/ ],
    [ 'scalar ref',        [ \1 ],                          qr/no form for a scalar reference: rud1 has no references at \$data->\[0\]/ ],
    [ 'code ref',          { f => sub {} },                 qr/no form for a CODE reference at \$data->\{f\}/ ],
    [ 'object',            [ bless {}, 'Foo' ],             qr/no form for an object of class 'Foo' at \$data->\[0\]/ ],
    [ 'regexp',            qr/x/,                           qr/no form for an object of class 'Regexp'/ ],
    [ 'v-string',          v1.2.3,                          qr/no form for a v-string/ ],
    [ 'glob',              *STDOUT,                         qr/no form for a glob/ ],
    [ 'cycle',             do { my $a = [1]; push @$a, $a; $a }, qr/no form for a cycle: rud1 values are trees of values at \$data->\[1\]/ ],
    [ 'weak ref',          do { my $k = [1]; my $a = [ $k, $k ]; weaken($a->[1]); $a }, qr/no form for a weak reference at \$data->\[1\]/ ],
    [ 'Math::BigFloat',    do { require Math::BigFloat; Math::BigFloat->new('1.5') }, qr/no form for an object of class 'Math::BigFloat'/ ],
);
{
    # -0.0 has no rational: a DOUBLE with its sign, read back as written
    # (a rud1 reader drops the sign; Steriol's decoders do not)
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my $doc = $enc->encode([ -0.0, 0.0 ]);
    like(unpack('H*', $enc->encode(-0.0)), qr/00230000000000000080\z/, 'the f64 -0.0 is a DOUBLE with its sign');
    is(scalar @w, 0, 'without a warning');
    my $back = $dec->decode($doc);
    is(sprintf('%g %g', @$back), '-0 0', 'and comes back as -0.0');
}
for my $c (@refused) {
    my ($name, $v, $re) = @$c;
    eval { $enc->encode($v) };
    like($@, qr/\ASteriol: the rud1 page has $re/, "refused: $name");
}
{
    my $shared = [1];
    my $doc = $enc->encode([ $shared, $shared ]);
    is(show($dec->decode($doc)), show([ [1], [1] ]), 'shared data is written once per use');
}

done_testing;
