package Tree::Indexed::Node;
# Optional, convenient access to one node of a Tree::Indexed::Data. It hands out the same
# object for the same id as long as it is in use; own keys of the hash survive
# for that long.
our $VERSION = '1.00';

use strict;
use warnings;
use Scalar::Util qw(blessed refaddr);

use overload
  '""' => sub { "$_[0]{tree}\0$_[0]{id}" },
  '==' => sub { $_[0]->equals($_[1]) },
  '!=' => sub { !$_[0]->equals($_[1]) },
  fallback => 1;

sub new {
    my ($class, $tree, $id) = @_;
    return bless { tree => $tree, id => $id }, $class;
}

sub equals {
    my ($self, $other) = @_;
    return blessed($other) && $other->isa(__PACKAGE__)
      && refaddr($self->{tree}) == refaddr($other->{tree})
      && $self->{id} == $other->{id};
}

sub tree { $_[0]{tree} }
sub id   { $_[0]{id} }

sub get_field {
    my ($self, $field) = @_;
    die "node->store: invalid key $field" unless $field;
    my $tree = $self->{tree};
    my $get  = $tree->{get_}{$field} || $tree->accessor(get => $field);
    return $get->($tree->{store}, $self->{id});
}

sub set_field {
    my ($self, $field, $value) = @_;
    die "node->store: invalid key $field" unless $field;
    my $tree = $self->{tree};
    my $set  = $tree->{set_}{$field} || $tree->accessor(set => $field);
    return $set->($tree->{store}, $self->{id}, $value);
}

# Navigation Methods
for my $m (qw(parent first_child last_child prev_sibling next_sibling)) {
    my $get = "${m}_get";
    no strict 'refs';
    *{$m} = sub {
        my $tree = $_[0]{tree};
        my $id   = $tree->{tree}->$get($_[0]{id});
        return $id ? $tree->{nodes}[$id] || $tree->node($id) : undef;
    };
}
sub children     { $_[0]{tree}->children($_[0]{id}) }

# Manipulation
sub add_child    { $_[0]{tree}->add_child($_[0]) }
sub insert_at    { $_[0]{tree}->insert_at($_[0], $_[1]) }
sub attach_child { $_[0]{tree}->attach_child($_[0], $_[1], $_[2]) }
sub remove       { $_[0]{tree}->remove_node($_[0]) }

# Predicates and metrics (leaf: height 0; width = number of leaves)
sub depth   { $_[0]{tree}{tree}->depth($_[0]{id}) }
sub is_leaf { $_[0]{tree}{tree}->is_leaf($_[0]{id}) }
sub is_root { $_[0]{tree}{tree}->is_root($_[0]{id}) }
sub height  { $_[0]{tree}{tree}->height($_[0]{id}) }
sub width   { $_[0]{tree}{tree}->width($_[0]{id}) }
sub size    { $_[0]{tree}{tree}->size($_[0]{id}) }

sub traverse {
    my ($self, $pre_func, $post_func) = @_;
    return $self->{tree}->traverse($self, $pre_func, $post_func);
}

1;

__END__

=encoding utf8

=head1 NAME

Tree::Indexed::Node - One node of a Tree

=head1 SYNOPSIS

    my $node = $tree->root->add_child;
    $node->set_field(name => 'first');
    print $node->parent->id, "\n";

=head1 DESCRIPTION

Convenient, optional access to a node of a L<Tree::Indexed::Data>. The same node gives the same
object as long as somebody holds it. Two node objects compare equal with C<==>
if they stand for the same node of the same tree.

=head1 METHODS

=head2 new($tree, $id)

Used by L<Tree::Indexed::Data>; call C<< $tree->node($id) >> instead.

=head2 id, tree, equals($other)

The id of the node, its L<Tree::Indexed::Data>, and whether C<$other> stands for the same node.

=head2 get_field($name), set_field($name, $value)

The values of the node.

=head2 parent, first_child, last_child, prev_sibling, next_sibling, children

Neighbouring nodes.

=head2 add_child, insert_at($position), attach_child($child, $position), remove

Change the tree below this node; C<remove> detaches the node itself.

=head2 depth, height, width, size, is_leaf, is_root, traverse($pre, $post)

As in L<Tree::Indexed::Data>.

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Milan Chrobok.

This is free software. You can redistribute it and/or modify it under either of
the following, at your option: the same terms as Perl 5 itself, or the GNU
General Public License, version 3 or any later version. See the F<LICENSE> file.

=cut
