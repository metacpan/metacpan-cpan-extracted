#!/usr/bin/perl

# Test cloning objects that rely on XS-backed opaque data
# (GH #16). Math::BigInt::GMP keeps its mpz_t in PERL_MAGIC_ext ('~').
# Clone leaves extension magic off the clone: the clone is safe to free
# and fails cleanly when used; the original keeps working.
#
# NOTE: uses SKIP blocks instead of subtest to avoid Test2::API::Context
# global destruction warnings on older Perls (GH #78).

use strict;
use warnings;
use Test::More;
use Clone qw(clone);
use Scalar::Util qw(refaddr);
use POSIX ();

# --- Control tests: Clone handles Regexp and basic blessed refs fine ---

{
    my $pattern = 'foo\d+bar';
    my $re = qr/$pattern/i;
    my $cloned = clone($re);

    is(ref($cloned), 'Regexp', 'cloned regexp has correct type');
    ok('FOO42BAR' =~ $cloned, 'cloned regexp matches correctly');
    ok('baz' !~ $cloned, 'cloned regexp rejects non-matches');
}

# --- Math::BigInt with pure Perl backend (control - should work) ---

SKIP: {
    eval { require Math::BigInt };
    skip 'Math::BigInt not available', 5 if $@;

    # Force Calc backend (pure Perl) to ensure no GMP interference
    Math::BigInt->import(lib => 'Calc');

    my $orig = Math::BigInt->new('12345678901234567890');
    my $cloned = clone($orig);

    isnt(refaddr($cloned), refaddr($orig), 'cloned BigInt is a different reference');
    is(ref($cloned), ref($orig), 'cloned BigInt has same class');
    is($cloned->bstr(), '12345678901234567890', 'cloned BigInt has correct value');

    # Mutating clone should not affect original
    $cloned->badd(1);
    is($orig->bstr(), '12345678901234567890', 'original unchanged after mutating clone');
    is($cloned->bstr(), '12345678901234567891', 'clone reflects mutation');
}

# --- Math::BigInt / Math::BigFloat with the GMP backend ---
# Runs in a child perl: the backend must load before anything pins Calc,
# and a memory error then reports as a failed test.

SKIP: {
    eval { require Math::BigInt::GMP; 1 }
        or skip 'Math::BigInt::GMP not available', 4;
    require Config;
    skip 'no fork on this platform', 4 unless $Config::Config{d_fork};

    my @inc = map { "-I$_" } grep { !ref } @INC;
    my $prog = q{
        use strict; use warnings; use Clone qw(clone); use B;
        $| = 1;
        my ($int, $flt) = eval q{
            package CloneTestGMP;
            use Math::BigInt lib => 'GMP';
            use Math::BigFloat lib => 'GMP';
            (Math::BigInt->new('42'), Math::BigFloat->new('3.14159'));
        } or die $@;
        print "lib=", Math::BigInt->config()->{lib}, "\n";
        for my $orig ($int, $flt) {
            my $c = eval { clone($orig) };
            print "clone=", ($@ ? "died" : "ok"), " class=", ref($c), "\n";
            my $v = eval { $c->bstr };
            print "use=", (defined $v ? "value:$v" : "croak"), "\n";
            undef $c;
            my @spray = map { "S" x 48 } 1 .. 200;
            print "orig=", $orig->bstr, "\n";
        }
    };
    my $pid = open(my $fh, '-|');
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        open(STDERR, '>&', \*STDOUT);
        exec($^X, @inc, '-e', $prog) or POSIX::_exit(99);
    }
    my $out = do { local $/; <$fh> };
    close $fh;
    my $st = $?;
    skip 'GMP backend not active in the child', 4
        unless $out =~ /^lib=Math::BigInt::GMP$/m;

    is($st, 0, 'GMP: cloning and freeing the clones exits cleanly')
        or diag $out;
    like($out, qr/^clone=ok class=Math::BigInt\nuse=(?:croak|value:42)\norig=42$/m,
         'GMP BigInt: clone() succeeds and the original keeps its value');
    like($out, qr/^clone=ok class=Math::BigFloat\nuse=(?:croak|value:3\.14159)\norig=3\.14159$/m,
         'GMP BigFloat: clone() succeeds and the original keeps its value');
    unlike($out, qr/WARN|free|corrupt/i, 'GMP: no memory warnings');
}

done_testing();
