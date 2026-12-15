#!/usr/bin/perl

# Perl-internal magic must not be copied to a clone: the overload table
# of a package stash, and the regdata magic of @-, @+ and @{^CAPTURE}.
# Each case runs in a child perl so a crash reports as a failure.

use strict;
use warnings;
use Test::More;
use Clone qw(clone);
use Config;
use POSIX ();

my @inc = map { "-I$_" } grep { !ref } @INC;

# Runs $code in a child perl with Clone loaded; returns (exit status,
# output).  Any warning in the child is printed as "WARN: ...".
sub run_child {
    my ($code) = @_;
    my $prog = 'use strict; use warnings; use Clone qw(clone);'
             . ' $SIG{__WARN__} = sub { print "WARN: $_[0]" };'
             . $code;
    my $out = '';
    my $pid = open(my $fh, '-|');
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        open(STDERR, '>&', \*STDOUT);
        exec($^X, @inc, '-e', $prog) or POSIX::_exit(99);
    }
    local $/;
    $out = <$fh>;
    close $fh;
    return ($?, defined $out ? $out : '');
}

SKIP: {
    skip 'no fork on this platform', 7 unless $Config{d_fork};

    my ($st, $out) = run_child(q{
        "abc" =~ /(b)/;
        my $c = clone(\@-);
        print "minus=@$c\n";
    });
    is($st, 0, 'clone(\@-) exits cleanly');
    like($out, qr/^minus=1 1$/m, 'clone(\@-) holds the match offsets');

    ($st, $out) = run_child(q{
        "abc" =~ /(b)/;
        my $c = clone(\@+);
        print "plus=@$c\n";
    });
    is($st, 0, 'clone(\@+) exits cleanly');
    like($out, qr/^plus=2 2$/m, 'clone(\@+) holds the match ends');

    ($st, $out) = run_child(q{
        package Foo;
        use overload '""' => sub { "Foo!" }, '+' => sub { 42 }, fallback => 1;
        package main;
        my $o = bless {}, 'Foo';
        my $s = "$o";
        for (1 .. 5) { my $c = clone(\%Foo::); }
        my @spray = map { [$_] } 1 .. 5000;
        my $p = bless {}, 'Foo';
        print "str=$o,$p\n";
        print "add=", $p + 1, "\n";
    });
    is($st, 0, 'cloning an overloaded stash in a loop exits cleanly');
    unlike($out, qr/WARN/, 'no warning (no unreferenced scalar freed)')
        or diag $out;
    like($out, qr/^str=Foo!,Foo!\nadd=42$/m, 'overload dispatch still works after the clones');
}

SKIP: {
    skip '@{^CAPTURE} needs perl 5.26', 2 if $] < 5.026;
    skip 'no fork on this platform', 2 unless $Config{d_fork};

    my ($st, $out) = run_child(q{
        "abc" =~ /(a)(b)/;
        my $c = clone(\@{^CAPTURE});
        my $h = clone(\%{^CAPTURE});
        print "capture=@$c\n";
    });
    is($st, 0, 'clone(\@{^CAPTURE}) and clone(\%{^CAPTURE}) exit cleanly');
    like($out, qr/^capture=a b$/m, 'clone(\@{^CAPTURE}) holds the captures');
}

done_testing;
