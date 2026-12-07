=encoding UTF-8

=head1 NAME

Protobuf::Internal::Map - Internal XS implementation for map fields

=head1 VERSION

version 0.145

=head1 SYNOPSIS

    # This module is not intended for direct use.
    # It backs the hash-like interface for map fields in Protobuf messages.

=head1 DESCRIPTION

C<Protobuf::Internal::Map> provides the internal tied-hash implementation for
Protocol Buffers C<mapE<lt>K, VE<gt>> fields backed by the C<upb_Map> C
structure. Standard hash operations (C<FETCH>, C<STORE>, C<DELETE>, C<EXISTS>,
C<CLEAR>, C<SCALAR>) are implemented in XS, while iteration (C<FIRSTKEY>,
C<NEXTKEY>) and bulk conversion helpers (C<as_hash>, C<copy_from>) are
implemented in Perl.

=head1 METHODS

=head2 as_hash()

Returns a plain Perl hashref copy of all key-value pairs currently in the map.

=head2 copy_from($other)

Clears the map and copies all entries from C<$other> (another map field or
plain hashref).

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Protobuf::Internal::Repeated>

=cut

package Protobuf::Internal::Map;

use strict;
require Protobuf;
use warnings;

our $VERSION = '0.145';


use Protobuf::Internal::MapIterator;

sub TIEHASH {
    my ($class, $xs_obj) = @_;
    return $xs_obj;
}

# FETCH, STORE, DELETE, EXISTS, CLEAR, SCALAR are implemented in XS

sub FIRSTKEY {
    my ($self) = @_;
    my $iter = $self->_xs_new_iterator();
    $self->{_iter} = $iter;
    return $iter->next_key();
}

sub NEXTKEY {
    my ($self, $lastkey) = @_;
    my $iter = $self->{_iter};
    return unless $iter;
    my $key = $iter->next_key();
    delete $self->{_iter} unless defined $key;
    return $key;
}

sub as_hash {
    my ($self) = @_;
    my %hash;
    my $iter = $self->_xs_new_iterator();
    while (defined(my $key = $iter->next_key())) {
        $hash{$key} = $self->FETCH($key);
    }
    return \%hash;
}

sub copy_from {
    my ($self, $other) = @_;
    # Clear then copy all from other
    $self->CLEAR();
    my $h = $other->as_hash();
    foreach my $k (keys %$h) {
        $self->STORE($k, $h->{$k});
    }
    return;
}

package Protobuf::Internal::Map::Public;

sub as_hash {
    my ($self) = @_;
    my $tied = tied %$self;
    if ($tied) {
        return $tied->as_hash();
    } else {
        return { %$self };
    }
}

sub copy_from {
    my ($self, $other) = @_;
    my $tied = tied %$self;
    if ($tied) {
        my $other_tied = (ref($other) eq 'HASH') ? $other : (tied %$other);
        return $tied->copy_from($other_tied);
    } else {
        %$self = ();
        my $h = (ref($other) eq 'HASH') ? $other : $other->as_hash();
        my $cloner = \&Protobuf::Engine::PurePerl::_deep_clone;
        foreach my $k (keys %$h) {
            $self->{$k} = $cloner ? $cloner->($h->{$k}) : $h->{$k};
        }
        return;
    }
}

1;
