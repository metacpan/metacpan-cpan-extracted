package Math::RiceMath::EllipticModular::ModularGroup;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    ();
use Math::RiceMath::EllipticModular::Complex;
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(reduce_tau check_finite_c value_c);
my $INF = 9**9**9;
my $E   = 'Math::RiceMath::EllipticModular::Error';
my $C   = 'Math::RiceMath::EllipticModular::Complex';
my $PI  = 4 * atan2( 1, 1 );

sub _fin { my ($x) = @_; return $x == $x && $x != $INF && $x != -$INF }

# Both parts finite, else InvalidInput on the named input.
sub check_finite_c {
    my ( $name, $z ) = @_;
    return 1 if _fin( $z->re ) && _fin( $z->im );
    return "${E}::InvalidInput"->throw( name => $name, reason => 'must be finite' );
}

# The value itself when both parts are finite, else NoValue.
sub value_c {
    my ($z) = @_;
    return $z if _fin( $z->re ) && _fin( $z->im );
    return "${E}::NoValue"->throw( reason => 'the result is not finite' );
}

# fma(a, b, c): one rounding when the platform has it.
sub _fma {
    my ( $x, $y, $z ) = @_;
    return POSIX->can('fma') ? POSIX::fma( $x, $y, $z ) : $x * $y + $z;
}

# Half-way cases away from 0, as the Rust round.
sub _round {
    my ($x) = @_;
    my $t   = $x < 0 ? POSIX::ceil($x) : POSIX::floor($x);
    return CORE::abs( $x - $t ) >= 0.5 ? $t + ( $x < 0 ? -1 : 1 ) : $t;
}

sub _mobius {
    my ( $x, $y, $m ) = @_;
    my ( $a, $b, $c, $d ) = @{$m};
    return $C->new( _fma( $a, $x, $b ), $a * $y )->div( $C->new( _fma( $c, $x, $d ), $c * $y ) );
}

sub reduce_tau {
    my ($tau) = @_;
    check_finite_c( 'tau', $tau );
    my ( $x, $y ) = ( $tau->re, $tau->im );
    "${E}::InvalidInput"->throw( name => 'tau', reason => 'Im tau must be greater than 0' )
        if $y <= 0;
    my $limit = 2**53;
    my $thr   = 1 - 8 * 2**-52;
    my @m     = ( 1, 0, 0, 1 );
    my ( $nmod, $phase, $stopped ) = ( 0, 0, 0 );

    for ( 1 .. 1000 ) {
        my $t = _mobius( $x, $y, \@m );
        my $n = _round( $t->re );
        if ( $n != 0 ) {
            @m[ 0, 1 ] = ( $m[0] - $n * $m[2], $m[1] - $n * $m[3] );
            "${E}::Unsupported"->throw(
                name   => 'tau',
                reason => 'the matrix of the reduction is not exact in the type'
            ) if CORE::abs( $m[0] ) >= $limit || CORE::abs( $m[1] ) >= $limit;
            $nmod = ( $nmod - ( int($n) % 24 ) ) % 24;
            $t    = _mobius( $x, $y, \@m );
        }
        if ( $t->re * $t->re + $t->im * $t->im < $thr ) {
            $phase += ( $t->arg - $PI / 2 ) * 0.5;
            @m = ( -$m[2], -$m[3], $m[0], $m[1] );
            next;
        }
        $stopped = 1;
        last;
    }
    "${E}::NoConvergence"->throw( reason => 'the reduction to the fundamental domain' )
        if !$stopped;
    @m = map { -$_ } @m if $m[2] < 0 || ( $m[2] == 0 && $m[3] < 0 );
    my $s  = $C->new( _fma( $m[2], $x, $m[3] ), $m[2] * $y );
    my $rr = ( $phase - $s->arg * 0.5 ) * 12 / $PI;
    my $r  = ( $nmod + int( _round($rr) ) ) % 24;
    my $tr = value_c( _mobius( $x, $y, \@m ) );
    return Math::RiceMath::EllipticModular::ModularGroup::Reduced->new(
        tau      => $tr,
        a        => int $m[0],
        b        => int $m[1],
        c        => int $m[2],
        d        => int $m[3],
        eta_root => $r
    );
}

my $fma = \&_fma;

## no critic (Modules::ProhibitMultiplePackages) -- Reduced belongs to its defining module
package Math::RiceMath::EllipticModular::ModularGroup::Reduced;

sub new {
    my ( $class, %f ) = @_;
    return bless {%f}, $class;
}

sub tau      { my ($self) = @_; return $self->{tau} }
sub a        { my ($self) = @_; return $self->{a} }
sub b        { my ($self) = @_; return $self->{b} }
sub c        { my ($self) = @_; return $self->{c} }
sub d        { my ($self) = @_; return $self->{d} }
sub eta_root { my ($self) = @_; return $self->{eta_root} }

sub automorphy_factor {
    my ( $self, $tau ) = @_;
    my ( $c,    $d )   = @{$self}{qw(c d)};
    return $C->new( $fma->( $c, $tau->re, $d ), $c * $tau->im );
}

1;

__END__

=head1 NAME

Math::RiceMath::EllipticModular::ModularGroup - Reduction of a point to the fundamental domain

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::ModularGroup qw(reduce_tau);
    my $r = reduce_tau( Math::RiceMath::EllipticModular::Complex->new( 0, 0.5 ) );

=head1 DESCRIPTION

Port of the Rust C<modular_group> module, in the same operation order.

=head1 FUNCTIONS

=head2 reduce_tau

C<reduce_tau($tau)> gives a C<Reduced> object with the fields C<tau>, C<a>, C<b>, C<c>, C<d>
and C<eta_root>. It throws C<InvalidInput> (C<tau>), C<Unsupported> (C<tau>),
C<NoConvergence> or C<NoValue>. Matrix entries stay below 2^53, so Perl integers are exact.

=head2 check_finite_c

C<check_finite_c($name, $z)> throws C<InvalidInput> when a part of C<$z> is not finite.

=head2 value_c

C<value_c($z)> gives C<$z>, or throws C<NoValue> when a part is not finite.

=head1 CLASS Reduced

Hash based class with C<new> and the accessors C<tau>, C<a>, C<b>, C<c>, C<d>, C<eta_root>.

=head2 automorphy_factor

C<automorphy_factor($tau)> gives C<c tau + d> at the input point.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
