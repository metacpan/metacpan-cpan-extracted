package Finance::Tax::Aruba::StayTax;
our $VERSION = '0.018';
use Moose;
use namespace::autoclean;

# ABSTRACT: Special tax on stay (bijzondere belasting verblijf) for Aruba

# The tax office states the amounts in Afl. (with the USD amount beside it,
# worked out at Afl. 1.79), and Afl. is what is owed.
# Afl. per night for each occupied room.
has per_night => (
    is      => 'ro',
    isa     => 'Num',
    default => 5.37,
);

# Afl. per stay of a timeshare owner, by the kind of accommodation.
has timeshare_owner => (
    is      => 'ro',
    isa     => 'HashRef[Num]',
    default => sub {
        return {
            studio      => 17.90,
            one_bedroom => 26.85,
            other       => 44.75,
        };
    },
);

# What is owed over a number of room nights: the nights of every occupied
# room, a complimentary room as well.
sub tax {
    my ($self, $room_nights) = @_;
    return $self->_round($self->per_night * ($room_nights // 0));
}

# What a timeshare owner owes for one stay, whatever its length.
sub timeshare_owner_tax {
    my ($self, $kind, $stays) = @_;
    my $afl = $self->timeshare_owner->{ $kind // '' };
    die "Unknown timeshare accommodation: " . ($kind // '') . "\n"
        unless defined $afl;
    return $self->_round($afl * ($stays // 1));
}

sub _round {
    my ($self, $amount) = @_;
    return sprintf('%.2f', $amount) + 0;
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Finance::Tax::Aruba::StayTax - Special tax on stay (bijzondere belasting verblijf) for Aruba

=head1 VERSION

version 0.018

=head1 SYNOPSIS

    use Finance::Tax::Aruba::StayTax;

    my $tax = Finance::Tax::Aruba::StayTax->new;

    $tax->per_night;                  # 5.37, Afl. for a room for a night
    $tax->tax(7);                     # 37.59, a week in one room
    $tax->timeshare_owner_tax('studio');

=head1 DESCRIPTION

The special tax on stay is owed by the guests of a hotel, lodging room or
timeshare resort, who pay it to the operator, who pays it to the tax office
every month. It is an amount for each night for each occupied room, not a
share of the price, and a guest who is registered in Aruba owes none. A line
that carries the tax carries no BBO, nor does one that carries the
L<Finance::Tax::Aruba::TouristLevy>.

See L<https://www.impuesto.aw/bijzonder-belasting-verblijf>.

=head1 ATTRIBUTES

=head2 per_night

Afl. 5.37 (USD 3.00) for a night for an occupied room.

=head2 timeshare_owner

Afl. 17.90, 26.85 and 44.75 (USD 10, 15 and 25) for a stay of a timeshare
owner, by C<studio>, C<one_bedroom> and C<other>.

=head1 METHODS

=head2 tax($room_nights)

The tax over a number of room nights.

=head2 timeshare_owner_tax($kind, $stays)

The tax of a timeshare owner over a number of stays, one by default.

=head1 SEE ALSO

L<Finance::Tax::Aruba::TouristLevy>

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
