#!/usr/bin/perl

# An element of a threads::shared array or hash is a proxy that writes
# through to the shared data.  clone() copies the element's value and
# clones what it refers to, on both sides of MAX_DEPTH: no write to the
# clone reaches the shared original, and the clone outlives its source.
#
# NOTE: bare blocks instead of subtest, as in t/16-threads-shared.t (GH #78).

use strict;
use warnings;

# threads must be loaded before Test::More.
my $has_shared;
BEGIN {
    $has_shared = eval {
        require Config;
        die "no ithreads\n" unless $Config::Config{useithreads};
        require threads;
        threads->import;
        require threads::shared;
        threads::shared->VERSION(1.21);    # shared_clone(), see t/16 (GH #161)
        threads::shared->import;
        1;
    };
}

use Test::More;
use Clone qw(clone);

plan skip_all => 'needs threads and threads::shared 1.21+' unless $has_shared;

# Enough nesting levels to reach the iterative path on every platform.
my $DEPTH = ($^O eq 'MSWin32' || $^O eq 'cygwin') ? 1200 : 2200;

$Clone::WARN = 0;

sub not_shared { !defined threads::shared::is_shared($_[0]) }

sub wrap   { my ($x) = @_; $x = [$x] for 1 .. $DEPTH; $x }
sub unwrap { my ($x) = @_; $x = $x->[0] for 1 .. $DEPTH; $x }

# Containers held in a shared array.
{
    my $users = shared_clone([ { role => 'user' }, [1], bless({ n => 1 }, 'My::Rec') ]);

    my $copy = clone($users);
    ok(not_shared($copy->[0]), 'hash in a shared array: clone is not shared');
    is(ref($copy->[2]), 'My::Rec', 'object in a shared array keeps its class');
    $copy->[0]{role} = 'admin';
    $copy->[1][0]    = 2;
    $copy->[2]{n}    = 2;
    is($users->[0]{role}, 'user', 'hash in a shared array: original untouched');
    is($users->[1][0], 1, 'array in a shared array: original untouched');
    is($users->[2]{n}, 1, 'object in a shared array: original untouched');
}

# Elements passed to clone() directly.
{
    my $by_name = shared_clone({ alice => { role => 'user' } });
    my $list    = shared_clone([ { role => 'user' } ]);

    my $alice = clone($by_name->{alice});
    my $first = clone($list->[0]);
    ok(not_shared($alice) && not_shared($first), 'clone of a shared element is not shared');
    $alice->{role} = 'admin';
    $first->{role} = 'admin';
    is($by_name->{alice}{role}, 'user', 'clone($h->{k}): original untouched');
    is($list->[0]{role}, 'user', 'clone($a->[0]): original untouched');
}

# A reference to an element, met twice, is one clone.
{
    my $list = shared_clone([ 'v' ]);
    my $r    = \$list->[0];

    my $copy = clone([ $r, $r ]);
    ok($copy->[0] == $copy->[1], 'two references to one shared element: one clone');
    ${ $copy->[0] } = 'changed';
    is($list->[0], 'v', 'original element untouched');
}

# A shared array that contains itself.
{
    my $self = shared_clone([ 'x' ]);
    push @$self, $self;

    my $copy = clone($self);
    ok($copy->[1] == $copy && not_shared($copy), 'self-containing shared array: a plain cycle');
}

# Past MAX_DEPTH.
{
    my $list = shared_clone([ 'user0', { role => 'user' } ]);

    my $copy = unwrap(clone(wrap($list)));
    $copy->[0] = 'changed';
    $copy->[1]{role} = 'admin';
    is($list->[0], 'user0', 'past MAX_DEPTH: shared array element untouched');
    is($list->[1]{role}, 'user', 'past MAX_DEPTH: hash in a shared array untouched');
}

{
    my $h = shared_clone({ rec => { role => 'user' } });

    my $copy = unwrap(clone(wrap($h)));
    $copy->{rec}{role} = 'admin';
    is($h->{rec}{role}, 'user', 'past MAX_DEPTH: hash in a shared hash untouched');
}

{
    my $self = shared_clone({ name => 'deep' });
    $self->{self} = $self;

    my $copy = unwrap(clone(wrap($self)));
    ok($copy->{self} == $copy && not_shared($copy), 'past MAX_DEPTH: shared cycle closes, unshared');
}

{
    my $list = shared_clone([ 'v' ]);
    my $r    = \$list->[0];

    my $copy = unwrap(clone(wrap([ $r, $r ])));
    ok($copy->[0] == $copy->[1], 'past MAX_DEPTH: two references to one element, one clone');
}

# A shared scalar set by another thread holds a reference this thread
# has not read yet.
{
    my $s :shared;
    threads->create(sub { $s = shared_clone({ role => 'user' }) })->join;

    my $copy = unwrap(clone(wrap(\$s)));
    ${$copy}->{role} = 'admin';
    is($s->{role}, 'user', 'past MAX_DEPTH: shared scalar set by another thread untouched');
}

# The clone of a shared array outlives its source.
{
    my $copy;
    {
        my $list = shared_clone([ 'user0', 'user1' ]);
        $copy = unwrap(clone(wrap($list)));
    }
    my @other = map { shared_clone([ "secret$_", "s$_" ]) } 1 .. 20;
    is("@$copy", 'user0 user1', 'past MAX_DEPTH: clone keeps its data after the source is freed');
}

done_testing();
