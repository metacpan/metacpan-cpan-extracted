#!/usr/bin/perl
use strict;
use warnings;

use Test::More;
use Clone qw(clone);

BEGIN {
    eval 'use Scalar::Util qw( weaken isweak );';
    if ($@) {
        plan skip_all => "Scalar::Util::weaken not available";
        exit;
    }
}

plan tests => 11;

# A partial clone holding weak back-references must be freed when
# clone() croaks: the deferred weakening runs on the unwind path too.
# Every test counts DESTROY on cloned objects; the originals stay alive
# in scope, so any DESTROY seen inside a test is a reclaimed clone.

package DieOnFetch;
sub TIESCALAR { bless {}, shift }
sub FETCH     { die "FETCH died mid-clone\n" }
sub STORE     { }

package Node;
our $destroyed = 0;
sub new {
    my ($class, $parent) = @_;
    my $self = bless { kids => [], parent => $parent }, $class;
    if ($parent) {
        Scalar::Util::weaken($self->{parent});
        push @{ $parent->{kids} }, $self;
    }
    return $self;
}
sub DESTROY { $destroyed++ }

# An object whose DESTROY weakens one of its own references.
package SelfWeakening;
sub DESTROY {
    my $self = shift;
    Scalar::Util::weaken($self->{peer})
        if ref $self->{peer} && !Scalar::Util::isweak($self->{peer});
}

package main;

tie my $boom, 'DieOnFetch';

# A root with three children, each holding a weak link back to it.
sub tree {
    my $root = Node->new;
    Node->new($root) for 1 .. 3;
    return $root;
}

# 1-2: the tree is complete in the clone when the croak happens
{
    my $tree = tree();
    my @list = ($tree, \$boom);

    $Node::destroyed = 0;
    eval { clone(\@list) };

    like($@, qr/FETCH died mid-clone/, 'clone() croaked after the tree');
    is($Node::destroyed, 4,
       'weak parent links: all 4 cloned nodes freed during unwinding');
}

# 3: the croak happens while the parent itself is still being filled
{
    my $parent = bless [], 'Node';
    my $child  = bless [$parent], 'Node';
    weaken($child->[0]);
    @$parent = ($child, \$boom);

    $Node::destroyed = 0;
    eval { clone($parent) };

    is($Node::destroyed, 2,
       'half-built parent and its child freed during unwinding');
}

# 4: a weak self-reference
{
    my $node = bless {}, 'Node';
    $node->{self} = $node;
    weaken($node->{self});
    my @list = ($node, \$boom);

    $Node::destroyed = 0;
    eval { clone(\@list) };

    is($Node::destroyed, 1,
       'weak self-reference: cloned node freed during unwinding');
}

# 5: repeated failures do not accumulate
{
    my $tree = tree();
    my @list = ($tree, \$boom);

    $Node::destroyed = 0;
    eval { clone(\@list) } for 1 .. 10;

    is($Node::destroyed, 40,
       'repeated croaks free 4 clones each, nothing accumulates');
}

# 6-7: past MAX_DEPTH the iterative cloner fills containers breadth-first,
#    so the dying scalar sits a few levels below the tree.  The extra
#    scalar ref moves the MAX_DEPTH crossing from a reference to a container.
{
    my $is_limited = ($^O eq 'MSWin32' || $^O eq 'cygwin');
    my $depth      = $is_limited ? 1200 : 2200;

    for my $shift (0, 1) {
        my $tree = tree();
        my $late = \$boom;
        $late = [$late] for 1 .. 8;
        my $deep = [ $tree, $late ];
        $deep = [$deep] for 1 .. $depth;
        my $outer = $shift ? \$deep : $deep;

        $Node::destroyed = 0;
        eval {
            local $SIG{__WARN__} = sub { };
            clone($outer);
        };

        is($Node::destroyed, 4,
           "deep structure (shift $shift): "
           . "all 4 cloned nodes freed during unwinding");
    }
}

# 8: a DESTROY run during the unwinding that weakens a deferred reference
#    itself draws no "Reference is already weak".  The list is anonymous,
#    so its clone is freed before the deferred weakening runs.
{
    my $peer = { name => 'peer' };
    my $list = [ bless({ peer => $peer }, 'SelfWeakening'), \$boom ];
    weaken($list->[0]{peer});

    my @warnings;
    eval {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        clone($list);
    };

    is("@warnings", '', 'no warning for a reference weakened by DESTROY');
}

# 9-11: a successful clone keeps weak, correct parent links
{
    my $tree = tree();

    $Node::destroyed = 0;
    my $copy = clone($tree);

    ok(isweak($copy->{kids}[0]{parent}),
       'parent link is weak in a successful clone');
    is($copy->{kids}[2]{parent}, $copy,
       'parent link points at the cloned root');
    undef $copy;
    is($Node::destroyed, 4, 'successful clone freed when released');
}
