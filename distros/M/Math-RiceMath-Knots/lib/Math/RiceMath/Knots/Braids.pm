package Math::RiceMath::Knots::Braids;

use strict;
use warnings;
use Math::RiceMath::Knots::Error;
use Math::RiceMath::Knots::Pd;

our $VERSION = 'v0.1.1';

my $MAX_STRANDS = 16;

sub _check_touched {
    my ($b)     = @_;
    my %touched = map { ( abs($_) - 1 => 1, abs $_ => 1 ) } @{ $b->letters };
    return if !grep { !$touched{$_} } 0 .. $b->strands - 1;
    Math::RiceMath::Knots::Error::InvalidInput->throw( 'b',
        'every strand position must take part in a letter' );
    return;
}

sub _roles {
    my ( $l, @e ) = @_;
    my ( $a_in, $b_in, $a_out, $b_out ) = @e;
    my ( $ui,   $uo,   $oi,    $oo ) = $l > 0 ? ( $b_in, $b_out, $a_in, $a_out ) : @e[ 0, 2, 1, 3 ];
    return Math::RiceMath::Knots::Pd::Roles->new(
        under_in  => $ui,
        under_out => $uo,
        over_in   => $oi,
        over_out  => $oo,
        positive  => $l > 0 ? 1 : 0
    );
}

sub braid_closure {
    my ($b) = @_;
    my $n = $b->strands;
    _check_touched($b);
    my @cur   = 1 .. $MAX_STRANDS;
    my @first = @cur;
    my $fresh = $n + 1;
    my @roles;
    for my $l ( @{ $b->letters } ) {
        my $i = abs($l) - 1;
        my ( $a_out, $b_out ) = ( $fresh, $fresh + 1 );
        push @roles, _roles( $l, $cur[$i], $cur[ $i + 1 ], $a_out, $b_out );
        $fresh += 2;
        ( $cur[ $i + 1 ], $cur[$i] ) = ( $a_out, $b_out );
    }
    for my $p ( 0 .. $n - 1 ) {
        for my $r (@roles) {
            for my $e (qw(under_out over_out)) {
                $r->{$e} = $first[$p] if $r->{$e} == $cur[$p];
            }
        }
    }
    return Math::RiceMath::Knots::Pd::PdCode->from_oriented( \@roles );
}

sub exponent_sum {
    my ($b) = @_;
    my $sum = 0;
    $sum += $_ > 0 ? 1 : -1 for @{ $b->letters };
    return $sum;
}

1;

__END__

=head1 NAME

Math::RiceMath::Knots::Braids - closure of a braid word and its exponent sum

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(BraidWord braid_closure); my $pd = braid_closure( BraidWord->new( 2, [1] ) );

=head1 DESCRIPTION

Port of the Rust module C<braids>.

=head1 FUNCTIONS

=head2 braid_closure

The closure of a braid word as a C<PdCode>. Every strand position must take part in a
letter, else an C<InvalidInput> error named C<b> is thrown.

=head2 exponent_sum

The number of positive letters minus the number of negative letters.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
