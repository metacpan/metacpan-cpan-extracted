package Finance::Tax::Aruba::TouristLevy;
our $VERSION = '0.018';
use Moose;
use namespace::autoclean;

# ABSTRACT: Tourist levy (toeristenheffing) calculations for Aruba

# 9.5% of what the tourist paid for the use of the room, since 2010-09-01.
has rate => (
    is      => 'ro',
    isa     => 'Num',
    default => 0.095,
);

# What the tourist pays per day for an all-inclusive package counts for half
# of it (since 2014-01-01), plus the charges, but at least this much.
has all_inclusive_share => (
    is      => 'ro',
    isa     => 'Num',
    default => 0.5,
);

has all_inclusive_minimum => (
    is      => 'ro',
    isa     => 'Num',
    default => 162,
);

# A timeshare pays an amount for each night, by the kind of accommodation.
has timeshare_nightly => (
    is      => 'ro',
    isa     => 'HashRef[Num]',
    default => sub {
        return {
            studio      => 17,
            one_bedroom => 18.43,
            other       => 21.26,
        };
    },
);

# The levy is a percentage OF the amount the tourist paid, like BBO is: the
# price already contains it, nothing is added on top.
sub levy {
    my ($self, $paid) = @_;
    return $self->_round($paid * $self->rate);
}

# What is left of the price once the levy is set aside.
sub net {
    my ($self, $paid) = @_;
    return $self->_round($paid - $self->levy($paid));
}

# The amount the levy is worked out over for one day of an all-inclusive
# package: its share of the price plus the charges, and never less than the
# minimum.
sub all_inclusive_base {
    my ($self, $price, $charges) = @_;
    my $base = $price * $self->all_inclusive_share + ($charges // 0);
    return $self->_round($base < $self->all_inclusive_minimum
        ? $self->all_inclusive_minimum
        : $base);
}

sub all_inclusive_levy {
    my ($self, $price, $charges) = @_;
    return $self->levy($self->all_inclusive_base($price, $charges));
}

sub timeshare_levy {
    my ($self, $kind, $nights) = @_;
    my $night = $self->timeshare_nightly->{$kind // ''};
    die "Unknown timeshare accommodation: " . ($kind // '') . "\n"
        unless defined $night;
    return $self->_round($night * ($nights // 1));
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

Finance::Tax::Aruba::TouristLevy - Tourist levy (toeristenheffing) calculations for Aruba

=head1 VERSION

version 0.018

=head1 SYNOPSIS

    use Finance::Tax::Aruba::TouristLevy;

    my $levy = Finance::Tax::Aruba::TouristLevy->new;

    $levy->levy(100);               # 9.5, owed on a room of 100
    $levy->net(100);                # 90.5, what is left of the price
    $levy->all_inclusive_levy(300); # over half of 300, not under 162
    $levy->timeshare_levy(studio => 3);

=head1 DESCRIPTION

The tourist levy of Aruba is 9.5% of what a tourist pays for the use of a
hotel or lodging room, including charges such as service charge and energy
charge. It is not tax on turnover: a line that carries the levy carries no
BBO.

Like L<Finance::Tax::Aruba::BBO> the levy is a share of the amount that was
billed, not an amount added to it.

See L<https://www.impuesto.aw/hoeveel-toeristenheffing-moet-u-betalen>.

=head1 ATTRIBUTES

=head2 rate

The levy's rate, 0.095.

=head2 all_inclusive_share

The share of the price of an all-inclusive package that counts as what was
paid for the room, 0.5.

=head2 all_inclusive_minimum

The least the levy is worked out over for a day of an all-inclusive package,
162 (Afl).

=head2 timeshare_nightly

The levy for a night of a timeshare accommodation, by C<studio>,
C<one_bedroom> and C<other> (Afl).

=head1 METHODS

=head2 levy($paid)

=head2 net($paid)

=head2 all_inclusive_base($price, $charges)

=head2 all_inclusive_levy($price, $charges)

=head2 timeshare_levy($kind, $nights)

=head1 SEE ALSO

L<Finance::Tax::Aruba::BBO>

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
