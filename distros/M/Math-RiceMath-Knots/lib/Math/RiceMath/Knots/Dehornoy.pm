package Math::RiceMath::Knots::Dehornoy;
use strict;
use warnings;
use Math::RiceMath::Knots::Braid;
use Math::RiceMath::Knots::Poly;
use Math::RiceMath::Knots::Error;
our $VERSION = 'v0.1.1';
my $NO      = 'Math::RiceMath::Knots::Error::NoValue';
my $INVALID = 'Math::RiceMath::Knots::Error::InvalidInput';
my $P       = 'Math::RiceMath::Knots::Poly::LaurentPoly';

sub find_handle {
    my ($w) = @_;
    for my $k ( 0 .. $#{$w} ) {
        my $i = abs $w->[$k];
        for ( my $j = $k - 1; $j >= 0; $j-- ) {
            next              if abs( $w->[$j] ) != $i && abs( $w->[$j] ) != $i - 1;
            return ( $j, $k ) if $w->[$j] == -$w->[$k];
            last;
        }
    }
    return;
}

sub reduce_word {
    my (@w) = @_;
    while ( my @h = find_handle( \@w ) ) {
        my ( $j, $k ) = @h;
        my $i = abs $w[$j];
        my $e = $w[$j] <=> 0;
        my @middle;
        for my $l ( @w[ $j + 1 .. $k - 1 ] ) {
            push @middle,
                abs($l) == $i + 1 ? ( -$e * ( $i + 1 ), ( $l <=> 0 ) * $i, $e * ( $i + 1 ) ) : $l;
        }
        splice @w, $j, $k - $j + 1, @middle;
        $NO->throw('work word exceeds 4096 letters') if @w > 4096;
    }
    return \@w;
}

sub handle_reduce {
    my ($b) = @_;
    my $w = reduce_word( @{ $b->letters } );
    $NO->throw('reduced word exceeds 64 letters') if @{$w} > 64;
    return Math::RiceMath::Knots::Braid->new( $b->strands, $w );
}
sub is_trivial_braid { my ($b) = @_; return @{ reduce_word( @{ $b->letters } ) } == 0 }

sub quotient {
    my ( $a, $b ) = @_;
    $INVALID->throw( 'b', 'must have the strands of a' ) if $a->strands != $b->strands;
    return reduce_word( @{ $a->inverse->letters }, @{ $b->letters } );
}
sub braids_equal { my ( $a, $b ) = @_; return @{ quotient( $a, $b ) } == 0 }

sub sigma_compare {
    my ( $a, $b ) = @_;
    my $w = quotient( $a, $b );
    return 0 if !@{$w};
    my $low = $w->[0];
    for my $l ( @{$w} ) { $low = $l if abs($l) < abs($low) }
    return $low > 0 ? -1 : 1;
}

sub burau_matrix {
    my ( $b, $out ) = @_;
    my $n = $b->strands;
    $INVALID->throw( 'out', 'matrix needs strands squared entries' ) if @{$out} < $n * $n;
    for my $k ( 0 .. $n * $n - 1 ) { $out->[$k] = $k % ( $n + 1 ) == 0 ? $P->one : $P->zero }
    for my $l ( @{ $b->letters } ) {
        my $i = abs($l) - 1;
        for my $r ( 0 .. $n - 1 ) {
            my $at = $r * $n + $i;
            my ( $col_a, $col_b ) = @{$out}[ $at, $at + 1 ];
            my $s = $l > 0 ? $col_a->shifted(1) : $col_b->shifted(-1);
            @{$out}[ $at, $at + 1 ]
                = $l > 0
                ? ( $col_a->checked_sub($s)->checked_add($col_b), $s )
                : ( $s, $col_a->checked_add( $col_b->checked_sub($s) ) );
        }
    }
    return $n * $n;
}
1;
__END__
=head1 NAME

Math::RiceMath::Knots::Dehornoy - exact braid functions

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(BraidWord handle_reduce); my $b = handle_reduce( BraidWord->new( 2, [ 1, -1 ] ) );

=head1 DESCRIPTION

C<handle_reduce(b)> returns at most 64 letters; C<is_trivial_braid(b)> tests identity;
C<braids_equal(a,b)> tests equality; C<sigma_compare(a,b)> gives -1/0/1.
Strand mismatch: C<InvalidInput:b>; above 4096 work letters: C<NoValue>.
C<burau_matrix(b,out)> writes row-major polynomials and returns their count;
extra entries remain untouched. Errors: C<InvalidInput:out> or C<NoValue> on overflow.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
