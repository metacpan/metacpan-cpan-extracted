package Math::RiceMath::Knots::Moves;
use strict;
use warnings;
use Math::RiceMath::Knots::Pd;
our $VERSION = 'v0.1.2';

sub mirror {
    my ($pd) = @_;
    my $out = $pd;
    $out = $out->switched($_) for 0 .. $pd->crossing_count - 1;
    return $out;
}

sub root {
    my ( $parent, $x ) = @_;
    $x = $parent->[$x] while $parent->[$x] != $x;
    return $x;
}

sub seifert_circle_count {
    my ($pd) = @_;
    return 1 if !$pd->crossing_count;
    my @parent = 0 .. $pd->edge_count;
    for my $x ( 0 .. $pd->crossing_count - 1 ) {
        my $r = $pd->roles($x);
        $parent[ root( \@parent, $r->{under_in} ) ] = root( \@parent, $r->{over_out} );
        $parent[ root( \@parent, $r->{over_in} ) ]  = root( \@parent, $r->{under_out} );
    }
    return scalar grep { root( \@parent, $_ ) == $_ } 1 .. $pd->edge_count;
}

sub is_alternating {
    my ($pd) = @_;
    my ( @under, @over );
    for my $r ( @{ $pd->crossings } ) {
        $under[ $r->[0] ]++;
        $under[ $r->[2] ]++;
        $over[ $r->[1] ]++;
        $over[ $r->[3] ]++;
    }
    return !( grep { ( $under[$_] // 0 ) != 1 || ( $over[$_] // 0 ) != 1 } 1 .. $pd->edge_count );
}

sub is_kink {
    my ( $pd, $x ) = @_;
    my $r = $pd->roles($x);
    return $r->{under_out} == $r->{over_in} || $r->{over_out} == $r->{under_in};
}

sub kink_count {
    my ($pd) = @_;
    return scalar grep { is_kink( $pd, $_ ) } 0 .. $pd->crossing_count - 1;
}

sub remove_kinks {
    my ($pd) = @_;
    my $circles = 0;
    while (1) {
        my ($x) = grep { is_kink( $pd, $_ ) } 0 .. $pd->crossing_count - 1;
        last if !defined $x;
        my ( $next, $extra ) = $pd->smoothed($x);
        $circles += $extra - 1 if $extra > 1;
        $pd = $next;
    }
    return ( $pd, $circles );
}
1;
__END__
=head1 NAME

Math::RiceMath::Knots::Moves - diagram operations

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(PdCode mirror); my $m = mirror(PdCode->unknot);

=head1 DESCRIPTION

Diagram edits, oriented smoothing circles, alternation and kink removal.

=head1 FUNCTIONS

=head2 mirror(pd)

Returns the diagram with every crossing switched, preserving labels and orientation.

=head2 seifert_circle_count(pd)

Counts circles after oriented smoothing of all crossings; the empty code gives 1.

=head2 is_alternating(pd)

True if each edge joins an under pass to an over pass, including the empty code.

=head2 kink_count(pd)

Counts Reidemeister I kinks from the crossing roles; the empty code gives 0.

=head2 remove_kinks(pd)

Returns C<(diagram, extra_circles)> after repeatedly smoothing the first kink
and dropping its loop. Preserves the smoothing convention for crossing-free
circles; the empty code gives itself and 0. Propagates smoothing errors.
All five functions accept every valid PD code.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
