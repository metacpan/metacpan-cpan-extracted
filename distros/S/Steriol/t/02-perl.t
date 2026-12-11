use v5.36;
use feature 'refaliasing';
no warnings 'experimental::refaliasing';
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Steriol::Test qw(show);
use Steriol qw(encode_steriol decode_steriol looks_like_steriol);
use Steriol::Encoder;
use Steriol::Decoder;
use Math::BigInt;
use Math::BigRat;
use Scalar::Util qw(weaken isweak refaddr blessed dualvar);

sub rt ($v, $opt = undef) { decode_steriol(encode_steriol($v, $opt)) }

sub same ($v, $name, $opt = undef) {
    is(show(rt($v, $opt)), show($v), $name);
}

# --- scalars ---------------------------------------------------------------
same($_, "integer $_") for 0, 1, 15, 16, -1, -16, -17, 127, 128, 300, -300,
    2**31, -2**31, 4294967296, 9223372036854775807, -9223372036854775807 - 1, ~0;
same($_, "double $_") for 0.5, -0.25, 1e300, 1e-300, 3.141592653589793, 9**9**9, -9**9**9;
{
    my $nan = rt(9**9**9 / 9**9**9);
    ok($nan != $nan, 'NaN survives on the Perl page');
    my $nz = rt(-0.0);
    is(sprintf('%g', $nz), '-0', 'negative zero survives');
}
same($_, 'string') for '', 'abc', 'x' x 31, 'x' x 32, 'x' x 1000, "\x00\xff\x80";
same($_, 'utf8 string') for "\x{e9}", "\x{263a}", "\x{1F600}", do { my $s = 'ascii'; utf8::upgrade($s); $s };
same(!!1, 'true');
same(!!0, 'false');
same(undef, 'undef');
same(v1.2.3, 'v-string');
same(v1.2.300, 'wide v-string');
same(qr/a.b/msix, 'regexp flags');
same(qr/\d+/a, 'regexp charset');
same(qr/x/n, 'regexp n');

# --- big numbers -----------------------------------------------------------
for my $n ('18446744073709551616', '-18446744073709551617', '1' . '0' x 100, '-' . '9' x 50) {
    my $b = rt(Math::BigInt->new($n));
    isa_ok($b, 'Math::BigInt', $n);
    is("$b", $n, "bigint $n");
}
{
    my $small = rt(Math::BigInt->new(42));
    ok(!ref $small && $small == 42, 'a small Math::BigInt decodes as a native integer');
    my $r = rt(Math::BigRat->new('-22/7'));
    isa_ok($r, 'Math::BigRat');
    is("$r", '-22/7', 'rational');
    my $big = rt(Math::BigRat->new('1/' . '3' x 30));
    is("$big", '1/' . '3' x 30, 'rational with a big denominator');
    is(rt(Math::BigRat->new('6/3')), 2, 'an integral rational');
}

# --- structure -------------------------------------------------------------
same([], 'empty array');
same({}, 'empty hash');
same([ 1 .. 100 ], 'long array');
same({ map { ("k$_" => [$_]) } 1 .. 50 }, 'big hash');
same(\\\'deep', 'ref to ref to ref');
same([ \undef, \!!1, \!!0 ], 'immortals');
{
    my $s = { a => 1 };
    my $d = rt([ $s, $s, [$s] ]);
    is(refaddr($d->[0]), refaddr($d->[1]), 'shared hash');
    is(refaddr($d->[0]), refaddr($d->[2][0]), 'shared hash, deeper');
}
{
    my $x = 5;
    my $d = rt([ \$x, \$x ]);
    is(refaddr($d->[0]), refaddr($d->[1]), 'shared scalar ref');
    ${ $d->[0] } = 6;
    is(${ $d->[1] }, 6, 'one scalar');
}
{
    my $a = [];
    push @$a, $a, { back => $a };
    my $d = rt($a);
    is(refaddr($d->[0]), refaddr($d), 'cycle through an array');
    is(refaddr($d->[1]{back}), refaddr($d), 'cycle through a hash');
    @$a = ();
    @$d = ();
}
{
    my $r;
    $r = \$r;
    my $d = rt($r);
    is(refaddr($$d), refaddr($d), 'a scalar ref to itself');
    undef $$d;
    undef $r;
}
{
    my $h = { name => 'n' };
    $h->{self} = $h;
    weaken($h->{self});
    my $d = rt($h);
    ok(isweak($d->{self}), 'weak ref stays weak');
    is(refaddr($d->{self}), refaddr($d), 'weak ref to the root');
    my $other = [1];
    my $w = [ $other, $other ];
    weaken($w->[1]);
    my $dw = rt($w);
    ok(!isweak($dw->[0]) && isweak($dw->[1]), 'weak and strong to one array');
    is(refaddr($dw->[0]), refaddr($dw->[1]), 'same array');
}
{
    my $orphan = [1];
    my $w = [$orphan];
    weaken($w->[0]);
    my $keep = $orphan;
    eval { encode_steriol($w) };
    like($@, qr/\ASteriol: a weak reference to data that nothing in the data holds strongly/,
        'weak reference without a strong holder in the data is refused');
}
{
    my $a = [ 5, 6, 7 ];
    \$a->[1] = \$a->[0];
    my $d = rt($a);
    $d->[0] = 9;
    is($d->[1], 9, 'array alias');
    is($d->[2], 7, 'not aliased');
    my $x = 1;
    my %h;
    \$h{p} = \$x;
    \$h{q} = \$x;
    my $dh = rt(\%h);
    $dh->{p} = 2;
    is($dh->{q}, 2, 'hash value alias');
    my $sv = 3;
    my $m = [ \$sv ];
    \$m->[1] = \$sv;
    my $dm = rt($m);
    ${ $dm->[0] } = 4;
    is($dm->[1], 4, 'alias to a referenced scalar');
}

# --- objects ---------------------------------------------------------------
{
    my $o = bless { x => 1, y => [2] }, 'Point';
    my $d = rt([ $o, bless([], 'Point'), $o ]);
    is(blessed($d->[0]), 'Point', 'object');
    is(blessed($d->[1]), 'Point', 'second object of the class');
    is(refaddr($d->[0]), refaddr($d->[2]), 'shared object');
    is(show($d->[0]), show($o), 'object content');
    my $sr = rt(bless \(my $s = 'v'), 'Box');
    is(blessed($sr), 'Box');
    is($$sr, 'v', 'blessed scalar ref');
    my $re = rt(bless qr/x/, 'MyRe');
    is(blessed($re), 'MyRe', 'blessed regexp');
    ok('x' =~ $re, 'blessed regexp matches');
}

package Temp {
    sub new ($class, $c) { bless { c => $c, cache => 'big' }, $class }
    sub FREEZE ($self, $serializer) { ($serializer, $self->{c}) }
    sub THAW ($class, $serializer, $from, $c) { bless { c => "$c/$from/$serializer" }, $class }
}
{
    my $t = Temp->new(20);
    my $doc = Steriol::Encoder->new({ freeze_callbacks => 1 })->encode([ $t, $t ]);
    my $d = Steriol::Decoder->new->decode($doc);
    isa_ok($d->[0], 'Temp');
    is($d->[0]{c}, '20/Steriol/Steriol', 'FREEZE and THAW get "Steriol"');
    ok(!exists $d->[0]{cache}, 'only FREEZE data travels');
    is(refaddr($d->[0]), refaddr($d->[1]), 'a shared frozen object thaws once');
    my $plain = Steriol::Decoder->new({ no_bless_objects => 1 })->decode($doc);
    is(show($plain->[0]), show([ 'Steriol', 20 ]), 'no_bless_objects gives the FREEZE data');
    my $nofreeze = rt($t);
    is($nofreeze->{cache}, 'big', 'without freeze_callbacks the object is written as is');
}
{
    eval { Steriol::Encoder->new({ croak_on_bless => 1 })->encode([ bless {}, 'X' ]) };
    like($@, qr/\ASteriol: found an object of class 'X' and croak_on_bless is set at \$data->\[0\]/, 'croak_on_bless');
    my $ok = eval { Steriol::Encoder->new({ croak_on_bless => 1 })->encode([ Math::BigInt->new(1), qr/x/ ]); 1 };
    ok($ok, 'croak_on_bless lets value classes through');
    eval { Steriol::Encoder->new({ refuse_objects => 1 })->encode({ o => bless [], 'Y' }) };
    like($@, qr/\ASteriol: found an object of class 'Y' and refuse_objects is set at \$data->\{o\}/, 'encoder refuse_objects');
    my $nb = Steriol::Encoder->new({ no_bless_objects => 1, freeze_callbacks => 1 })
        ->encode([ bless({ a => 1 }, 'Z'), Temp->new(1), bless(qr/x/, 'MyRe') ]);
    my $nbd = decode_steriol($nb);
    is(show([ @$nbd[0, 1] ]), show([ { a => 1 }, { c => 1, cache => 'big' } ]), 'encoder no_bless_objects writes plain data');
    is(ref $nbd->[2], 'Regexp', 'and plain regexps');
    my $doc = encode_steriol(bless {}, 'X');
    eval { Steriol::Decoder->new({ refuse_objects => 1 })->decode($doc) };
    like($@, qr/\ASteriol: found an object and refuse_objects is set at byte offset 7/, 'refuse_objects');
}

# --- options and the header ------------------------------------------------
{
    my %h = map { ($_ => 1) } 'a' .. 'z';
    my $e = Steriol::Encoder->new({ canonical => 1 });
    my %g;
    $g{$_} = 1 for reverse sort keys %h;
    is($e->encode(\%h), $e->encode(\%g), 'canonical gives equal documents');
    my $plain = Steriol::Encoder->new({ no_shared_hashkeys => 1 })->encode([ { long_key => 1 }, { long_key => 2 } ]);
    unlike($plain, qr/\x2f/, 'no_shared_hashkeys writes no COPY');
    my $shared = encode_steriol([ { long_key => 1 }, { long_key => 2 } ]);
    ok(length $shared < length $plain, 'shared hash keys make the document shorter');

    my $doc = Steriol::Encoder->new->encode([1], { meta => 'data' });
    my $dec = Steriol::Decoder->new;
    my ($v, $hd) = $dec->decode_with_header($doc);
    is(show($v), show([1]), 'body with a header');
    is(show($hd), show({ meta => 'data' }), 'header');
    is(show($dec->decode_only_header($doc)), show({ meta => 'data' }), 'decode_only_header');
    is($dec->decode_only_header(encode_steriol(1)), undef, 'no header');

    is(looks_like_steriol(encode_steriol(1)), 1, 'looks_like_steriol');
    is(looks_like_steriol('=srl' . "\x07\x00\x01"), '', 'Sereal is not Steriol');
    is(looks_like_steriol(undef), '', 'undef is not Steriol');
    is(Steriol::Decoder->looks_like_steriol(encode_steriol([])), 1, 'as a class method');
}
{
    eval { Steriol::Encoder->new({ colour => 1 }) };
    like($@, qr/\ASteriol: unknown encoder option 'colour'/, 'unknown encoder option');
    eval { Steriol::Decoder->new({ snappy => 1 }) };
    like($@, qr/\ASteriol: unknown decoder option 'snappy'/, 'unknown decoder option');
    eval { encode_steriol(sub { 1 }) };
    like($@, qr/\ASteriol: cannot encode a CODE reference at \$data/, 'code refs are refused');
    eval { encode_steriol([ 1, { a => \*STDOUT } ]) };
    like($@, qr/\ASteriol: cannot encode a GLOB reference at \$data->\[1\]->\{a\}/, 'globs are refused, with the path');
    eval { encode_steriol(*STDOUT) };
    like($@, qr/\ASteriol: cannot encode a glob/, 'a glob value is refused');
}
{
    my $bad = "\x{D800}";
    eval { encode_steriol($bad) };
    like($@, qr/\ASteriol: a string with a surrogate/, 'surrogates are refused');
    my $high = do { no warnings; chr(0x110000) };
    eval { encode_steriol([$high]) };
    like($@, qr/above U\+10FFFF is not UTF-8 at \$data->\[0\]/, 'code points above U+10FFFF are refused');
}

# --- one run: a callback runs once, also when the call fails --------------------
package Counted {
    our ($freeze, $thaw, $destroy) = (0, 0, 0);
    sub new ($class) { bless { n => 1 }, $class }
    sub FREEZE ($self, $s) { $freeze++; ($self->{n}) }
    sub THAW ($class, $s, $n) { $thaw++; bless { n => $n }, $class }
    sub DESTROY ($self) { $destroy++ }
}
{
    my $o = Counted->new;
    local ($Counted::freeze, $Counted::thaw, $Counted::destroy) = (0, 0, 0);
    eval { Steriol::Encoder->new({ freeze_callbacks => 1 })->encode([ $o, $o, sub { 1 } ]) };
    like($@, qr/\ASteriol: cannot encode a CODE reference at \$data->\[2\]/, 'an encode error after a FREEZE');
    is($Counted::freeze, 1, 'FREEZE ran once');
    my $doc = Steriol::Encoder->new({ freeze_callbacks => 1 })->encode([ $o, $o ]);
    is($Counted::freeze, 2, 'FREEZE runs once per object, not per reference');
    $doc .= "\x01";    # one byte too many: an error after the THAW
    eval { Steriol::Decoder->new->decode($doc) };
    like($@, qr/\ASteriol: bytes after the root value/, 'a decode error after a THAW');
    is($Counted::thaw, 1, 'THAW ran once');
    is($Counted::destroy, 1, 'the thawed object was destroyed once');
}
{
    # a frozen object and a reference to a variable holding it
    my $o = Counted->new;
    my $v = $o;
    my $enc = Steriol::Encoder->new({ freeze_callbacks => 1 });
    for my $case ([ 'object first', [ $v, \$v, \$v ] ], [ 'reference first', [ \$v, $v, \$v ] ]) {
        my ($name, $data) = @$case;
        my $d = Steriol::Decoder->new->decode($enc->encode($data));
        my ($obj, $ref) = $name eq 'object first' ? @$d[ 0, 1 ] : @$d[ 1, 0 ];
        isa_ok($obj, 'Counted', "$name: the object");
        is(refaddr($$ref), refaddr($obj), "$name: the reference holds that object");
        is(refaddr($d->[2]), refaddr($ref), "$name: one variable");
    }
}

# --- hash order ------------------------------------------------------------
# A hash is written in the order of Perl's buckets, as Sereal writes it,
# whatever PERL_PERTURB_KEYS does to keys() (Hash::Util::bucket_array
# shows that order).
{
    require Hash::Util;
    my $bad = 0;
    for my $n (2 .. 80) {
        my %h = map { ("k$_" => 1) } 1 .. $n;
        my @want = map { ref ? @$_ : () } @{ (Hash::Util::bucket_array(\%h))[0] };
        my @got = encode_steriol(\%h, { no_shared_hashkeys => 1 }) =~ /[\x61-\x7f](k\d+)\x01/g;
        $bad++ unless "@got" eq "@want";
    }
    is($bad, 0, 'hashes are written in bucket order');
}

# Encoding a plain hash leaves a caller's each() where it was (both
# backends; magical, tied and Latin-1 key hashes in t/16-robust.t).
for my $o ({}, { canonical => 1 }, { freeze_callbacks => 1 }) {
    my %h = map { ("k$_" => [$_]) } 1 .. 200;
    my $n = 0;
    while (my ($k) = each %h) {
        last if ++$n > 400;
        encode_steriol(\%h, $o);
    }
    is($n, 200, 'each() goes on: ' . join('=', %$o));
}

# A scalar that is both a string and a number: its integer when the string
# is exactly the decimal text of its signed integer, else its string
# (bodies in hex; the same bytes as Sereal's for all but the dualvars).
{
    no warnings 'numeric';
    my $used  = sub ($s) { my $x = $s; my $y = $x + 0; $x };
    my $float = sub ($s) { my $x = $s; my $y = $x * 0.5; $x };
    my $both  = sub ($s) { my $x = $s; my $y = $x * 0.5; $y = $x | 0; $x };
    my $text  = sub ($s) { my $x = $s; utf8::upgrade($x); my $y = $x + 0; $x };
    my @cases = (
        [ '"42" used as a number',          $used->('42'),     '202a' ],
        [ '"-1" used as a number',          $used->('-1'),     '1f' ],
        [ '"12" text used as a number',     $text->('12'),     '0c' ],
        [ '"3" used as float and integer', $both->('3'),      '03' ],
        [ 'IV_MIN as a string, used',       $used->('-9223372036854775808'), '3c80808080808080808001' ],
        [ '42 used as a string',           do { my $x = 42; my $y = "$x"; $x }, '202a' ],
        [ '"042" used',                     $used->('042'),    '63303432' ],
        [ '" 42" used',                     $used->(' 42'),    '63203432' ],
        [ '"+5" used',                      $used->('+5'),     '622b35' ],
        [ '"-0" used',                      $used->('-0'),     '622d30' ],
        [ '"1e3" used',                     $used->('1e3'),    '63316533' ],
        [ '"42abc" used',                   $used->('42abc'),  '653432616263' ],
        [ '"1.5" used',                     $used->('1.5'),    '63312e35' ],
        [ '"3" used as a float',            $float->('3'),     '6133' ],
        [ 'UV_MAX as a string, used',       $used->('18446744073709551615'), '74' . unpack('H*', '18446744073709551615') ],
        [ 'dualvar(5, "5")',                dualvar(5, '5'),     '05' ],
        [ 'dualvar(5, "16")',               dualvar(5, '16'),    '623136' ],
        [ 'dualvar(5, "five")',             dualvar(5, 'five'),  '6466697665' ],
        [ 'dualvar(1.5, "123456789")',      dualvar(1.5, '123456789'), '69' . unpack('H*', '123456789') ],
    );
    for my $c (@cases) {
        my ($name, $v, $hex) = @$c;
        is(unpack('H*', substr(encode_steriol($v), 7)), $hex, "string and number: $name");
        is(decode_steriol(encode_steriol($v)), "$v", "string and number: $name: the string comes back");
    }
}

done_testing;
