#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Tie::Scalar;
use Struct::Codec qw(struct_encode struct_decode);

# A POINTER OBJECT: a blessed integer in a class with an XS DESTROY, the shape
# of a handle to C memory. Refused on encode (or dropped under strip_pointers)
# and on decode before the bless. The XS DESTROY here is Struct::Codec::import,
# which does nothing with one argument.

my %destroyed;
{
    no warnings 'once';
    package Handle;
    sub new { my ($class, $addr) = @_; my $p = $addr; bless \$p, $class }
    *DESTROY = \&Struct::Codec::import;
    package Handle::Sub;
    our @ISA = ('Handle');
    package Plain;
    sub new { my ($class, $addr) = @_; my $p = $addr; bless \$p, $class }
    package Counted;
    sub new { my ($class, $addr) = @_; my $p = $addr; bless \$p, $class }
    sub DESTROY { $destroyed{Counted}++ }
}

sub rt { struct_decode(struct_encode(@_)) }

# The error a call dies with, or '' if it lives.
sub err_of {
    my ($code) = @_;
    local $@;
    return eval { $code->(); 1 } ? '' : $@;
}

# ---- refused on encode, and the message names the class ------------------------
{
    my $h = Handle->new(0x1234);
    my $err = err_of(sub { struct_encode($h) });
    like($err, qr/^Struct::Codec: cannot encode a Handle object that holds a pointer \(strip_pointers => 1 drops it\)/,
         'a blessed integer in a class with an XS DESTROY is refused');

    $err = err_of(sub { struct_encode({ deep => [ 1, { h => $h } ] }) });
    like($err, qr/cannot encode a Handle object/, 'refused deep in a structure');

    $err = err_of(sub { struct_encode(Handle::Sub->new(1)) });
    like($err, qr/cannot encode a Handle::Sub object/, 'an inherited DESTROY counts');

    # ~0 and not a literal, because an address is only ever as wide as a
    # pointer: where ivsize is 4, 2**40 is no integer at all but an NV, and an
    # NV is not an address. Asking for one there asked for a refusal that
    # should not come.
    my $big = ~0;
    $err = err_of(sub { struct_encode(Handle->new($big)) });
    like($err, qr/holds a pointer/, 'the widest integer a pointer could be is refused');

    my $f = do { my $v = 2**70; bless \$v, 'Handle' };
    is(${ rt($f) }, 2**70, 'a float is no address, so it stays data');

    # Printing an integer leaves the digits in the same scalar, and before
    # 5.36 perl marks them public POK, so POK alone cannot say "string".
    my $d = do {
        my $v = 7;
        my $printed = "$v";                 # caches the digits
        bless \$v, 'Handle';
    };
    $err = err_of(sub { struct_encode($d) });
    like($err, qr/holds a pointer/, 'an address that has been printed is still an address');

    # The shape that pays for it, on every perl: a decimal string that has
    # been used as a number has the flags and the bytes of a printed integer.
    my $n = do {
        my $v = "7";
        my $sum = $v + 0;                   # IOK beside the POK
        bless \$v, 'Handle';
    };
    $err = err_of(sub { struct_encode($n) });
    like($err, qr/holds a pointer/, 'a decimal string used as a number is refused with it');

    my $w = do {
        my $v = " 7";
        my $sum = $v + 0;
        bless \$v, 'Handle';
    };
    is(${ rt($w) }, " 7", 'a string that spells anything else is data');

    is(struct_decode(struct_encode(5)), 5, 'a refusal leaves the next call unaffected');

    # digits used as a number that spell the widest UV: still an address
    my $uv = do {
        my $v = "18446744073709551615";
        my $sum = $v + 0;                   # IOK, unsigned, beside the POK
        bless \$v, 'Handle';
    };
    SKIP: {
        skip 'a UV of 64 bits', 1 unless ~0 == 18446744073709551615;
        $err = err_of(sub { struct_encode($uv) });
        like($err, qr/holds a pointer/, 'an unsigned address spelled out is still an address');
    }

    # a dualvar whose string is not its integer's digits is a string
    require Scalar::Util;
    my $dv = do {
        my $v = Scalar::Util::dualvar(7, "8");
        bless \$v, 'Handle';
    };
    is(${ rt($dv) }, "8", 'a dualvar whose string is not its integer is data, and its string wins');

    # an integer with a float cached beside it goes out as the integer, so it
    # is refused as one
    my $fi = do {
        my $v = 2.0;
        my @list = (1, 2, 3);
        my $elem = $list[$v];               # used as an index: IOK beside the NOK
        bless \$v, 'Handle';
    };
    $err = err_of(sub { struct_encode($fi) });
    like($err, qr/holds a pointer/, 'an integer with a float cached beside it is refused on encode');
    my $addr = do {
        my $v = 0x7f00_1234;
        my $half = $v / 2;                  # NOK beside the IOK
        bless \$v, 'Handle';
    };
    $err = err_of(sub { struct_encode($addr) });
    like($err, qr/holds a pointer/, 'and so is an address that has been divided');
    is_deeply(struct_decode(struct_encode([$fi], strip_pointers => 1)), [undef],
              'strip_pointers drops it like any other');
}

# ---- what is NOT a pointer object round-trips as before ------------------------
{
    my $p = Plain->new(0x1234);
    my $o = rt($p);
    is(ref $o, 'Plain', 'a blessed integer in a class with no DESTROY comes back');
    is($$o, 0x1234, '  with its integer');

    my $c = Counted->new(0x1234);
    $o = rt($c);
    is(ref $o, 'Counted', 'a blessed integer in a class with a Perl DESTROY comes back');
    is($$o, 0x1234, '  with its integer');
    undef $o;
    is($destroyed{Counted}, 1, '  and its DESTROY ran on the copy, as any DESTROY does');

    tie my $t, 'Tie::StdScalar', 7;
    my $tt = rt(\$t);
    is(ref tied($$tt), 'Tie::StdScalar', 'a scalar tied through Tie::StdScalar is still tied');
    is($$tt, 7, '  and still answers: its tie object is a blessed integer with a Perl DESTROY');

    my $s = do { my $v = "0x1234"; bless \$v, 'Handle' };
    is(${ rt($s) }, "0x1234", 'a blessed string in a class with an XS DESTROY is data');
    my $f = do { my $v = 1.5; bless \$v, 'Handle' };
    is(${ rt($f) }, 1.5, 'a blessed float is data');
    my $r = do { my $v = [1]; bless \$v, 'Handle' };
    is_deeply(${ rt($r) }, [1], 'a blessed reference is data');
    my $u = do { my $v; bless \$v, 'Handle' };
    ok(!defined ${ rt($u) }, 'a blessed undef is data');
    my $hv = bless { fd => 3 }, 'Handle';
    is(rt($hv)->{fd}, 3, 'a blessed hash holding an integer is data');
    my $av = bless [3], 'Handle';
    is(rt($av)->[0], 3, 'a blessed array holding an integer is data');
    my $gv = bless \*STDERR, 'Handle';
    my $g = rt($gv);
    is(ref $g, 'Handle', 'a blessed glob is data');
    is(*{$g}{NAME}, 'STDERR', '  and is the glob it was');
}

# ---- strip_pointers => 1 writes undef in its place -------------------------------
{
    my $h = Handle->new(0x1234);
    my $in = { a => 1, h => $h, list => [ $h, 2, $h ], nest => { h => $h } };
    my $out = rt($in, strip_pointers => 1);
    is_deeply($out, { a => 1, h => undef, list => [ undef, 2, undef ], nest => { h => undef } },
              'every reference to the pointer object is undef, the rest intact');
    ok(!defined rt($h, strip_pointers => 1), 'a pointer object at the root is undef');

    my $err = err_of(sub { struct_encode($in, strip_pointers => 0) });
    like($err, qr/holds a pointer/, 'strip_pointers => 0 is the default');

    $err = err_of(sub { struct_encode($in, strip_pointers => 0, strip_pointers => 1) });
    is($err, '', 'the last value of a repeated option wins');

    my $bytes = struct_encode($in, strip_pointers => 1);
    my $same  = struct_encode({ a => 1, h => undef, list => [ undef, 2, undef ], nest => { h => undef } });
    is(length $bytes, length $same, 'the stripped stream is the size of one written with undef');

    is(Struct::Codec::encode($h, strip_pointers => 1), struct_encode(undef),
       'encode under the short name takes the option too');
}

# ---- the options are checked ------------------------------------------------------
{
    my $err = err_of(sub { struct_encode(1, strip_pointers => 1, bogus => 1) });
    like($err, qr/^Struct::Codec: unknown option 'bogus'/, 'an unknown option is an error');
    $err = err_of(sub { struct_encode(1, 'strip_pointers') });
    like($err, qr/^Struct::Codec: options come in pairs/, 'an odd option list is an error');
    # a name the length of a real one is still compared byte for byte
    $err = err_of(sub { struct_encode(1, strip_pointerz => 1) });
    like($err, qr/^Struct::Codec: unknown option 'strip_pointerz'/, 'a misspelling the length of strip_pointers is unknown');
    $err = err_of(sub { struct_encode(1, canonicaL => 1) });
    like($err, qr/^Struct::Codec: unknown option 'canonicaL'/, 'and one the length of canonical');
    is(struct_decode(struct_encode(5)), 5, 'no options is still fine');
}

# ---- refused on decode, before the bless ----------------------------------------
# A stream written before the class had its XS DESTROY: refused on decode.
{
    my $late = do { my $v = 0xBEEF; bless \$v, 'Late' };
    my $bytes = struct_encode({ k => $late, after => 'still here' });
    my $ok = struct_decode($bytes);
    is(ref $ok->{k}, 'Late', 'without a DESTROY the class decodes');
    undef $ok;

    no strict 'refs';
    *{'Late::DESTROY'} = \&Struct::Codec::import;
    my $err = err_of(sub { struct_decode($bytes) });
    like($err, qr/^Struct::Codec: a Late object that holds a pointer at byte \d+/,
         'the same stream is refused once the class has an XS DESTROY');
    is(struct_decode(struct_encode('next')), 'next', 'and the decoder is intact after it');
}

# ---- a real one --------------------------------------------------------------------
SKIP: {
    skip 'Compress::Raw::Zlib not available', 3 unless eval { require Compress::Raw::Zlib; 1 };
    my ($z, $st) = Compress::Raw::Zlib::Inflate->new;
    skip 'no inflate stream', 3 unless $z;
    like(ref $z, qr/^Compress::Raw::Zlib::/, 'an inflate stream is a blessed scalar');
    my $err = err_of(sub { struct_encode({ gz => $z }) });
    like($err, qr/cannot encode a Compress::Raw::Zlib::inflateStream object that holds a pointer/,
         'and is refused by name');
    my $out = rt({ gz => $z, body => 'x' }, strip_pointers => 1);
    is_deeply($out, { gz => undef, body => 'x' }, 'or dropped, leaving the rest');
}

done_testing;
