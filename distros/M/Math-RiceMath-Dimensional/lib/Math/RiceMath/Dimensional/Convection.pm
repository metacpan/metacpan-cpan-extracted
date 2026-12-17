package Math::RiceMath::Dimensional::Convection;

use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    qw(frexp isfinite ldexp);
use Math::RiceMath::Dimensional::Error;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(grashof rayleigh richardson eckert);

my $E = 'Math::RiceMath::Dimensional::Error';

# One rule per argument, as the Rust check: P positive, N not negative, F finite.
my %REASON = (
    P => 'must be finite and greater than 0',
    N => 'must be finite and not negative',
    F => 'must be finite',
);

sub _check {
    my ( $name, $v, $rule ) = @_;
    my $ok = isfinite($v) && ( $rule eq 'F' || ( $rule eq 'P' ? $v > 0 : $v >= 0 ) );
    ( $E . '::InvalidInput' )->throw( name => $name, reason => $REASON{$rule} ) if !$ok;
    return $v;
}

# The scaled ratio of the Rust crate: the same factor order, then one ldexp.
sub _ratio {
    my ( $num, $den ) = @_;
    my ( $m,   $e )   = ( 1, 0 );
    for my $x ( @{$num} ) {
        my ( $fx, $ex ) = frexp($x);
        my ( $mm, $em ) = frexp( $m * $fx );
        ( $m, $e ) = ( $mm, $e + $ex + $em );
    }
    for my $x ( @{$den} ) {
        my ( $fx, $ex ) = frexp($x);
        my ( $mm, $em ) = frexp( $m / $fx );
        ( $m, $e ) = ( $mm, $e + $em - $ex );
    }
    my $value = ldexp( $m, $e );
    ( $E . '::NoValue' )->throw( reason => 'the result is not finite' ) if !isfinite($value);
    return $value;
}

sub _args {
    my ( $rules, $names, @value ) = @_;
    my @name = split ' ', $names;
    return map { _check( $name[$_], $value[$_], substr $rules, $_, 1 ) } 0 .. $#name;
}

sub grashof {
    my @value = @_;
    my ( $g, $beta, $dt, $l, $nu ) = _args( 'PFFPP', 'g beta dt l nu', @value );
    return _ratio( [ $g, $beta, $dt, $l, $l, $l ], [ $nu, $nu ] );
}

sub rayleigh {
    my @value = @_;
    my ( $g, $beta, $dt, $l, $nu, $alpha ) = _args( 'PFFPPP', 'g beta dt l nu alpha', @value );
    return _ratio( [ $g, $beta, $dt, $l, $l, $l ], [ $nu, $alpha ] );
}

sub richardson {
    my @value = @_;
    my ( $g, $beta, $dt, $l, $v ) = _args( 'PFFPP', 'g beta dt l v', @value );
    return _ratio( [ $g, $beta, $dt, $l ], [ $v, $v ] );
}

sub eckert {
    my ( $v, $cp, $dt ) = @_;
    _check( 'v',  $v,  'N' );
    _check( 'cp', $cp, 'P' );
    _check( 'dt', $dt, 'F' );
    ( $E . '::InvalidInput' )->throw( name => 'dt', reason => 'must not be 0' )
        if !( abs($dt) > 0 );
    return _ratio( [ $v, $v ], [ $cp, $dt ] );
}

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Convection - Grashof, Rayleigh, Richardson and Eckert numbers

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Convection qw(grashof); my $gr = grashof( 2, 0.5, 4, 2, 2 );    # 8

=head1 DESCRIPTION

Calculate dimensionless numbers for motion caused by heating. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Convection> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
