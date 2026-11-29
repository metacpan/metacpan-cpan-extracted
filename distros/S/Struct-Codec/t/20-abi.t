#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Struct::Codec ();

# The C ABI: the table has a stable address, the selftest drives a structure
# through every entry in C and produces the same bytes the Perl surface does
# for the same data, and the provider config points a consumer at the
# installed header.

my $p = Struct::Codec::_abi_ptr();
ok($p, '_abi_ptr returns a non-zero address');
is($p, Struct::Codec::_abi_ptr(), 'and the same one every call');
like($p, qr/^\d+$/, 'and an unsigned integer: where the loader maps the object decides the sign bit');

# ---- the selftest ---------------------------------------------------------
# A structure built in C goes through every entry of the table; each answer
# comes back to be checked here (see sc_abi_selftest).
use B ();
use Scalar::Util qw(refaddr);
sub flags { B::svref_2object(\$_[0])->FLAGS }

my $r = Struct::Codec::_abi_selftest();
is(ref $r, 'HASH', 'the selftest hands back what the table answered');
is(B::svref_2object($r)->REFCNT, 1, '...in a hash held once, by us');
my $data = $r->{data};

# 1: the version
cmp_ok($r->{version}, '>=', 1, 'the table is at least the version this was built against');

# 2: encode gives bytes with the header
my $bytes = $r->{bytes};
ok(defined $bytes && length $bytes, 'encode through the table gives bytes');
ok(!utf8::is_utf8($bytes), '...which are bytes');
is(substr($bytes, 0, 3), "S1\x08", '...with the header');

# The second opinion: the Perl surface does not go through the table, so it
# cannot be wrong in the same direction as a table that is self-consistently
# wrong.
is($bytes, Struct::Codec::struct_encode($data),
   'the bytes the C side produced equal the Perl surface\'s for the same structure');
is_deeply(Struct::Codec::struct_decode($bytes), $data, 'and decode back to it');

# 3 to 9: decode through the table gives the structure back, field by field
{
    my $o = $r->{decoded};
    is(ref $o, 'HASH', 'decode through the table gives the hash back');
    is_deeply([ sort keys %$o ], [ sort qw(s u n big f w un a a2 obj) ], '...with its ten keys');
    is($o->{s}, 'hello', 'a string is a string');
    ok(!utf8::is_utf8($o->{s}), '...and bytes stay bytes');
    ok(utf8::is_utf8($o->{u}) && $o->{u} eq "caf\x{e9}", 'a utf8 string keeps its flag');
    is($o->{n}, -5, 'a negative integer');
    ok(flags($o->{n}) & B::SVf_IOK, '...is an integer');
    is($o->{big}, ~0, 'a UV that does not fit an IV');
    ok(flags($o->{big}) & B::SVf_IVisUV, '...is unsigned');
    is($o->{f}, 1.5, 'a float');
    ok(flags($o->{f}) & B::SVf_NOK, '...is a float');
    ok($o->{w} == 1/3, 'a float no double holds, carried intact');
    ok(!defined $o->{un}, 'undef');
    is(refaddr($o->{a}), refaddr($o->{a2}), 'a and a2 share ONE referent');
    is_deeply($o->{a}, [1, 'two'], '...the array');
    is(ref $o->{obj}, 'Struct::Codec::SelfTest', 'the object is blessed into its class');
    is($o->{obj}{k}, 7, '...with its contents');
}

# 10 to 12: encode_to into caller memory
is($r->{short_got}, 0, 'encode_to refuses a buffer one byte short');
is($r->{short_need}, length $bytes, '...and reports what it needed');
is($r->{exact_got}, length $bytes, 'fills one exactly big enough');
is($r->{exact_need}, length $bytes, '...and says so');
is($r->{exact}, $bytes, '...with the same bytes encode gave');
is($r->{tiny_got}, 4, 'a tiny value fits a tiny buffer, and need may be NULL');
is($r->{tiny}, "S1\x08\x05", '...as the header and one byte');

# And the structure really is the one the checks describe.
is(ref $data, 'HASH', 'the selftest built a hash');
is($data->{s}, 'hello', 'with the string the checks look for');
is($data->{a}, $data->{a2}, 'and the shared referent they assert');
is(ref $data->{obj}, 'Struct::Codec::SelfTest', 'and the object');
ok($data->{w} == 1/3, 'and the float no double holds, which the table carried intact');

# ---- the two ends of the version -----------------------------------------
# Unchanged by the 0.02 float fix: that added a tag to the format, and the
# table's entries and their signatures are what this number describes.
is(Struct::Codec::_abi_version(), 1, 'the table is at version 1');

{
    require Struct::Codec::Install::Files;
    no warnings 'once';
    my $core = $Struct::Codec::Install::Files::CORE;
    ok(defined $core && -d $core, 'Install::Files records where the header went')
        or diag 'CORE: ' . ($core // 'undef');

    my $h = defined $core ? "$core/sc_abi.h" : undef;
    ok(defined $h && -f $h, 'and sc_abi.h is there for a consumer to include');

    my $header;
    if (defined $h && open my $fh, '<', $h) {
        while (<$fh>) { $header = $1, last if /^\#define\s+SC_ABI_VERSION\s+(\d+)/ }
        close $fh;
    }
    is($header, Struct::Codec::_abi_version(),
       'the installed header and the compiled table name the same ABI version');

    # ---- what a consumer is promised ---------------------------------------
    SKIP: {
        skip 'no installed header to read', 2 unless defined $h && -f $h;
        open my $fh, '<', $h or skip "cannot read the header: $!", 2;
        my (@members, $in);
        while (<$fh>) {
            $in = 1 if /^typedef struct sc_abi \{/;
            next unless $in;
            last if /^\} sc_abi;/;
            push @members, $1 if /\(\s*\*(\w+)\s*\)\s*\(/;
        }
        close $fh;
        is_deeply(\@members, [qw(encode encode_to decode)],
                  'the entries are in the order version 1 publishes them');

        my %trap = map { $_ => 1 } qw(
            open close read write stat link unlink send recv socket select
            time exit abort malloc calloc realloc free getpid kill access
            chmod dup lseek rename mkdir chdir rmdir opendir readdir
        );
        is_deeply([grep { $trap{$_} } @members], [],
                  'and none of them is a name XSUB.h turns into a macro');
    }
}

done_testing;
