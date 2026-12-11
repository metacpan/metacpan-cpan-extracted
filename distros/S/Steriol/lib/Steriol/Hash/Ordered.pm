package Steriol::Hash::Ordered;

use v5.36;
use strict;
use warnings;

our $VERSION = '0.002';

# The object: { k => [keys in order], i => {key => index}, v => {key => value} }.

sub TIEHASH ($class, @pairs) {
    my $self = bless { k => [], i => {}, v => {} }, $class;
    while (@pairs) {
        my ($k, $v) = splice @pairs, 0, 2;
        $self->STORE($k, $v);
    }
    return $self;
}

sub FETCH ($self, $k) { $self->{v}{$k} }

sub STORE ($self, $k, $v) {
    unless (exists $self->{i}{$k}) {
        $self->{i}{$k} = @{ $self->{k} };
        push @{ $self->{k} }, $k;
    }
    $self->{v}{$k} = $v;
    return;
}

sub EXISTS ($self, $k) { exists $self->{i}{$k} }

sub DELETE ($self, $k) {
    return undef unless exists $self->{i}{$k};
    my $i = delete $self->{i}{$k};
    splice @{ $self->{k} }, $i, 1;
    $self->{i}{ $self->{k}[$_] } = $_ for $i .. $#{ $self->{k} };
    return delete $self->{v}{$k};
}

sub CLEAR ($self) {
    @{ $self->{k} } = ();
    %{ $self->{i} } = ();
    %{ $self->{v} } = ();
    return;
}

sub FIRSTKEY ($self) { $self->{k}[0] }

sub NEXTKEY ($self, $last) {
    my $i = $self->{i}{$last};
    return defined $i ? $self->{k}[ $i + 1 ] : undef;
}

sub SCALAR ($self) { scalar @{ $self->{k} } }

sub keys_in_order ($self) { @{ $self->{k} } }

# The slot of a key's value, for the decoder: adds the key when it is new.
sub _slot ($self, $k) {
    $self->STORE($k, undef) unless exists $self->{i}{$k};
    return \$self->{v}{$k};
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Hash::Ordered - a minimal tied hash that keeps insertion order

=head1 SYNOPSIS

    use Steriol::Hash::Ordered;

    tie my %h, 'Steriol::Hash::Ordered', b => 1, a => 2;
    $h{c} = 3;
    say join ',', keys %h;      # b,a,c

    # what the decoder gives with ordered_hashes => 1:
    my $rec = Steriol::Decoder->new({ ordered_hashes => 1 })->decode($doc);
    say join ',', keys %$rec;   # the order in the document

=head1 DESCRIPTION

In Steriol a hash is written in an order, and that order means something to
rud1 (a record's fields). The decoder option C<ordered_hashes> ties every
decoded hash to this class so the order survives; the encoder writes a hash
tied to this class in its order, even with C<canonical>.

Storing a new key appends it; storing an existing key keeps its place.
Deleting a key costs time linear in the number of keys.

=head1 METHODS

The tie interface (C<TIEHASH>, C<FETCH>, C<STORE>, C<EXISTS>, C<DELETE>,
C<CLEAR>, C<FIRSTKEY>, C<NEXTKEY>, C<SCALAR>), and:

=head2 keys_in_order

    my @keys = tied(%h)->keys_in_order;

=head2 TIEHASH

    tie my %h, 'Steriol::Hash::Ordered', @initial_pairs;

=head2 FETCH, STORE, EXISTS, DELETE, CLEAR, FIRSTKEY, NEXTKEY, SCALAR

The tie interface. STORE of a new key appends it; DELETE removes it from
the order; iteration follows the order.

=head1 SEE ALSO

L<Steriol::Decoder>, L<Steriol::Encoder>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
