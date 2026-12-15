#!/usr/bin/perl

# A cloned qr// stays usable after the original qr and the sub that
# compiled it are freed (on perl < 5.11 the regexp hangs off qr magic).
# Runs in a child perl so a crash fails the test.

use strict;
use warnings;
use Test::More;
use Config;
use POSIX ();
use Clone qw(clone);

plan skip_all => 'no fork on this platform' unless $Config{d_fork};

my @inc = map { "-I$_" } grep { !ref } @INC;

my $prog = q{
    use strict; use warnings; use Clone qw(clone);
    $| = 1;
    $SIG{__WARN__} = sub { print "WARN: $_[0]" };
    my $code = eval 'sub { qr/(a+)(b+)c/ }' or die $@;
    my $q = $code->();
    my @clones = map { clone($q) } 1 .. 3;
    my $nested = clone({ re => $q, list => [$q] });
    undef $q;
    undef $code;
    my @spray = map { [ $_ x 50 ] } 1 .. 2000;
    my $ok = 0;
    for my $re (@clones, $nested->{re}, $nested->{list}[0]) {
        for (1 .. 200) { $ok++ if "xxaaabbbcc" =~ $re && $1 eq 'aaa' && $2 eq 'bbb' }
    }
    print "matches=$ok\n";
    @clones = ();
    undef $nested;
    print "freed\n";
};

my $pid = open(my $fh, '-|');
die "fork: $!" unless defined $pid;
if (!$pid) {
    open(STDERR, '>&', \*STDOUT);
    exec($^X, @inc, '-e', $prog) or POSIX::_exit(99);
}
my $out = do { local $/; <$fh> };
close $fh;

is($?, 0, 'cloned qr// survives freeing the original and its sub')
    or diag $out;
like($out, qr/^matches=1000\nfreed$/m, 'every clone matches with the right captures')
    or diag $out;
unlike($out, qr/WARN/, 'no warnings') or diag $out;

# In-process: clones of a live qr// match and free cleanly.
{
    my $q = qr/x(\d+)y/i;
    my $c = clone($q);
    is(ref $c, 'Regexp', 'clone of qr// is a Regexp');
    ok("aX42Yb" =~ $c && $1 eq '42', 'clone of qr// matches');
    undef $c for 1 .. 2;
    ok("x7y" =~ $q && $1 eq '7', 'original qr// still matches after the clone is freed');
}

done_testing;
