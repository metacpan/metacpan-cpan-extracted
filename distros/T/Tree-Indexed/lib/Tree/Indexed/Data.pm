package Tree::Indexed::Data;
# A tree (Tree::Indexed) with data per node (Store::Indexed) and node objects.
our $VERSION = '1.00';

use strict;
use warnings;
use Carp qw(croak);
use Scalar::Util qw(weaken);
use Tree::Indexed;
use Store::Indexed;
use Tree::Indexed::Node;

# default fields for trees created without fields => [...]
my @custom_fields = ();
sub set_custom_fields {
    shift @_ if ref $_[0];
    my (@fields) = @_;
    if (@custom_fields) {
        return if join(',', @custom_fields) eq join(',', @fields);
        die "Custom fields cannot be redefined";
    }
    @custom_fields = @fields;
}

# new(fields => \@names, backend => 'xs'|'pp', managed => 0|1), all optional.
# A managed tree belongs to a layer that changes the structure itself through
# $tree->tree; everybody else can navigate and use the fields.
sub new {
    my ($class, %args) = @_;
    my $backend = lc($args{backend} || 'xs');
    return bless {
        tree    => Tree::Indexed->new(backend => $backend),
        backend => $backend,
        fields  => $args{fields},
        managed => $args{managed},
        nodes   => [],              # id -> node object, weak
    }, $class;
}

# created on first use: a tree without fields needs no store
sub store {
    my ($self) = @_;
    return $self->{store} //= do {
        my @fields = @{ $self->{fields} || \@custom_fields };
        die "No custom fields defined, call Tree::Indexed::Data::set_custom_fields first\n"
          unless @fields;
        Store::Indexed->new(backend => $self->{backend}, fields => \@fields);
    };
}
sub tree { $_[0]{tree} }

# cached accessor of a field: $code->($store, $id [, $value])
sub accessor {
    my ($self, $kind, $field) = @_;
    return $self->{"${kind}_"}{$field} ||= $self->store->can("${kind}_$field")
      || croak "Unknown field '$field'";
}

# one object per id, as long as somebody holds it
sub node {
    my ($self, $id) = @_;
    my $node = $self->{nodes}[$id];
    unless ($node) {
        $node = Tree::Indexed::Node->new($self, $id);
        weaken($self->{nodes}[$id] = $node);
    }
    return $node;
}

sub _id { ref($_[0]) ? $_[0]->id : $_[0] }
sub _writable {
    croak "The structure of this tree is managed by its owner" if $_[0]{managed};
}

sub root { $_[0]->node(1) }

# Structural Delegation
sub add_child {
    my ($self, $parent) = @_;
    $self->_writable;
    return $self->node($self->{tree}->add_child(_id($parent)));
}
sub insert_at {
    my ($self, $parent, $pos) = @_;
    $self->_writable;
    return $self->node($self->{tree}->insert_at(_id($parent), $pos));
}
sub attach_child {
    my ($self, $parent, $child, $pos) = @_;
    $self->_writable;
    return $self->{tree}->attach_child(_id($parent), _id($child), $pos);
}
sub remove_node {
    my ($self, $node) = @_;
    $self->_writable;
    return $self->{tree}->remove_node(_id($node));
}
sub add_node {
    $_[0]->_writable;
    return $_[0]{tree}->add_node;
}

# Drop a node and its field values; the id will be used again. A node that
# still has children stays in the index until they are gone.
sub release_node {
    my ($self, $node) = @_;
    my $id = _id($node);
    croak "Cannot release the root node" if $id == 1;
    if (my $store = $self->{store}) {
        $self->{release} ||=
          [ map { $self->accessor(delete => $_) } @{ $self->{fields} || \@custom_fields } ];
        $_->($store, $id) for @{ $self->{release} };
    }
    $self->{nodes}[$id] = undef if $self->{nodes}[$id];
    $self->{tree}->release_node($id);
}

sub children {
    my ($self, $node) = @_;
    return map { $self->node($_) } $self->{tree}->children(_id($node));
}

# Navigation
for my $m (qw(parent first_child last_child prev_sibling next_sibling)) {
    my $get = "${m}_get";
    no strict 'refs';
    *{$m} = sub {
        my $id = $_[0]{tree}->$get(_id($_[1]));
        return $id ? $_[0]->node($id) : undef;
    };
}

# Plain values, not nodes. height: leaf = 0, width: number of leaves
for my $m (qw(depth is_leaf is_root height width size)) {
    no strict 'refs';
    *{$m} = sub { $_[0]{tree}->$m(_id($_[1])) };
}

sub traverse {
    my ($self, $node, $pre_func, $post_func) = @_;
    $self->{tree}->traverse(
        _id($node),
        $pre_func ? sub { $pre_func->($self->node(shift)) } : undef,
        $post_func ? sub { $post_func->($self->node(shift)) } : undef
    );
}

1;

__END__

=encoding utf8

=head1 NAME

Tree::Indexed::Data - A Tree::Indexed tree with data per node and node objects

=head1 SYNOPSIS

    use Tree::Indexed::Data;

    my $tree = Tree::Indexed::Data->new(fields => [qw(name)]);
    my $root = $tree->root;
    $root->set_field(name => 'root');

    my $child = $root->add_child;
    $child->set_field(name => 'child');

    $tree->traverse($root, sub {
        my ($node) = @_;
        print '  ' x $node->depth, $node->get_field('name'), "\n";
    });

=head1 DESCRIPTION

Combines the structure of L<Tree::Indexed> with the data of L<Store::Indexed>.
Nodes are L<Tree::Indexed::Node> objects. Where a method takes a node, a node object or
its id can be given.

=head1 METHODS

=head2 new(fields => \@names, backend => 'xs' | 'pp', managed => $bool)

All arguments are optional; the backend is C<xs>. C<fields> are the names of
the values each node can hold. A C<managed> tree refuses changes of the
structure through these methods; it is used by layers that change the structure
themselves through C<tree>.

=head2 set_custom_fields(@names)

Default C<fields> for all trees created without them. Can be set only once.

=head2 root, node($id)

The node object of the root or of an id.

=head2 add_child($parent), insert_at($parent, $position), attach_child($parent, $child, $position), remove_node($node), add_node, release_node($node)

As in L<Tree::Indexed>. C<add_child> and C<insert_at> return node objects.
C<release_node> also deletes the values of the node; do not use it afterwards.

=head2 children($node), parent($node), first_child($node), last_child($node), prev_sibling($node), next_sibling($node)

Node objects; C<undef> where there is no such node.

=head2 depth($node), height($node), width($node), size($node), is_leaf($node), is_root($node)

Plain values, see L<Tree::Indexed>.

=head2 traverse($node, $pre, $post)

Like the method of L<Tree::Indexed>, but the callbacks get node objects.

=head2 tree, store, accessor($kind, $field)

The underlying L<Tree::Indexed> and L<Store::Indexed> objects, and the accessor
of a field (C<$kind> is C<get>, C<set>, C<exists> or C<delete>).

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Milan Chrobok.

This is free software. You can redistribute it and/or modify it under either of
the following, at your option: the same terms as Perl 5 itself, or the GNU
General Public License, version 3 or any later version. See the F<LICENSE> file.

=cut
