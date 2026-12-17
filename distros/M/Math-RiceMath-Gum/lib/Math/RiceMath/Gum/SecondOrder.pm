package Math::RiceMath::Gum::SecondOrder;
use strict;
use warnings;
use Math::RiceMath::Gum::Combine;
use Math::RiceMath::Gum::Jet qw(mixed_derivatives);
use Exporter 'import';
our @EXPORT_OK = qw(second_order_standard_uncertainty);
my ( $ROUND, $BAD, $VALUE, $FINITE, $CHECK, $LENGTH )
    = map { Math::RiceMath::Gum::Combine->can($_) }
    qw(_round _bad _value _finite _all_finite _check_len);
our $VERSION = 'v0.1.2';
sub _r { my ($v) = @_; return $ROUND->($v) }

sub second_order_standard_uncertainty {
    my ( $model, $x, $u, $work ) = @_;
    $BAD->( 'x', 'must hold at least one value' ) if !@{$x};
    $CHECK->( 'x', $x );
    $LENGTH->( 'u', $u, scalar @{$x} );
    for my $v ( @{$u} ) {
        $BAD->( 'u', 'must be finite and nonnegative' )
            if !$FINITE->($v) || $v < 0;
    }
    $LENGTH->( 'work', $work, scalar @{$x} );
    my ( $first, $correction ) = ( 0, 0 );
    for my $i ( 0 .. $#{$u} ) {
        my $ui2 = _r( $u->[$i] * $u->[$i] );
        my $ci  = 0;
        for my $j ( 0 .. $#{$u} ) {
            my $d = mixed_derivatives( $model, $x, $i, $j, $work );
            $ci = $d->{d_i} if $i == $j;
            my $s    = $d->{d_ij};
            my $uj2  = _r( $u->[$j] * $u->[$j] );
            my $term = _r( _r( _r( $s * $s ) / 2 ) + _r( $d->{d_i} * $d->{d_ijj} ) );
            $correction = _r( $correction + _r( _r( $term * $ui2 ) * $uj2 ) );
        }
        $first = _r( $first + _r( _r( $ci * $ci ) * $ui2 ) );
    }
    my $total = _r( $first + $correction );
    Math::RiceMath::Gum::Error::NoValue->throw('the second-order variance is negative')
        if $total < 0;
    return $VALUE->( sqrt $total );
}
1;
__END__

=head1 NAME

Math::RiceMath::Gum::SecondOrder - uncertainty with second-order normal terms See L<Math::RiceMath::Gum>.

=cut
