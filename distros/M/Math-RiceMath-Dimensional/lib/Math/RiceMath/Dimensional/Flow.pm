package Math::RiceMath::Dimensional::Flow;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Dimensional::Error;
use POSIX qw(frexp ldexp isfinite);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(reynolds reynolds_kinematic mach froude euler);

# Internal shared evaluator; factor indices preserve the Rust operation order.
sub evaluate {
    my ( $rules, $names, $values, $factors ) = @_;
    my ( $num, $den, $root ) = @{$factors};
    my @names  = split q{ }, $names;
    my @reason = (
        'must be finite and greater than 0',
        'must be finite and not negative',
        'must be finite'
    );
    for my $i ( 0 .. $#names ) {
        my $x    = $values->[$i];
        my $rule = substr $rules, $i, 1;
        my $kind = $rule eq 'P' ? 0 : $rule eq 'N' ? 1 : 2;
        Math::RiceMath::Dimensional::Error::InvalidInput->throw(
            name   => $names[$i],
            reason => $reason[$kind]
        ) if !isfinite($x) || ( $kind == 0 ? $x <= 0 : $kind == 1 && $x < 0 );
    }
    my ( $m, $e ) = ( 1, 0 );
    for my $side ( 0, 1 ) {
        for my $i ( @{ $side ? $den : $num } ) {
            my ( $fx, $ex ) = frexp( $values->[$i] );
            my ( $mm, $em ) = frexp( $side ? $m / $fx : $m * $fx );
            ( $m, $e ) = ( $mm, $e + $em + ( $side ? -$ex : $ex ) );
        }
    }
    if ($root) {
        if ( $e % 2 != 0 ) { $m *= 2; $e -= 1; }
        $m = sqrt($m);
        $e /= 2;
    }
    my $value = ldexp( $m, $e );
    Math::RiceMath::Dimensional::Error::NoValue->throw( reason => 'the result is not finite' )
        if !isfinite($value);
    return $value;
}
sub reynolds { my @v = @_; return evaluate( 'PNPP', 'rho v l mu', \@v, [ [ 0, 1, 2 ], [3], 0 ] ); }

sub reynolds_kinematic {
    my @v = @_;
    return evaluate( 'NPP', 'v l nu', \@v, [ [ 0, 1 ], [2], 0 ] );
}
sub mach   { my @v = @_; return evaluate( 'NP', 'v c', \@v, [ [0], [1], 0 ] ); }
sub froude { my @v = @_; return evaluate( 'NPP', 'v g l', \@v, [ [ 0, 0 ], [ 1, 2 ], 1 ] ); }
sub euler  { my @v = @_; return evaluate( 'FPP', 'dp rho v', \@v, [ [0], [ 1, 2, 2 ], 0 ] ); }

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Flow - Dimensionless flow numbers

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Flow qw(reynolds); print reynolds(2, 3, 4, 2);

=head1 DESCRIPTION

Calculate dimensionless numbers for fluid motion. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Flow> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
