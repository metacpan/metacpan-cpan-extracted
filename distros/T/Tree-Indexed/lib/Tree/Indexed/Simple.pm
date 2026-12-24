package Tree::Indexed::Simple;
# Tree::Simple 1.34 compatible API: a thin layer over Tree::Indexed::Data.
#
# The behaviour (checks, messages, return values) is taken from Tree::Simple by
# Stevan Little, maintained by Ron Savage, and is distributed under the same
# terms as Perl itself.
#
# One shared tree holds all nodes. Its index keeps the structure and computes
# depth, height, width and size, its store keeps values and UIDs. The object has
# only what gives Tree::Simple its identity and lifetime:
#   _parent    'root', or the parent object (weak with use_weak_refs)
#   _children  the child objects in order, only where there are children
#   _slot      its row in the tree; releases the row with the object
use strict;
use warnings;
use Scalar::Util qw(blessed refaddr);
use Tree::Indexed::Data;

our $VERSION = '1.00';

my $USE_WEAK_REFS;
# TREE_BACKEND=PP switches to pure Perl (for comparison; much slower)
my $Tree = Tree::Indexed::Data->new(
    backend => $ENV{TREE_BACKEND} || 'xs',
    fields  => [qw(value uid)],
    managed => 1,
);
my $T = $Tree->tree;
my $S = $Tree->store;
$T->track_metrics(1);    # height and width as Tree::Simple counts them

sub import {
    shift;
    return unless @_;
    if (lc($_[0]) eq 'use_weak_refs') {
        $USE_WEAK_REFS++;
        *weaken = \&Scalar::Util::weaken;
    }
}

# extension: the Tree::Indexed::Node view of this node (navigation, get_field)
sub node { $Tree->node(${ $_[0]{_slot} }) }

sub _new_slot {
    my $id = $T->add_node;
    return bless \$id, 'Tree::Indexed::Simple::Slot';
}

# Looked up once: the calls on the way of building and walking a tree
my $add_node   = $T->can('add_node');
my $set_value  = $S->can('set_value');
my $get_value  = $S->can('get_value');
my $parent_get = $T->can('parent_get');
my $attach     = $T->can('attach_child');

# the row the children hang on; a shallow clone shares those of its original
sub _at { $_[0]{_like} || ${ $_[0]{_slot} } }

# may this object become somebody's child?
sub _is_free { !$T->parent_get(${ $_[0]{_slot} }) || $_[0]->isRoot }

## class constants
use constant ROOT => "root";

### constructor

sub new {
    my ($_class, $node, $parent) = @_;
    my $class = ref($_class) || $_class;
    my $tree = bless({}, $class);
    $tree->_init($node, $parent);
    return $tree;
}

### -----------------------------------------------
### methods
### -----------------------------------------------

## -----------------------------------------------
## private methods

sub _init {
    my ($self, $node, $parent) = @_;
    my $id = $add_node->($T);
    $self->{_slot} = bless \$id, 'Tree::Indexed::Simple::Slot';
    # set the value of the node
    $set_value->($S, $id, $node) if defined $node;
    # Now check our $parent value
    if (defined($parent)) {
        if (blessed($parent) && $parent->isa(__PACKAGE__)) {
            # and set it as our parent
            $parent->addChild($self);
        }
        elsif ($parent eq $self->ROOT) {
            $self->_setParent( $self->ROOT );
        }
        else {
            die "Insufficient Arguments : parent argument must be a Tree::Simple object";
        }
    }
    else {
        $self->_setParent( $self->ROOT );
    }
}

sub _setParent {
    my ($self, $parent) = @_;
    # (objects first: comparing one with ROOT would stringify it)
    (defined($parent) &&
        ((blessed($parent) && $parent->isa(__PACKAGE__)) || $parent eq $self->ROOT))
        || die "Insufficient Arguments : parent also must be a Tree::Simple object";
    $self->{_parent} = $parent;
    $self->{_moved} = 1 if $self->{_like};
    weaken($self->{_parent}) if $USE_WEAK_REFS && ref $parent;
}

sub _detachParent {
    return if $USE_WEAK_REFS;
    my ($self) = @_;
    $self->{_parent} = undef;
}

## -----------------------------------------------
## mutators

sub setNodeValue {
    my ($self, $node_value) = @_;
    (defined($node_value)) || die "Insufficient Arguments : must supply a value for node";
    $S->set_value(${ $self->{_slot} }, $node_value);
}

sub setUID {
    my ($self, $uid) = @_;
    ($uid) || die "Insufficient Arguments : Custom Unique ID's must be a true value";
    $S->set_uid(${ $self->{_slot} }, $uid);
}

## -----------------------------------------------
## child methods

sub addChild {
    # The usual case, one free node of the same class, without the general
    # checks of _insertChildAt. Everything else takes the long way.
    if (@_ == 2) {
        my ($self, $tree) = @_;
        if (ref($tree) eq ref($self) && !$tree->{_like}) {
            my $id = ${ $tree->{_slot} };
            if (!$parent_get->($T, $id)) {
                # dies on a cycle, before anything has changed
                $attach->($T, $self->{_like} || ${ $self->{_slot} }, $id, -1);
                $tree->_setParent($self);
                push @{ $self->{_children} ||= [] }, $tree;
                return $self;
            }
        }
    }
    splice @_, 1, 0, $_[0]->getChildCount;
    goto &insertChild;
}

sub addChildren {
    splice @_, 1, 0, $_[0]->getChildCount;
    goto &insertChildren;
}

sub generateChild
{
	return $_[0]->addChild($_[0]->new($_[1]) );
}

sub _insertChildAt {
    my ($self, $index, @trees) = @_;

    (defined($index))
        || die "Insufficient Arguments : Cannot insert child without index";

    # check the bounds of our children
    # against the index given
    my $max = $self->getChildCount();
    ($index <= $max)
        || die "Index Out of Bounds : got ($index) expected no more than ("
        . $self->getChildCount() . ")";

    (@trees)
        || die "Insufficient Arguments : no tree(s) to insert";

    my %in_call;
    foreach my $tree (@trees) {
        (blessed($tree) && $tree->isa(__PACKAGE__))
            || die "Insufficient Arguments : Child must be a Tree::Simple object";
        ($tree->_is_free && !$in_call{ refaddr $tree }++)
            || die "Illegal Operation : child already has a parent, remove it first";
        # its children would then hang below two nodes
        die "Illegal Operation : cannot attach a shallow clone that has children"
          if $tree->{_like} && $tree->getChildCount;
    }
    # the error splice gives for such an index, raised before anything changes
    my $pos = int($index);
    $pos += $max if $pos < 0;
    die "Modification of non-creatable array value attempted, subscript $index"
      if $pos < 0;

    my $id = $self->_at;
    if (@trees > 1) {    # refuse a cycle before the first tree is attached
        my %row = map { ${ $_->{_slot} } => 1 } @trees;
        for (my $p = $id ; $p ; $p = $T->parent_get($p)) {
            die "Cannot attach node $p to $id" if $row{$p};
        }
    }
    my $at = $pos;
    foreach my $tree (@trees) {
        # dies on a cycle
        $T->attach_child($id, ${ $tree->{_slot} }, $at == $max ? -1 : $at);
        $tree->_setParent($self);
        $at++;
        $max++;
    }
    splice @{ $self->{_children} ||= [] }, $pos, 0, @trees;

    $self;
}

*insertChildren = \&_insertChildAt;

# insertChild is really the same as insertChildren, you are just
# inserting an array of one tree
*insertChild = \&insertChildren;

sub removeChildAt {
    my ($self, $index) = @_;
    (defined($index))
        || die "Insufficient Arguments : Cannot remove child without index.";
    ($self->getChildCount() != 0)
        || die "Illegal Operation : There are no children to remove";
    # check the bounds of our children
    # against the index given
    ($index < $self->getChildCount())
        || die "Index Out of Bounds : got ($index) expected no more than ("
        . $self->getChildCount() . ")";
    my $removed_child = splice @{ $self->{_children} }, $index, 1;
    my $id = ${ $removed_child->{_slot} };
    # (not if it has moved elsewhere after a DESTROY of $self)
    $T->remove_node($id) if $T->parent_get($id) == $self->_at;
    # make sure that the removed child
    # is no longer connected to the parent
    # so we change its parent to ROOT
    $removed_child->_setParent($self->ROOT);
    # return this removed child
    # it is the responsibility
    # of the user of this module
    # to properly dispose of this
    # child (and all its sub-children)
    return $removed_child;
}

sub removeChild {
    my ($self, $child_to_remove) = @_;
    (defined($child_to_remove))
        || die "Insufficient Arguments : you must specify a child to remove";
    # maintain backwards compatibility
    # so any non-ref arguments will get
    # sent to removeChildAt
    return $self->removeChildAt($child_to_remove) unless ref($child_to_remove);
    # now that we are confident it's a reference
    # make sure it is the right kind
    (blessed($child_to_remove) && $child_to_remove->isa(__PACKAGE__))
        || die "Insufficient Arguments : Only valid child type is a Tree::Simple object";
    my $index = 0;
    foreach my $child ($self->getAllChildren()) {
        ("$child" eq "$child_to_remove") && return $self->removeChildAt($index);
        $index++;
    }
    die "Child Not Found : cannot find object ($child_to_remove) in self";
}

sub getIndex {
    my ($self) = @_;
    return -1 if $self->{_parent} eq $self->ROOT;
    my $index = 0;
    foreach my $sibling ($self->{_parent}->getAllChildren()) {
        ("$sibling" eq "$self") && return $index;
        $index++;
    }
}

## -----------------------------------------------
## Sibling methods

# these addSibling and addSiblings functions
# just pass along their arguments to the addChild
# and addChildren method respectively, this
# eliminates the need to overload these method
# in things like the Keyable Tree object

sub addSibling {
    my ($self, @args) = @_;
    (!$self->isRoot())
        || die "Insufficient Arguments : cannot add a sibling to a ROOT tree";
    $self->{_parent}->addChild(@args);
}

sub addSiblings {
    my ($self, @args) = @_;
    (!$self->isRoot())
        || die "Insufficient Arguments : cannot add siblings to a ROOT tree";
    $self->{_parent}->addChildren(@args);
}

sub insertSiblings {
    my ($self, @args) = @_;
    (!$self->isRoot())
        || die "Insufficient Arguments : cannot insert sibling(s) to a ROOT tree";
    $self->{_parent}->insertChildren(@args);
}

# insertSibling is really the same as
# insertSiblings, you are just inserting
# and array of one tree
*insertSibling = \&insertSiblings;

# I am not permitting the removal of siblings
# as I think in general it is a bad idea

## -----------------------------------------------
## accessors

sub getUID {
    my ($self) = @_;
    return $S->get_uid(${ $self->{_slot} }) // sprintf('0x%x', refaddr $self);
}

sub getParent    { $_[0]{_parent} }
sub getNodeValue { $get_value->($S, ${ $_[0]{_slot} }) }
sub getWidth     { $T->cached_width(${ $_[0]{_slot} }) }
sub getHeight    { $T->cached_height(${ $_[0]{_slot} }) }

sub getDepth {
    my ($self) = @_;
    # a shallow clone that was never moved sits where its original sits
    my $id = $self->{_like} && !$self->{_moved} ? $self->{_like} : ${ $self->{_slot} };
    return $T->depth($id) - 1;    # the root is -1
}

# for backwards compatibility
*height = \&getHeight;

sub getChildCount {
    my $children = $_[0]{_children};
    return $children ? scalar @$children : 0;
}

sub getChild {
    my ($self, $index) = @_;
    (defined($index))
        || die "Insufficient Arguments : Cannot get child without index";
    my $children = $self->{_children};
    return $children ? $children->[$index] : undef;
}

sub getAllChildren {
    my ($self) = @_;
    return wantarray
      ? @{ $self->{_children} || [] }
      : ($self->{_children} ||= []);
}

sub getSibling {
    my ($self, $index) = @_;
    (!$self->isRoot())
        || die "Insufficient Arguments : cannot get siblings from a ROOT tree";
    $self->getParent()->getChild($index);
}

sub getAllSiblings {
    my ($self) = @_;
    (!$self->isRoot())
        || die "Insufficient Arguments : cannot get siblings from a ROOT tree";
    $self->getParent()->getAllChildren();
}

sub getSiblingCount
{
	my($self) = @_;

	return $self->isRoot ? 0 : $#{$self->getAllSiblings};

} # End of getSiblingCount.

## -----------------------------------------------
## informational

sub isLeaf { $_[0]->getChildCount == 0 }

sub isRoot {
    my ($self) = @_;
    return (!defined($self->{_parent}) || $self->{_parent} eq $self->ROOT);
}

sub size {
    my ($self) = @_;
    return $T->size(${ $self->{_slot} }) unless $self->{_like};
    my $size = 1;
    $size += $_->size() for $self->getAllChildren();
    return $size;
}

sub isFirstChild
{
	my($self) = @_;

	return $self->isRoot ? 0 : $_[0]->getIndex == 0;

} # End of isFirstChild.

sub isLastChild
{
	my($self) = @_;

	return $self->isRoot ? 0 : $self->getIndex == ($self->getParent->getChildCount - 1);

} # End of isLastChild.

## -----------------------------------------------
## misc

# Depth, height and width are kept by the tree, so these are rarely needed.
# (As in Tree::Simple, fixWidth gives a node without children the width 0.)
sub fixDepth  { }
sub fixHeight { $T->refit_height($_[0]->_at) }
sub fixWidth  { $T->refit_width($_[0]->_at) }

sub traverse {
    my ($self, $func, $post) = @_;
    (defined($func)) || die "Insufficient Arguments : Cannot traverse without traversal function";
    (ref($func) eq "CODE") || die "Incorrect Object Type : traversal function is not a function";
    (ref($post) eq "CODE") || die "Incorrect Object Type : post traversal function is not a function"
        if defined($post);
    my $class = ref $self;
    if ($class->can('getAllChildren') == \&getAllChildren
        && $class->can('traverse') == \&traverse)
    {
        my $children = $self->{_children} or return;
        return _walk($children, $class, $func, $post);
    }
    # a subclass with its own idea of the children
    foreach my $child ($self->getAllChildren()) {
        my $ret = $func->($child) || '';

        # Propagate up the stack.
        return $ret if 'ABORT' eq $ret;

        $ret = $child->traverse($func, $post) || '';
        return $ret if 'ABORT' eq $ret;

        defined($post) && $post->($child);
    }
}

# traverse without a method call per node; leaves need no call at all
sub _walk {
    my ($children, $class, $func, $post) = @_;
    # a copy: the function may change the tree
    foreach my $child (my @copy = @$children) {
        my $ret = $func->($child) || '';
        return $ret if 'ABORT' eq $ret;

        if (ref($child) eq $class) {
            my $below = $child->{_children};
            if ($below && @$below) {
                $ret = _walk($below, $class, $func, $post) || '';
                return $ret if 'ABORT' eq $ret;
            }
        }
        else {
            $ret = $child->traverse($func, $post) || '';
            return $ret if 'ABORT' eq $ret;
        }

        defined($post) && $post->($child);
    }
    return;
}

# this is an improved version of the
# old accept method, it now it more
# accepting of its arguments
sub accept {
    my ($self, $visitor) = @_;
    # it must be a blessed reference and ...
    (blessed($visitor) &&
        # either a Tree::Simple::Visitor object, or ...
        ($visitor->isa("Tree::Simple::Visitor") ||
            # it must be an object which has a 'visit' method available
            $visitor->can('visit')))
        || die "Insufficient Arguments : You must supply a valid Visitor object";
    $visitor->visit($self);
}

## -----------------------------------------------
## cloning

sub clone {
    my ($self) = @_;
    # first clone the value in the node
    my $cloned_node = _cloneNode($self->getNodeValue());
    # create a new Tree::Simple object
    # here with the cloned node, however
    # we do not assign the parent node
    # since it really does not make a lot
    # of sense. To properly clone it would
    # be to clone back up the tree as well,
    # which IMO is not intuitive. So in essence
    # when you clone a tree, you detach it from
    # any parentage it might have
    my $clone = $self->new($cloned_node);
    # however, because it is a recursive thing
    # when you clone all the children, and then
    # add them to the clone, you end up setting
    # the parent of the children to be that of
    # the clone (which is correct)
    $clone->addChildren(
                map { $_->clone() } $self->getAllChildren()
                ) unless $self->isLeaf();
    # return the clone
    return $clone;
}

# this allows cloning of single nodes while
# retaining connections to a tree, this is sloppy
sub cloneShallow {
    my ($self) = @_;
    $self->{_children} ||= [];    # shared with the clone
    my $cloned_tree = { %{$self} };
    bless($cloned_tree, ref($self));
    my $slot = $cloned_tree->{_slot} = _new_slot();
    $T->set_metrics($$slot, $self->getHeight, $self->getWidth);
    $S->set_uid($$slot, $self->getUID);
    $cloned_tree->{_like}   = $self->_at;
    $cloned_tree->{_origin} = $self->{_origin} || $self->{_slot};    # keep that row
    # just clone the node (if you can)
    $cloned_tree->setNodeValue(_cloneNode($self->getNodeValue()));
    return $cloned_tree;
}

# this is a helper function which
# recursively clones the node
sub _cloneNode {
    my ($node, $seen) = @_;
    # create a cache if we don't already
    # have one to prevent circular refs
    # from being copied more than once
    $seen = {} unless defined $seen;
    # now here we go...
    my $clone;
    # if it is not a reference, then lets just return it
    return $node unless ref($node);
    # if it is in the cache, then return that
    return $seen->{$node} if exists ${$seen}{$node};
    # if it is an object, then ...
    if (blessed($node)) {
        # see if we can clone it
        if ($node->can('clone')) {
            $clone = $node->clone();
        }
        # otherwise respect that it does
        # not want to be cloned
        else {
            $clone = $node;
        }
    }
    else {
        # if the current slot is a scalar reference, then
        # dereference it and copy it into the new object
        if (ref($node) eq "SCALAR" || ref($node) eq "REF") {
            my $var = "";
            $clone = \$var;
            ${$clone} = _cloneNode(${$node}, $seen);
        }
        # if the current slot is an array reference
        # then dereference it and copy it
        elsif (ref($node) eq "ARRAY") {
            $clone = [ map { _cloneNode($_, $seen) } @{$node} ];
        }
        # if the current reference is a hash reference
        # then dereference it and copy it
        elsif (ref($node) eq "HASH") {
            $clone = {};
            foreach my $key (keys %{$node}) {
                $clone->{$key} = _cloneNode($node->{$key}, $seen);
            }
        }
        else {
            # all other ref types are not copied
            $clone = $node;
        }
    }
    # store the clone in the cache and
    $seen->{$node} = $clone;
    # then return the clone
    return $clone;
}


## -----------------------------------------------
## Desctructor

sub DESTROY {
    return if ${^GLOBAL_PHASE} eq 'DESTRUCT';
    # if we are using weak refs
    # we don't need to worry about
    # destruction, it will just happen
    return if $USE_WEAK_REFS;
    my ($self) = @_;
    # we want to detach all our children from
    # ourselves, this will break most of the
    # connections and allow for things to get
    # reaped properly
    foreach my $child ($self->getAllChildren) {
        defined $child && $child->_detachParent();
    }
    # we do not need to remove or undef the _children
    # of the _parent fields, this will cause some
    # unwanted releasing of connections.
}

## -----------------------------------------------

package    # hide from PAUSE
  Tree::Indexed::Simple::Slot;
# Owns one row. Unlike the node's DESTROY, which may also be called by hand,
# this one runs only when the node object is really gone.

sub DESTROY {
    return if ${^GLOBAL_PHASE} eq 'DESTRUCT';
    local $@;
    $Tree->release_node(${ $_[0] });
}

1;

__END__

=encoding utf8

=head1 NAME

Tree::Indexed::Simple - The Tree::Simple 1.34 API on an indexed tree

=head1 SYNOPSIS

    use Tree::Indexed::Simple;              # or: ... 'use_weak_refs';

    my $root = Tree::Indexed::Simple->new('root', Tree::Indexed::Simple->ROOT);
    $root->addChild(Tree::Indexed::Simple->new('child'));

    $root->traverse(sub {
        my ($node) = @_;
        print "\t" x $node->getDepth, $node->getNodeValue, "\n";
    });

=head1 DESCRIPTION

A drop-in replacement for L<Tree::Simple>: the same methods, checks, messages
and return values. See the documentation of L<Tree::Simple> 1.34 for the API.
Values and unique ids are kept in L<Store::Indexed>, the structure in
L<Tree::Indexed>.

Compared with Tree::Simple, building and changing trees is faster and uses less
memory. Simple readers such as C<getNodeValue>, C<getDepth> and C<getUID> are
somewhat slower.

As in Tree::Simple the root has depth -1, its children have depth 0 and a leaf
has height 1.

=head1 METHODS

The same as in L<Tree::Simple>, where they are described in detail.

=head2 Construction

=head3 new($value, $parent), generateChild($value), clone, cloneShallow

Creating nodes and copies.

=head2 Changing

=head3 setNodeValue($value), setUID($uid)

Value and unique id of the node.

=head3 addChild($tree), addChildren(@trees), insertChild($index, $tree), insertChildren($index, @trees)

Attach nodes below this one.

=head3 removeChild($child_or_index), removeChildAt($index)

Detach a child and return it.

=head3 addSibling($tree), addSiblings(@trees), insertSibling($index, $tree), insertSiblings($index, @trees)

Attach nodes beside this one.

=head2 Reading

=head3 getNodeValue, getUID, getParent, getDepth, getHeight, height, getWidth, getIndex, size

Properties of the node.

=head3 getChild($index), getChildCount, getAllChildren

Access to the children.

=head3 getSibling($index), getSiblingCount, getAllSiblings

Access to the siblings.

=head3 isLeaf, isRoot, isFirstChild, isLastChild

Position of the node, 1 or 0.

=head2 Walking and maintenance

=head3 traverse($func, $post_func), accept($visitor), fixDepth, fixHeight, fixWidth

Visit all descendants; recompute cached values.

=head1 EXTENSION

=head2 node

Returns the L<Tree::Indexed::Node> of this object. It does not keep the object alive.

=head1 DIFFERENCES TO Tree::Simple

=over 4

=item * A node can hang in one place only. Attaching a node that already has a
parent, building a cycle, or attaching a C<cloneShallow> copy that has children
is fatal.

=item * An insertion that fails changes nothing.

=item * Do not use an object after calling C<DESTROY> on it.

=item * C<cloneShallow> is meant for reading; height and width follow changes of
the shared children only in the original.

=item * The result of C<< isa('Tree::Simple') >> is false unless you make the
class one.

=item * The internal hash keys C<_node>, C<_uid>, C<_depth>, C<_height> and
C<_width> do not exist.

=item * Do not modify the array that C<getAllChildren> returns in scalar
context.

=item * A value is stored as a string or number, not both (C<dualvar>).

=back

=head1 ENVIRONMENT

C<TREE_BACKEND=PP> uses the Pure-Perl backends (much slower, for comparison).

=head1 ACKNOWLEDGEMENTS

The behaviour, the messages and parts of the code follow L<Tree::Simple> by
Stevan Little, maintained by Ron Savage, distributed under the same terms as
Perl itself. The files in F<t/SimpleTree> are the tests of Tree::Simple 1.34.

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Milan Chrobok.

This is free software. You can redistribute it and/or modify it under either of
the following, at your option: the same terms as Perl 5 itself, or the GNU
General Public License, version 3 or any later version. See the F<LICENSE> file.

=cut
