#!/usr/bin/perl

# clone() recognises a threads::shared variable it has already cloned.
# Each fetch of a shared reference builds a new private proxy, so a shared
# hash reached twice is one hash in the clone, and a shared cycle ends.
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

sub not_shared { !defined threads::shared::is_shared($_[0]) }

# A shared hash reached by two paths.  Every test below needs this one:
# without it the cycles are cloned until memory runs out, so they skip.
my $tracks_identity;
{
    my $leaf = shared_clone({ v => 1 });
    my $top  = shared_clone({ a => $leaf, b => $leaf });

    my $copy = clone($top);
    $tracks_identity = ok($copy->{a} == $copy->{b},
        'shared hash reached twice: one hash in the clone');
    ok(not_shared($copy->{a}), 'that hash is not shared');
    $copy->{a}{v} = 2;
    is($leaf->{v}, 1, 'original untouched');
}

SKIP: {
    skip 'shared hashes are not recognised when met again', 9
        unless $tracks_identity;

    # 30 levels, each linking the next twice: 2**30 paths, 31 hashes.
    {
        my $node = shared_clone({ leaf => 1 });
        $node = shared_clone({ a => $node, b => $node }) for 1 .. 30;

        my $copy = clone($node);
        my (%seen, @todo);
        @todo = ($copy);
        while (my $n = shift @todo) {
            next if $seen{$n}++;
            push @todo, grep { ref } values %$n;
        }
        is(scalar(keys %seen), 31, 'doubly linked chain: one clone per node');
    }

    {
        my $self = shared_clone({ name => 'root' });
        $self->{self} = $self;

        my $copy = clone($self);
        ok($copy->{self} == $copy, 'self-referencing shared hash: a cycle');
        ok(not_shared($copy), 'that cycle is not shared');
        $copy->{name} = 'changed';
        is($self->{name}, 'root', 'original untouched');
    }

    {
        my $x = shared_clone({ name => "x" });
        my $y = shared_clone({ name => "y", peer => $x });
        $x->{peer} = $y;

        my $copy = clone($x);
        ok($copy->{peer}{peer} == $copy, 'mutual shared cycle closes');
    }

    {
        my $obj = shared_clone(bless { n => 1 }, 'My::Node');
        $obj->{self} = $obj;

        my $copy = clone($obj);
        ok($copy->{self} == $copy, 'blessed shared cycle closes');
        is(ref($copy->{self}), 'My::Node', 'and keeps its class');
    }

    {
        my $self = shared_clone({});
        $self->{self} = $self;

        my $copy = clone($self, 2);
        is(ref($copy->{self}), 'HASH', 'cycle cloned with an explicit depth');
    }

    {
        my $s :shared;
        $s = shared_clone({});
        $s->{back} = \$s;

        my $copy = clone(\$s);
        ok(${$copy}->{back} == $copy, 'cycle through a shared scalar closes');
    }
}

# clone() holds the private proxy it clones, never the shared variable
# behind it: that one belongs to the shared interpreter.  A tied FETCH run
# mid-clone reads the shared refcount after the shared hash is recorded.
{
    package Clone::Test::PeekRefcnt;
    our ($target, @during);
    sub TIESCALAR { bless {}, shift }
    sub FETCH     { push @during, threads::shared::_refcnt($target); 1 }
    sub STORE     { }
}
{
    my $shared = shared_clone({ a => 1 });
    $Clone::Test::PeekRefcnt::target = $shared;
    tie my $peek, 'Clone::Test::PeekRefcnt';
    my $before = threads::shared::_refcnt($shared);

    clone([ $shared, $shared, \$peek ]);
    is("@Clone::Test::PeekRefcnt::during", $before,
        'shared refcount untouched while the clone runs');
    is(threads::shared::_refcnt($shared), $before,
        'shared refcount unchanged after the clone');
}

done_testing();
