package Tree::Indexed;
use strict;
use warnings;

our $VERSION = '1.00';
our $BACKEND;

sub import {
    my ($class, @tags) = @_;
    if (my ($requested) = map {uc($1)} grep {/^:(XS|PP)$/i} @tags) {
        $BACKEND =
          $requested;
    }
}

sub _get_target_class {
    my ($want) = @_;
    my $type = ($want ? uc($want) : undef)
      || $BACKEND
      || ($ENV{TREE_BACKEND} ? uc($ENV{TREE_BACKEND}) : 'PP');

    return ($type eq 'XS') ? 'Tree::Indexed::XS' : 'Tree::Indexed::PP';
}

sub new {
    my ($class, %args) = @_;
    my $target = _get_target_class(delete $args{backend});
    eval "require $target; 1" or die "Could not load backend $target: $@";
    return $target->new(%args);
}

1;

__END__

=encoding utf8

=head1 NAME

Tree::Indexed - Index based trees with an XS and a Pure-Perl backend

=head1 SYNOPSIS

    use Tree::Indexed;

    my $tree = Tree::Indexed->new(backend => 'xs');
    my $root = 1;                               # there from the start

    my $a = $tree->add_child($root);
    my $b = $tree->add_child($root);
    my $c = $tree->add_child($a);

    my @ids = $tree->preorder($root);           # (1, $a, $c, $b)
    print $tree->depth($c), "\n";               # 2

=head1 DESCRIPTION

A node is an integer. The tree stores only the links between the nodes, so it
is small and fast. Keep the data of a node in a store indexed by the same
number, for example L<Store::Indexed>:

    use Store::Indexed;
    my $store = Store::Indexed->new(backend => 'xs', fields => ['value']);
    $store->set_value($a, 'some text');
    print $store->get_value($_) // '', "\n" for $tree->preorder($a);

The root is node 1 and has depth 0; a leaf has height 0. The number 0 stands
for "no node".

Both backends behave the same, including the error messages. An invalid node
id is fatal.

=head1 CONSTRUCTOR

=head2 new(backend => 'xs' | 'pp')

Returns a L<Tree::Indexed::XS> or L<Tree::Indexed::PP> object. Without the
argument the backend comes from C<use Tree::Indexed ':XS'> (or C<':PP'>), then
from the environment variable C<TREE_BACKEND>, and is B<Pure-Perl> otherwise.

=head1 METHODS

=head2 Changing the tree

=over 4

=item add_child($parent)

Creates a node as the last child of C<$parent> and returns its id.

=item insert_at($parent, $position)

Creates a node at C<$position> (0 is first, -1 or nothing appends).

=item add_node

Creates a node that is not attached anywhere.

=item attach_child($parent, $node, $position)

Attaches C<$node>, moving it if it already has a parent. A cycle is fatal.

=item remove_node($node)

Detaches C<$node> together with everything below it. The nodes still exist.

=item release_node($node)

Gives the row back; C<add_node> uses it again. A node that still has children
is kept until the last one is gone.

=back

=head2 Reading

=over 4

=item parent($node), first_child($node), last_child($node), prev_sibling($node), next_sibling($node)

The neighbouring node or 0.

=item children($node)

The ids of the children, in order.

=item preorder($node)

The id of C<$node> and of everything below it, parents before their children.
This is the fastest way to walk a tree.

=item traverse($node, $pre, $post)

Calls C<$pre-E<gt>($id)> before and C<$post-E<gt>($id)> after the children of
each node. Both are optional. A callback that returns C<'ABORT'> ends the walk.

=item is_root($node), is_leaf($node)

1 or 0.

=item depth($node), height($node), width($node), size($node)

Distance from the root, longest way down to a leaf, number of leaves and number
of nodes. They are computed on each call.

=back

=head2 Low level

For layers that are built on top, such as L<Tree::Indexed::Simple>.

=over 4

=item parent($node, $other) and the other link methods

With a second argument the link is written without any bookkeeping. The caller
is responsible for keeping the tree consistent. C<*_get> and C<*_set> do the
same as two separate methods, e.g. C<parent_get> and C<parent_set>.

=item track_metrics($on), cached_height($node), cached_width($node)

Once switched on, C<attach_child> and C<remove_node> keep a height and width per
node, counted like L<Tree::Simple> does (a leaf has 1).

=item set_metrics($node, $height, $width), refit_height($node), refit_width($node)

Set those values, or recompute them for a node and its ancestors.

=item root, next_index

The id of the root (1) and the lowest id that has never been used.

=back

=head1 SEE ALSO

L<Tree::Indexed::Data>, L<Tree::Indexed::Node>, L<Tree::Indexed::Simple>, L<Store::Indexed>

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Milan Chrobok.

This is free software. You can redistribute it and/or modify it under either of
the following, at your option: the same terms as Perl 5 itself, or the GNU
General Public License, version 3 or any later version. See the F<LICENSE> file.

=cut
