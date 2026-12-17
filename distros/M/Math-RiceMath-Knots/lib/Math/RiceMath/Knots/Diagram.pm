package Math::RiceMath::Knots::Diagram;
use strict;
use warnings;
use Math::RiceMath::Knots::Error;
our $VERSION = 'v0.1.2';
sub component_count { my ($pd) = @_; return $pd->component_count }

sub writhe {
    my ($pd) = @_;
    my $sum = 0;
    $sum += $pd->sign($_) for 0 .. $pd->crossing_count - 1;
    return $sum;
}

sub linking_number {
    my ( $pd, $i, $j ) = @_;
    my $invalid = 'Math::RiceMath::Knots::Error::InvalidInput';
    $invalid->throw( 'i', 'must be below component count' ) if $i < 0 || $i >= $pd->component_count;
    $invalid->throw( 'j', 'must differ from i and be below component count' )
        if $j < 0 || $j >= $pd->component_count || $j == $i;
    my $sum = 0;
    for my $x ( 0 .. $pd->crossing_count - 1 ) {
        my $r = $pd->roles($x);
        my ( $u, $o ) = map { $pd->component_of( $r->{$_} ) } qw(under_in over_in);
        $sum += $r->{positive} ? 1 : -1 if ( $u == $i && $o == $j ) || ( $u == $j && $o == $i );
    }
    return $sum / 2;
}
1;
__END__
=head1 NAME

Math::RiceMath::Knots::Diagram - exact diagram functions

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(PdCode component_count); print component_count(PdCode->unknot), "\n";

=head1 DESCRIPTION

C<component_count(pd)> counts components (empty: one); C<writhe(pd)> sums signs.
C<linking_number(pd,i,j)> halves intercomponent signs; invalid indices throw
C<InvalidInput:i> or C<InvalidInput:j>, checked in order.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
