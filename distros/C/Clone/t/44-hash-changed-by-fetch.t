#!/usr/bin/perl

# A FETCH run while a hash is cloned may clear, refill or re-list that
# same hash.  The clone keeps every entry under its own key, never reads
# a freed key or entry, and always returns.

use strict;
use warnings;

use Test::More tests => 13;
use Tie::Hash;
use Clone qw(clone);

# Enough nesting levels to reach the iterative path on every platform,
# as in t/34-element-store-parity.t.
my $is_limited = ($^O eq 'MSWin32' || $^O eq 'cygwin');
my $DEPTH      = $is_limited ? 1200 : 2200;

local $SIG{ALRM} = sub { die "clone() did not return\n" };

# --- FETCH replaces the contents of the hash being cloned ---
{
    package Reload;
    our $on;    # set only around clone(): reading the copy runs FETCH too
    sub TIESCALAR { my ($class, $h) = @_; bless { h => $h }, $class }
    sub FETCH     { %{ $_[0]{h} } = (id => 7, name => 'Ann') if $on; 'loaded' }
}
for my $len (16, 200_000) {
    # Built at run time, so no other copy keeps the shared key alive.
    my $key = join '', map { chr(97 + $_ % 26) } 1 .. $len;
    my $h = {};
    tie $h->{$key}, 'Reload', $h;

    $Reload::on = 1;
    my $copy = clone($h);
    $Reload::on = 0;
    is_deeply([ keys %$copy ], [$key], "replaced hash, $len-byte key: own key kept");
    is($copy->{$key}, 'loaded', "replaced hash, $len-byte key: own value kept");
}

# --- FETCH deletes its own entry and lists the hash ---
{
    package DropSelf;
    our $on;    # set only around clone(): reading the copy runs FETCH too
    sub TIESCALAR { my ($class, $h, $k) = @_; bless { h => $h, k => $k }, $class }
    sub FETCH {
        my $s = shift;
        if ($on) { delete $s->{h}{ $s->{k} }; my @k = keys %{ $s->{h} } }
        'gone';
    }
}
{
    my $h = { map { ("plain$_" => $_) } 1 .. 5 };
    my @tied = map { 'tied' . join('', map { chr(97 + $_) } 0 .. 20) . $_ } 1 .. 5;
    tie $h->{$_}, 'DropSelf', $h, $_ for @tied;

    $DropSelf::on = 1;
    my $copy = clone($h);
    $DropSelf::on = 0;
    is_deeply([ sort keys %$copy ], [ sort((map { "plain$_" } 1 .. 5), @tied) ],
        'entries deleted by FETCH: every key kept');
    is(scalar(grep { $copy->{$_} eq 'gone' } @tied), 5,
        'entries deleted by FETCH: every value kept');
}

# --- FETCH advances the iterator with each() ---
{
    package Stepper;
    sub TIESCALAR { my ($class, $h) = @_; bless { h => $h }, $class }
    sub FETCH     { my @kv = each %{ $_[0]{h} }; 'stepped' }
}
{
    my $h = { map { ("k$_" => $_) } 1 .. 20 };
    tie $h->{tied}, 'Stepper', $h;

    my $copy = clone($h);
    is(scalar(keys %$copy), 21, 'each() in FETCH: no entry skipped');
}

# --- FETCH deletes the entry whose value is being cloned ---
{
    package DropParent;
    sub TIESCALAR { bless {}, shift }
    sub FETCH     { delete $main::outer->{a}; my @junk = map { [$_] } 1 .. 200; 'v' }
}
{
    our $outer = { a => { t => undef, u => [1], v => [2] }, b => 1 };
    tie $outer->{a}{t}, 'DropParent';

    my $copy = clone($outer);
    is_deeply([ sort keys %$copy ], [qw(a b)], 'value deleted under its clone: keys kept');
    is_deeply([ sort keys %{ $copy->{a} } ], [qw(t u v)],
        'value deleted under its clone: value cloned whole');
    $outer = undef;
}

# The two cases below loop forever when broken; alarm cannot interrupt
# that on Win32, so they are skipped there.
SKIP: {
skip 'alarm cannot stop a runaway clone on Win32', 4 if $^O eq 'MSWin32';

# --- past MAX_DEPTH: FETCH resets the iterator with keys() ---
{
    package Etag;
    sub TIESCALAR { my ($class, $h) = @_; bless { h => $h }, $class }
    sub FETCH     { my @k = keys %{ $_[0]{h} }; scalar @k }
}
{
    my $node;
    for (1 .. $DEPTH) {
        my $h = { next => $node };
        tie $h->{etag}, 'Etag', $h;
        $node = $h;
    }

    alarm 20;
    my $copy = eval { clone($node) };
    alarm 0;
    is($@, '', 'keys() in FETCH past MAX_DEPTH: clone() returns');

    my $n = 0;
    for (my $c = $copy; $c; $c = $c->{next}) { $n++ }
    is($n, $DEPTH, 'keys() in FETCH past MAX_DEPTH: every node cloned');
}

# --- past MAX_DEPTH: a tied hash whose FETCH lists the hash ---
{
    package Listing;
    our @ISA = ('Tie::StdHash');
    our ($outer, $busy);
    sub FETCH {
        my ($self, $key) = @_;
        unless ($busy) { local $busy = 1; my @all = keys %$outer }
        $self->{$key};
    }
}
{
    tie my %record, 'Listing';
    %record = map { ("key$_" => "v$_") } 1 .. 4;
    $Listing::outer = \%record;

    my $deep = \%record;
    $deep = [$deep] for 1 .. $DEPTH;
    alarm 20;
    my $copy = eval { clone($deep) };
    alarm 0;
    is($@, '', 'tied hash listed by FETCH past MAX_DEPTH: clone() returns');

    $copy = $copy->[0] for 1 .. $DEPTH;
    is(join(',', map { "$_=$copy->{$_}" } sort keys %$copy),
        'key1=v1,key2=v2,key3=v3,key4=v4',
        'tied hash listed by FETCH past MAX_DEPTH: pairs kept');
    $Listing::outer = undef;
}
}
