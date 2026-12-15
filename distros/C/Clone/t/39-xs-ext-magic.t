#!/usr/bin/perl

# Extension magic ('~', opaque XS data) is left off the clone: an
# HTTP::XSHeaders clone is safe to use and free, the original intact.
# Skipped without HTTP::XSHeaders; cases run in a child perl.

use strict;
use warnings;
use Test::More;
use Config;
use POSIX ();

eval { require HTTP::XSHeaders; 1 }
    or plan skip_all => 'HTTP::XSHeaders not installed';
plan skip_all => 'no fork on this platform' unless $Config{d_fork};

my @inc = map { "-I$_" } grep { !ref } @INC;

# Runs $code in a child perl with Clone and HTTP::XSHeaders loaded;
# returns (exit status, output).
sub run_child {
    my ($code) = @_;
    my $prog = 'use strict; use warnings; use Clone qw(clone); use B;'
             . ' use HTTP::XSHeaders; $| = 1;'
             . ' $SIG{__WARN__} = sub { print "WARN: $_[0]" };'
             . $code;
    my $pid = open(my $fh, '-|');
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        open(STDERR, '>&', \*STDOUT);
        exec($^X, @inc, '-e', $prog) or POSIX::_exit(99);
    }
    local $/;
    my $out = <$fh>;
    close $fh;
    return ($?, defined $out ? $out : '');
}

my ($st, $out) = run_child(q{
    my $h = HTTP::XSHeaders->new(A => 'original');
    my $c = clone($h);
    my $t = '';
    for (my $mg = B::svref_2object($c)->MAGIC; $mg; $mg = $mg->MOREMAGIC) {
        $t .= $mg->TYPE;
    }
    print "clone magic=[$t] class=", ref($c), "\n";
    eval { $c->header(A => 'changed') };
    print "clone use=", ($@ ? 'croak' : 'ok'), "\n";
    print "orig=", $h->header('A'), "\n";
    undef $c;
    my @spray = map { 'S' x 48 } 1 .. 200;
    print "orig after free=", $h->header('A'), "\n";
});
is($st, 0, 'cloning and freeing an XS extension object exits cleanly')
    or diag $out;
like($out, qr/^clone magic=\[\] class=HTTP::XSHeaders$/m,
     'the clone carries no extension magic and keeps its class');
like($out, qr/^orig=original\norig after free=original$/m,
     'the original keeps its own data after the clone is used and freed')
    or diag $out;
unlike($out, qr/WARN/, 'no warnings') or diag $out;

# Repeated clones inside a structure.
($st, $out) = run_child(q{
    my $h = HTTP::XSHeaders->new(X => 1);
    for (1 .. 20) { my $c = clone({ headers => $h, list => [$h, $h] }); }
    my @spray = map { 'S' x 48 } 1 .. 500;
    print "x=", $h->header('X'), "\n";
});
is($st, 0, 'repeated clones of a structure holding the object exit cleanly')
    or diag $out;
like($out, qr/^x=1$/m, 'the original is intact after repeated clones');

done_testing;
