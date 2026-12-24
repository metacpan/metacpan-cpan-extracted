package Tree::Indexed::PP;
# Pure-Perl backend. Contract is identical to Tree::Indexed::XS:
# root = 1, "no node" = 0, depth(root) = 0, leaf height = 0.
our $VERSION = '1.00';

use strict;
use warnings;
use Carp qw(croak);

my @fields = qw(parent first_child last_child prev_sibling next_sibling);

sub new {
    my ($class) = @_;
    my $self = bless { id => 1, state => [], freed => [], track => 0 }, $class;
    $self->{$_} = [] for @fields;
    $self->add_node();    # the root
    return $self;
}

sub root       { 1 }
sub next_index { $_[0]{id} }

sub add_node {
    my ($self) = @_;
    my $idx = @{ $self->{freed} } ? pop @{ $self->{freed} } : $self->{id}++;
    $self->{state}[$idx] = 0;    # 0 live, 1 held, 2 free
    $self->{$_}[$idx] = 0 for @fields;
    ($self->{cheight}[$idx], $self->{cwidth}[$idx]) = (1, 1);
    return $idx;
}

sub _check {
    my ($self, $id) = @_;
    my $n = int($id // 0);
    croak "Invalid node id $n"
      if $n < 1 || $n >= $self->{id} || $self->{state}[$n] == 2;
    return $n;
}

# get / set / *_get / *_set for every link field
for my $field (@fields) {
    my $get = sub { $_[0]{$field}[ $_[0]->_check($_[1]) ] };
    my $set = sub {
        my ($self, $idx, $val) = @_;
        $idx = $self->_check($idx);
        $val = int($val // 0);
        $val = $self->_check($val) if $val != 0;
        $self->{$field}[$idx] = $val;
        return;
    };
    no strict 'refs';
    *{$field}       = sub { @_ > 2 ? &$set : &$get };
    *{"${field}_get"} = $get;
    *{"${field}_set"} = $set;
}

sub is_root { $_[0]{parent}[ $_[0]->_check($_[1]) ]      ? 0 : 1 }
sub is_leaf { $_[0]{first_child}[ $_[0]->_check($_[1]) ] ? 0 : 1 }

sub children {
    my ($self, $idx) = @_;
    $idx = 1 if @_ < 2;
    my $n = int($idx // 0);
    return if $n < 1 || $n >= $self->{id} || $self->{state}[$n] == 2;
    my @out;
    for (my $cur = $self->{first_child}[$n]; $cur; $cur = $self->{next_sibling}[$cur]) {
        push @out, $cur;
    }
    return @out;
}

sub depth {
    my ($self, $idx) = @_;
    $idx = $self->_check($idx);
    my $d = 0;
    $d++ while ($idx = $self->{parent}[$idx]);
    return $d;
}

sub size {
    my ($self, $idx) = @_;
    my @stack = ($self->_check($idx));
    my $count = 0;
    while (@stack) {
        $count++;
        push @stack, $self->children(pop @stack);
    }
    return $count;
}

# the node and everything below it, parents before their children
sub preorder {
    my ($self, $idx) = @_;
    my $start = $self->_check($idx);
    my ($first, $next, $parent) = @$self{qw(first_child next_sibling parent)};
    my @out;
    my $cur = $start;
    while (1) {
        # links written by hand can form a ring
        croak "preorder: broken links" if @out >= $self->{id} - 1;
        push @out, $cur;
        my $n = $first->[$cur];
        while (!$n && $cur != $start) {
            $n = $next->[$cur] or $cur = $parent->[$cur] or last;
        }
        last unless $n;
        $cur = $n;
    }
    return @out;
}

# number of leaves
sub width {
    my ($self, $idx) = @_;
    my @stack = ($self->_check($idx));
    my $leaves = 0;
    while (@stack) {
        my @kids = $self->children(pop @stack);
        @kids ? push(@stack, @kids) : $leaves++;
    }
    return $leaves;
}

sub height {
    my ($self, $idx) = @_;
    my @stack = ([ $self->_check($idx), 0 ]);
    my $max = 0;
    while (@stack) {
        my ($node, $h) = @{ pop @stack };
        $max = $h if $h > $max;
        push @stack, map { [ $_, $h + 1 ] } $self->children($node);
    }
    return $max;
}

# pos: undef or < 0 appends, 0 prepends, otherwise the new index
sub attach_child {
    my ($self, $pid, $idx, $pos) = @_;
    my ($p, $i) = (int($pid // 0), int($idx // 0));
    my $ok = $p >= 1 && $p < $self->{id} && $i > 1 && $i < $self->{id} && $p != $i
      && $self->{state}[$p] == 0 && $self->{state}[$i] != 2;
    for (my $a = $p; $ok && $a; $a = $self->{parent}[$a]) { $ok = 0 if $a == $i }
    croak "Cannot attach node $i to $p" unless $ok;

    $self->_detach($i) if $self->{parent}[$i];
    my ($parent, $first, $last, $prev, $next) = @{$self}{@fields};

    if ($self->{track}) {
        # like Tree::Simple: a leaf gives up its own width, and the height
        # only grows here
        my ($height, $width) = @{$self}{qw(cheight cwidth)};
        my $delta = $width->[$i] - ($first->[$p] ? 0 : 1);
        my $h = $height->[$i];
        for (my $n = $p; $n; $n = $parent->[$n]) { $width->[$n] += $delta }
        for (my $n = $p; $n && $height->[$n] <= $h; $n = $parent->[$n]) {
            $height->[$n] = ++$h;
        }
    }

    $pos = defined $pos ? int($pos) : -1;
    my ($before, $after) = ($last->[$p], 0);    # default: append, O(1)
    if ($pos >= 0) {
        ($before, $after) = (0, $first->[$p]);
        for (my $n = 0; $n < $pos && $after; $n++) {
            ($before, $after) = ($after, $next->[$after]);
        }
    }
    ($parent->[$i], $prev->[$i], $next->[$i]) = ($p, $before, $after);
    if ($before) { $next->[$before] = $i } else { $first->[$p] = $i }
    if ($after)  { $prev->[$after]  = $i } else { $last->[$p]  = $i }
    return $i;
}

sub _unlink {
    my ($self, $i) = @_;
    my ($parent, $first, $last, $prev, $next) = @{$self}{@fields};
    my ($p, $b, $a) = ($parent->[$i], $prev->[$i], $next->[$i]);
    if ($b) { $next->[$b] = $a } else { $first->[$p] = $a }
    if ($a) { $prev->[$a] = $b } else { $last->[$p]  = $b }
    $parent->[$i] = $prev->[$i] = $next->[$i] = 0;
}

sub remove_node {
    my ($self, $idx) = @_;
    $idx = $self->_check($idx);
    croak "Cannot remove the root node" if $idx == 1;
    croak "Node $idx is not attached"   unless $self->{parent}[$idx];
    $self->_detach($idx);
    return $idx;
}

sub insert_at {
    my ($self, $pid, $pos) = @_;
    $pid = $self->_check($pid);
    my $idx = $self->add_node();
    $self->attach_child($pid, $idx, $pos);
    return $idx;
}

sub add_child { $_[0]->insert_at($_[1], -1) }

# Cached height/width with Tree::Simple semantics (leaf = 1), maintained by
# attach_child/remove_node once track_metrics is on.
sub cached_height { $_[0]{cheight}[ $_[0]->_check($_[1]) ] }
sub cached_width  { $_[0]{cwidth}[ $_[0]->_check($_[1]) ] }
sub track_metrics { $_[0]{track} = $_[1] ? 1 : 0; return }

sub set_metrics {
    my ($self, $idx, $height, $width) = @_;
    $idx = $self->_check($idx);
    ($self->{cheight}[$idx], $self->{cwidth}[$idx]) = ($height, $width);
    return;
}

# give a row back; with children it is kept until the last one has left
sub release_node {
    my ($self, $idx) = @_;
    $idx = $self->_check($idx);
    croak "Cannot release the root node" if $idx == 1;
    $self->{state}[$idx] = 1;
    $self->_reap($idx);
    return;
}

sub _reap {
    my ($self, $idx) = @_;
    while ($idx && $self->{state}[$idx] == 1 && !$self->{first_child}[$idx]) {
        my $p = $self->{parent}[$idx];
        $self->_unlink($idx) if $p;
        $self->{state}[$idx] = 2;
        push @{ $self->{freed} }, $idx;
        $idx = $p;
    }
}

# unlink and repair the cached metrics
sub _detach {
    my ($self, $idx) = @_;
    my $p = $self->{parent}[$idx];
    $self->_unlink($idx);
    if ($self->{track}) {
        $self->refit_height($p);
        $self->refit_width($p);
    }
    $self->_reap($p);
}

sub refit_height {
    my ($self, $idx) = @_;
    for ($idx = $self->_check($idx); $idx; $idx = $self->{parent}[$idx]) {
        my $max = 0;
        for ($self->children($idx)) {
            $max = $self->{cheight}[$_] if $self->{cheight}[$_] > $max;
        }
        last if $self->{cheight}[$idx] == $max + 1;
        $self->{cheight}[$idx] = $max + 1;
    }
}

sub refit_width {
    my ($self, $idx) = @_;
    for ($idx = $self->_check($idx); $idx; $idx = $self->{parent}[$idx]) {
        my $sum = 0;
        $sum += $self->{cwidth}[$_] for $self->children($idx);
        $self->{cwidth}[$idx] = $sum;
    }
}

# iterative pre/post-order walk; a callback returning 'ABORT' stops it
sub traverse {
    my ($self, $root_idx, $pre_func, $post_func) = @_;
    my @stack = ([ $self->_check($root_idx), 0 ]);
    while (@stack) {
        my ($idx, $stage) = @{ pop @stack };
        my $func = $stage ? $post_func : $pre_func;
        if ($func) {
            my $res = $func->($idx);
            return if ($res // '') eq 'ABORT';
        }
        next if $stage;
        push @stack, [ $idx, 1 ], map { [ $_, 0 ] } reverse $self->children($idx);
    }
    return;
}

1;

__END__

=encoding utf8

=head1 NAME

Tree::Indexed::PP - Pure-Perl backend of Tree::Indexed

=head1 SYNOPSIS

    use Tree::Indexed;
    my $tree = Tree::Indexed->new(backend => 'pp');

=head1 DESCRIPTION

Do not load this module directly; use L<Tree::Indexed>, which also documents
all methods. Both backends behave the same.

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Milan Chrobok.

This is free software. You can redistribute it and/or modify it under either of
the following, at your option: the same terms as Perl 5 itself, or the GNU
General Public License, version 3 or any later version. See the F<LICENSE> file.

=cut
