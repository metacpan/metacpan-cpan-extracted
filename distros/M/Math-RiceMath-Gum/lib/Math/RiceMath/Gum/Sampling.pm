package Math::RiceMath::Gum::Sampling;
use strict;
use warnings;
use POSIX qw(pow);
use Math::RiceMath::Gum::Combine;
use Math::RiceMath::Gum::Scalar;
use Exporter 'import';
our @EXPORT_OK = qw(uniform_open sample);
my $DIVIDE = Math::RiceMath::Gum::Scalar->can('_divide');
my ( $ROUND, $BAD, $VALUE, $CHECK )
    = map { Math::RiceMath::Gum::Combine->can($_) } qw(_round _bad _value _all_finite);
our $VERSION = 'v0.1.2';
sub _r { my ($v) = @_; return $ROUND->($v) }

sub uniform_open {
    my ($bits) = @_;
    my $shift = $Math::RiceMath::Gum::Combine::PRECISION == 32 ? 41 : 12;
    return ( ( $bits >> $shift ) + 0.5 ) * 2**( -64 + $shift );
}
sub _u { my ($rng) = @_; return uniform_open( $rng->next_u64 ) }

sub _normal {
    my ($rng) = @_;
    my ( $u1, $u2 ) = ( _u($rng), _u($rng) );
    my $r = _r( sqrt( -_r( 2 * _r( log $u1 ) ) ) );
    return _r( $r * _r( cos( _r( _r( 2 * _r( atan2( 0, -1 ) ) ) * $u2 ) ) ) );
}

sub _gamma {
    my ( $alpha, $rng ) = @_;
    if ( $alpha < 1 ) {
        my $g = _gamma( _r( $alpha + 1 ), $rng );
        my $u = _u($rng);
        return _r( $g * _r( pow( $u, _r( $DIVIDE->( 1, $alpha ) ) ) ) );
    }
    my $d = _r( $alpha - _r( 1 / 3 ) );
    my $c = _r( 1 / _r( sqrt( _r( 9 * $d ) ) ) );
    for ( 1 .. 1000 ) {
        my $z = _normal($rng);
        my $v = _r( 1 + _r( $c * $z ) );
        next if $v <= 0;
        $v = _r( _r( $v * $v ) * $v );
        my $u = _u($rng);
        return _r( $d * $v )
            if _r( log $u )
            < _r(
            _r( _r( _r( _r( 0.5 * $z ) * $z ) + $d ) - _r( $d * $v ) ) + _r( $d * _r( log $v ) ) );
    }
    return Math::RiceMath::Gum::Error::NoConvergence->throw('gamma sampler exceeded 1000 rounds');
}

sub _validate {
    my ($d) = @_;
    my $kind = $d->{kind};
    $BAD->( 'distribution', 'unknown kind' )
        if $kind !~ /^(?:normal|rectangular|triangular|arcsine|student_t)$/x;
    my @names
        = $kind eq 'normal'     ? qw(mean standard_deviation)
        : $kind eq 'student_t'  ? qw(mean scale degrees_of_freedom)
        : $kind eq 'triangular' ? qw(lower mode upper)
        :                         qw(lower upper);
    for my $name (@names) {
        my $v = $d->{$name};
        $CHECK->( $name, [$v] );
        $BAD->( $name, 'must be nonnegative' )
            if ( $name eq 'scale' || $name eq 'standard_deviation' ) && $v < 0;
        $BAD->( $name, 'must be positive' ) if $name eq 'degrees_of_freedom' && $v <= 0;
        $BAD->( $name, 'must lie between lower and upper' )
            if $name eq 'mode' && ( $v < $d->{lower} || $v > $d->{upper} );
        $BAD->( $name, 'must be greater than lower' ) if $name eq 'upper' && $v <= $d->{lower};
    }
    return;
}

sub sample {
    my ( $d, $rng ) = @_;
    _validate($d);
    my $kind = $d->{kind};
    my $y;
    if ( $kind eq 'normal' ) {
        $y = _r( $d->{mean} + _r( $d->{standard_deviation} * _normal($rng) ) );
    }
    elsif ( $kind eq 'student_t' ) {
        my $z  = _normal($rng);
        my $nu = $d->{degrees_of_freedom};
        my $g  = _r( 2 * _gamma( _r( 0.5 * $nu ), $rng ) );
        my $t  = _r( $DIVIDE->( $z, _r( sqrt( _r( $g / $nu ) ) ) ) );
        $y = _r( $d->{mean} + _r( $d->{scale} * $t ) );
    }
    else {
        my $u = _u($rng);
        my ( $lo, $hi ) = @{$d}{qw(lower upper)};
        my $width = _r( $hi - $lo );
        if    ( $kind eq 'rectangular' ) { $y = _r( $lo + _r( $width * $u ) ); }
        elsif ( $kind eq 'arcsine' ) {
            $y = _r(
                _r( 0.5 * _r( $lo + $hi ) ) + _r(
                    _r( 0.5 * $width ) * _r( sin( _r( _r( atan2( 0, -1 ) ) * _r( $u - 0.5 ) ) ) )
                )
            );
        }
        else {
            my $mode = $d->{mode};
            my $fc   = _r( _r( $mode - $lo ) / $width );
            $y
                = $u < $fc
                ? _r( $lo + _r( sqrt( _r( _r( $u * $width ) * _r( $mode - $lo ) ) ) ) )
                : _r( $hi - _r( sqrt( _r( _r( _r( 1 - $u ) * $width ) * _r( $hi - $mode ) ) ) ) );
        }
    }
    return $VALUE->($y);
}

package Math::RiceMath::Gum::Distribution;    ## no critic (Modules::ProhibitMultiplePackages) -- one file per Rust module
sub new { my ( $class, %arg ) = @_; return bless {%arg}, $class; }

package Math::RiceMath::Gum::RandomSource;    ## no critic (Modules::ProhibitMultiplePackages) -- one file per Rust module
sub new { my ( $class, %arg ) = @_; return bless {%arg}, $class; }
sub next_u64 { my ($self) = @_; return $self->{next_u64}->(); }
1;
__END__

=head1 NAME

Math::RiceMath::Gum::Sampling - deterministic draws from a caller's random source See L<Math::RiceMath::Gum>.

=cut
