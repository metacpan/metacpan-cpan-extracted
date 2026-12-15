## no critic (Modules::ProhibitExcessMainComplexity) -- Declarative derivative tables contain independent short closures.
package Math::RiceMath::Uncertain::Fixed;
## no critic (Modules::ProhibitMultiplePackages) -- The Rust fixed module defines UncertainN.
package Math::RiceMath::Uncertain::UncertainN;
use strict;
use warnings;
use POSIX                                ();
use Math::RiceMath::Uncertain::Uncertain ();

sub new {
    my ( $class, %fields ) = @_;
    return bless {
        nominal     => $fields{nominal},
        derivatives => [ @{ $fields{derivatives} } ],
        std_devs    => [ @{ $fields{std_devs} } ]
    }, $class;
}

sub exact {
    my ( $class, $n, $value ) = @_;
    return $class->new( nominal => $value, derivatives => [ (0) x $n ], std_devs => [ (0) x $n ] );
}

sub input {
    my ( $class, $n, $index, $nominal, $std_dev ) = @_;
    return if $index < 0 || $index >= $n || POSIX::isnan($std_dev) || $std_dev < 0;
    my $v = $class->exact( $n, $nominal );
    $v->{derivatives}[$index] = 1;
    $v->{std_devs}[$index]    = $std_dev;
    return $v;
}

sub correlated {
    my ( $class, $nominals, $cov ) = @_;
    my $n = @{$nominals};
    return if @{$cov} != $n || grep { @{$_} != $n } @{$cov};
    ## no critic (Subroutines::ProtectPrivateSubs) -- Reuse the f64 Cholesky implementation of the same crate.
    my $lower = eval { Math::RiceMath::Uncertain::Uncertain::_cholesky($cov) };
    return if !defined $lower;
    return [
        map {
            $class->new(
                nominal     => $nominals->[$_],
                derivatives => $lower->[$_],
                std_devs    => [ (1) x $n ]
            )
        } 0 .. $n - 1
    ];
}
sub nominal     { my ($self) = @_; return $self->{nominal} }
sub derivatives { my ($self) = @_; return [ @{ $self->{derivatives} } ] }

sub std_dev {
    my ($self) = @_;
    my $norm = 0;
    for my $i ( 0 .. $#{ $self->{derivatives} } ) {
        next if $self->{derivatives}[$i] == 0;
        my $term = $self->{derivatives}[$i] * $self->{std_devs}[$i];
        $norm = POSIX::isnan($norm)
            || POSIX::isnan($term) ? POSIX::nan() : POSIX::hypot( $norm, $term );
    }
    return $norm;
}

sub _scaled_covariance {
    my ( $self, $other, $sa, $sb ) = @_;
    my $sum = 0;
    for my $i ( 0 .. $#{ $self->{derivatives} } ) {
        my ( $a, $b ) = ( $self->{derivatives}[$i], $other->{derivatives}[$i] );
        next if $a == 0 || $b == 0;
        $sum += ( $a * $self->{std_devs}[$i] / $sa ) * ( $b * $other->{std_devs}[$i] / $sb );
    }
    return $sum;
}
sub covariance { my ( $self, $other ) = @_; return $self->_scaled_covariance( $other, 1, 1 ) }
sub variance { my ($self) = @_; return $self->covariance($self) }

sub correlation {
    my ( $self, $other ) = @_;
    my ( $sa,   $sb )    = ( $self->std_dev(), $other->std_dev() );
    return $sa == 0 || $sb == 0 ? POSIX::nan() : $self->_scaled_covariance( $other, $sa, $sb );
}

sub _unary {
    my ( $self, $value, $slope ) = @_;
    return ref($self)->new(
        nominal     => $value,
        derivatives => [ map { $_ == 0 ? 0 : $_ * $slope } @{ $self->{derivatives} } ],
        std_devs    => $self->{std_devs}
    );
}

sub _combine {
    my ( $self, $rhs, $value, $slope_a, $slope_b ) = @_;
    my $out = ref($self)->exact( scalar @{ $self->{derivatives} }, $value );
    for my $i ( 0 .. $#{ $self->{derivatives} } ) {
        my ( $a, $b ) = ( $self->{derivatives}[$i], $rhs->{derivatives}[$i] );
        $out->{derivatives}[$i] = ( $a == 0 ? 0 : $slope_a * $a ) + ( $b == 0 ? 0 : $slope_b * $b );
        $out->{std_devs}[$i]    = $a == 0 ? $rhs->{std_devs}[$i] : $self->{std_devs}[$i];
    }
    return $out;
}

sub _divide {
    my ( $a, $b ) = @_;
    return $a / $b      if $b != 0;
    return POSIX::nan() if $a == 0 || POSIX::isnan($a);
    return POSIX::copysign( POSIX::HUGE_VAL(),
        POSIX::copysign( 1, $a ) * POSIX::copysign( 1, $b ) );
}

sub _real {
    my ( $name, @args ) = @_;
    my $v = eval { POSIX->can($name)->(@args) };
    return $v if defined $v;
    return -POSIX::HUGE_VAL()
        if ( $name =~ /\A(?:log|log2|log10)\z/x && $args[0] == 0 )
        || ( $name eq 'log1p' && $args[0] == -1 );
    return POSIX::copysign( POSIX::HUGE_VAL(), $args[0] )
        if $name eq 'atanh' && abs( $args[0] ) == 1;
    return POSIX::HUGE_VAL() if $name eq 'pow' && $args[0] == 0 && $args[1] < 0;
    return POSIX::nan();
}
my %binary = (
    add => sub { my ( $a, $b ) = @_; return ( $a + $b, 1,   1 ) },
    sub => sub { my ( $a, $b ) = @_; return ( $a - $b, 1,  -1 ) },
    mul => sub { my ( $a, $b ) = @_; return ( $a * $b, $b, $a ) },
    div => sub {
        my ( $a, $b ) = @_;
        my $q = _divide( $a, $b );
        return ( $q, _divide( 1, $b ), -_divide( $q, $b ) );
    },
    pow => sub {
        my ( $a, $b ) = @_;
        my ( $y, $d ) = _power( $a, $b );
        return ( $y, $d, $a > 0 ? $y * POSIX::log($a) : POSIX::nan() );
    },
    hypot => sub {
        my ( $a, $b ) = @_;
        my $h = POSIX::hypot( $a, $b );
        return ( $h, $h == 0 ? POSIX::nan() : $a / $h, $h == 0 ? POSIX::nan() : $b / $h );
    },
    atan2 => sub {
        my ( $a, $b ) = @_;
        my $h     = POSIX::hypot( $b, $a );
        my $valid = $h != 0 && !( $a == 0 && $b < 0 );
        return (
            POSIX::atan2( $a, $b ),
            $valid ? ( $b / $h ) / $h  : POSIX::nan(),
            $valid ? -( $a / $h ) / $h : POSIX::nan()
        );
    },
);
for my $name ( keys %binary ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed list of Rust binary methods.
    no strict 'refs';
    *{$name} = sub {
        my ( $self, $rhs ) = @_;
        $rhs = ref($self)->exact( scalar @{ $self->{derivatives} }, $rhs ) if !ref $rhs;
        return $self->_combine( $rhs, $binary{$name}->( $self->{nominal}, $rhs->{nominal} ) );
    };
}
sub neg { my ($self) = @_; return $self->_unary( -$self->{nominal}, -1 ) }

sub _power {
    my ( $x, $p ) = @_;
    my $d = $p == 0 ? 0 : $p == 1 ? 1 : $x != 0
        || $p > 1 ? $p * _real( 'pow', $x, $p - 1 ) : POSIX::nan();
    return ( _real( 'pow', $x, $p ), $d );
}

sub powf {
    my ( $self, $exponent ) = @_;
    return $self->_unary( _power( $self->{nominal}, $exponent ) );
}
sub powi { my ( $self, $exponent ) = @_; return $self->powf($exponent) }

## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Preserve the Rust log method name.
sub log {
    my ( $self, $base ) = @_;
    my $x = $self->{nominal};
    my $b = _real( 'log', $base );
    return $self->_unary( _divide( _real( 'log', $x ), $b ),
        $x > 0 && $base > 0 && $base != 1 ? ( 1 / $x ) / $b : POSIX::nan() );
}
my %slopes = (
    exp    => sub { my ( $x, $y ) = @_; return $y },
    exp2   => sub { my ( $x, $y ) = @_; return $y * POSIX::log(2) },
    exp_m1 => sub { my ($x) = @_; return POSIX::exp($x) },
    ln     => sub { my ($x) = @_; return $x > 0  ? 1 / $x                      : POSIX::nan() },
    ln_1p  => sub { my ($x) = @_; return $x > -1 ? 1 / ( 1 + $x )              : POSIX::nan() },
    log10  => sub { my ($x) = @_; return $x > 0  ? ( 1 / $x ) / POSIX::log(10) : POSIX::nan() },
    log2   => sub { my ($x) = @_; return $x > 0  ? ( 1 / $x ) / POSIX::log(2)  : POSIX::nan() },
    sqrt   => sub { my ( $x, $y ) = @_; return $x > 0  ? 0.5 / $y            : POSIX::nan() },
    cbrt   => sub { my ( $x, $y ) = @_; return $x != 0 ? ( 1 / $y ) / $y / 3 : POSIX::nan() },
    sin    => sub { my ($x) = @_; return POSIX::cos($x) },
    cos    => sub { my ($x) = @_; return -POSIX::sin($x) },
    tan    => sub { my ($x) = @_; my $c = POSIX::cos($x); return ( 1 / $c ) / $c },
    asin   => sub {
        my ($x) = @_;
        return abs($x) < 1 ? 1 / POSIX::sqrt( ( 1 - $x ) * ( 1 + $x ) ) : POSIX::nan();
    },
    acos => sub {
        my ($x) = @_;
        return abs($x) < 1 ? -1 / POSIX::sqrt( ( 1 - $x ) * ( 1 + $x ) ) : POSIX::nan();
    },
    atan => sub { my ($x) = @_; my $h = POSIX::hypot( 1, $x ); return ( 1 / $h ) / $h },
    sinh => sub { my ($x) = @_; return POSIX::cosh($x) },
    cosh => sub { my ($x) = @_; return POSIX::sinh($x) },
    tanh => sub {
        my ($x) = @_;
        my $e = POSIX::exp( -2 * abs($x) );
        return 4 * $e / ( ( 1 + $e ) * ( 1 + $e ) );
    },
    asinh => sub { my ($x) = @_; return 1 / POSIX::hypot( $x, 1 ) },
    acosh => sub {
        my ($x) = @_;
        return $x > 1 ? ( 1 / POSIX::sqrt( $x - 1 ) ) / POSIX::sqrt( $x + 1 ) : POSIX::nan();
    },
    atanh =>
        sub { my ($x) = @_; return abs($x) < 1 ? ( 1 / ( 1 - $x ) ) / ( 1 + $x ) : POSIX::nan() },
    abs => sub { my ($x) = @_; return $x == 0 ? POSIX::nan() : $x > 0 ? 1 : -1 },
);
my %names = ( exp_m1 => 'expm1', ln => 'log', ln_1p => 'log1p', abs => 'fabs' );
for my $name ( keys %slopes ) {
    my $f = $names{$name} // $name;
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed list of Rust unary methods.
    no strict 'refs';
    *{$name} = sub {
        my ($self) = @_;
        my $x      = $self->{nominal};
        my $y      = _real( $f, $x );
        return $self->_unary( $y, $slopes{$name}->( $x, $y ) );
    };
}
for my $name (qw(erf erfc gamma)) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Adapt existing special derivatives to the dense basis.
    no strict 'refs';
    *{$name} = sub {
        my ($self) = @_;
        my $unit   = Math::RiceMath::Uncertain::Uncertain->new( $self->{nominal}, 1 );
        my $v      = Math::RiceMath::Uncertain::Uncertain->can($name)->($unit);
        return $self->_unary( $v->nominal(), $v->derivatives()->[0][1] );
    };
}
1;

=head1 NAME

Math::RiceMath::Uncertain::Fixed - uncertain values with indexed inputs

=head1 SYNOPSIS

    use Math::RiceMath::Uncertain qw(UncertainN);
    my $x = UncertainN()->input( 2, 0, 3, 0.1 );

=head1 DESCRIPTION

Defines fixed-basis values. See L<Math::RiceMath::Uncertain/UncertainN> for input limits.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0

=cut
