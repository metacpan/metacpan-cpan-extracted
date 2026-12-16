#!/usr/bin/perl

# A FETCH run while the tie of a variable is cloned may untie that same
# variable.  The clone never reads the freed tie magic: it stops copying
# the magic, and the result is a plain copy.

use strict;
use warnings;
no warnings 'untie';

use Test::More tests => 5;
use Tie::Hash;
use Clone qw(clone);

{
    package RunOnFetch;
    our $on;    # set only around clone(): reading the copy runs FETCH too
    sub TIESCALAR { my ($class, $cb) = @_; bless { cb => $cb }, $class }
    sub FETCH     { $_[0]{cb}->() if $on; 'inner' }
}
{
    package Holder;
    sub TIESCALAR { my ($class, $held) = @_; bless [$held], $class }
    sub FETCH     { 'outer' }
}

# --- the tie object of a hash holds a scalar whose FETCH unties the hash ---
{
    my %h;
    tie my $trigger, 'RunOnFetch', sub { untie %h };
    tie %h, 'Tie::ExtraHash', \$trigger;

    $RunOnFetch::on = 1;
    my $copy = clone(\%h);
    $RunOnFetch::on = 0;
    is(ref $copy, 'HASH', 'hash untied by a FETCH: clone() returns a hash');
    ok(!tied %$copy, 'hash untied by a FETCH: the clone is not tied');
    ok(!tied %h, 'hash untied by a FETCH: the source is untied');
}

# --- the tie object of a scalar holds a scalar whose FETCH unties it ---
{
    my $x;
    tie my $trigger, 'RunOnFetch', sub { untie $x };
    tie $x, 'Holder', \$trigger;

    $RunOnFetch::on = 1;
    my $copy = clone([ \$x ]);
    $RunOnFetch::on = 0;
    is(${ $copy->[0] }, 'outer', 'scalar untied by a FETCH: value read before the untie');
    ok(!tied ${ $copy->[0] }, 'scalar untied by a FETCH: the clone is not tied');
}
