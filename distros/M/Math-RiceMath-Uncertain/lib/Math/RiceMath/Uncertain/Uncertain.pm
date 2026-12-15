package Math::RiceMath::Uncertain::Uncertain;
## no critic (Modules::ProhibitMultiplePackages) -- VarId belongs to the same Rust module.
package Math::RiceMath::Uncertain::VarId;
use strict;
use warnings;
use Math::BigInt;
use Math::RiceMath::Uncertain::Error;
my $next_id = Math::BigInt->new(0);

sub new {
    my ($class) = @_;
    Math::RiceMath::Uncertain::Error::VarIdExhausted->throw()
        if $next_id >= Math::BigInt->new('18446744073709551615');
    return bless { value => ( $next_id++ )->bstr() }, $class;
}

package Math::RiceMath::Uncertain::Uncertain;
use POSIX      ();
use List::Util qw(max reduce);
use Exporter 'import';
our @EXPORT_OK = qw(covariance correlation covariance_matrix correlated_values erf erfc gamma);

sub new {
    my ( $class, $nominal, $std_dev ) = @_;
    Math::RiceMath::Uncertain::Error::InvalidStdDev->throw()
        if POSIX::isnan($std_dev) || $std_dev < 0;
    my $value = $class->exact($nominal);
    $value->{derivatives} = [ [ Math::RiceMath::Uncertain::VarId->new(), 1 ] ];
    $value->{std_devs}    = [$std_dev];
    return $value;
}

sub exact {
    my ( $class, $value ) = @_;
    return bless { nominal => $value, derivatives => [], std_devs => [] }, $class;
}
sub nominal     { my ($self) = @_; return $self->{nominal} }
sub derivatives { my ($self) = @_; return $self->{derivatives} }

sub std_dev {
    my ($self) = @_;
    my @terms = map { $self->{derivatives}[$_][1] * $self->{std_devs}[$_] }
        0 .. $#{ $self->{derivatives} };
    return
        reduce { POSIX::isnan($a) || POSIX::isnan($b) ? POSIX::nan() : POSIX::hypot( $a, $b ) } 0,
        @terms;
}
sub variance { my ($self) = @_; return covariance( $self, $self ) }

sub _scaled_covariance {
    my ( $a, $b, $sa, $sb ) = @_;
    my %indices = map { $b->{derivatives}[$_][0]{value} => $_ } 0 .. $#{ $b->{derivatives} };
    my $sum     = 0;
    for my $i ( 0 .. $#{ $a->{derivatives} } ) {
        my $j = $indices{ $a->{derivatives}[$i][0]{value} };
        next if !defined $j;
        $sum += ( $a->{derivatives}[$i][1] * $a->{std_devs}[$i] / $sa )
            * ( $b->{derivatives}[$j][1] * $b->{std_devs}[$j] / $sb );
    }
    return $sum;
}
sub covariance { my ( $a, $b ) = @_; return _scaled_covariance( $a, $b, 1, 1 ) }

sub correlation {
    my ( $a,  $b )  = @_;
    my ( $sa, $sb ) = ( $a->std_dev(), $b->std_dev() );
    return $sa == 0 || $sb == 0 ? POSIX::nan() : _scaled_covariance( $a, $b, $sa, $sb );
}

sub covariance_matrix {
    my ($values) = @_;
    my @out;
    for my $a ( @{$values} ) {
        push @out, [ map { covariance( $a, $_ ) } @{$values} ];
    }
    return \@out;
}
sub _fail { my ($kind) = @_; return "Math::RiceMath::Uncertain::Error::$kind"->throw() }

sub _cholesky {
    my ($cov)   = @_;
    my @entries = map { @{$_} } @{$cov};
    _fail('NonFiniteCovariance') if grep { !POSIX::isfinite($_) } @entries;
    my $scale = max( 0, map { abs($_) } @entries );
    my $tol   = 1e-12 * $scale;
    for my $i ( 0 .. $#{$cov} ) {
        _fail('NotSymmetric') if grep { abs( $cov->[$i][$_] - $cov->[$_][$i] ) > $tol } 0 .. $i - 1;
    }
    my @lower = map { [ (0) x @{$cov} ] } @{$cov};
    for my $i ( 0 .. $#{$cov} ) {
        for my $j ( 0 .. $i ) {
            my $r = $i == $j ? $cov->[$i][$i] : 0.5 * $cov->[$i][$j] + 0.5 * $cov->[$j][$i];
            for my $k ( 0 .. $j - 1 ) { $r -= $lower[$i][$k] * $lower[$j][$k] }
            _fail('NotPositiveSemidefinite') if !POSIX::isfinite($r);
            if ( $i == $j ) {
                _fail('NotPositiveSemidefinite') if $r < -$tol;
                $lower[$i][$j] = sqrt( $r > 0 ? $r : 0 );
            }
            elsif ( $lower[$j][$j] == 0 ) {
                _fail('NotPositiveSemidefinite') if abs($r) > $tol;
            }
            else {
                $lower[$i][$j] = $r / $lower[$j][$j];
                _fail('NotPositiveSemidefinite') if !POSIX::isfinite( $lower[$i][$j] );
            }
        }
    }
    return \@lower;
}

sub correlated_values {
    my ( $nominals, $cov ) = @_;
    _fail('DimensionMismatch') if @{$cov} != @{$nominals} || grep { @{$_} != @{$nominals} } @{$cov};
    my $lower = _cholesky($cov);
    my @ids   = map { Math::RiceMath::Uncertain::VarId->new() } @{$nominals};
    my @out;
    for my $i ( 0 .. $#{$nominals} ) {
        my @columns = grep { $lower->[$i][$_] != 0 } 0 .. $i;
        push @out,
            bless {
            nominal     => $nominals->[$i],
            derivatives => [ map { [ $ids[$_], $lower->[$i][$_] ] } @columns ],
            std_devs    => [ (1) x @columns ]
            },
            __PACKAGE__;
    }
    return \@out;
}

sub _digamma {
    my ($x) = @_;
    return POSIX::nan()
        if POSIX::isnan($x) || $x == -POSIX::HUGE_VAL() || ( $x <= 0 && $x == POSIX::floor($x) );
    my $pi = 4 * atan2( 1, 1 );
    if ( $x < -32 ) {
        my $r = $x - POSIX::round($x);
        return _digamma( 1 - $x ) - $pi * cos( $pi * $r ) / sin( $pi * $r );
    }
    my $correction = 0;
    while ( $x < 16 ) { $correction -= 1 / $x; $x += 1 }
    my $z      = 1 / $x / $x;
    my $series = 3617 / 8160;
    for my $c ( 1 / 12, 691 / 32760, 1 / 132, 1 / 240, 1 / 252, 1 / 120, 1 / 12 ) {
        $series = $c - $z * $series;
    }
    $series *= $z;
    return $correction + log($x) - 0.5 / $x - $series;
}

sub _special {
    my ( $value, $name ) = @_;
    my $x = $value->{nominal};
    my $y = POSIX->can( $name eq 'gamma' ? 'tgamma' : $name )->($x);
    my $d
        = $name eq 'gamma'
        ? POSIX::exp( POSIX::lgamma($x) ) * _digamma($x)
        : 2 / sqrt( 4 * atan2( 1, 1 ) ) * POSIX::exp( -$x * $x );
    $d = -$d if $name eq 'erfc' || ( $name eq 'gamma' && POSIX::signbit($y) );
    my $out = __PACKAGE__->exact($y);
    $out->{derivatives} = [ map { [ $_->[0], $_->[1] * $d ] } @{ $value->{derivatives} } ];
    $out->{std_devs}    = [ @{ $value->{std_devs} } ];
    return $out;
}
sub erf   { my ($value) = @_; return _special( $value, 'erf' ) }
sub erfc  { my ($value) = @_; return _special( $value, 'erfc' ) }
sub gamma { my ($value) = @_; return _special( $value, 'gamma' ) }
1;

=head1 NAME

Math::RiceMath::Uncertain::Uncertain - uncertain values with input identities

=head1 SYNOPSIS

    use Math::RiceMath::Uncertain qw(Uncertain covariance);
    my $x = Uncertain()->new( 2, 0.5 );

=head1 DESCRIPTION

Tracks measured inputs and derivatives. See L<Math::RiceMath::Uncertain/FUNCTIONS> for the API.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0

=cut
