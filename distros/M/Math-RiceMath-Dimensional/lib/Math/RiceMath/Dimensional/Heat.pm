package Math::RiceMath::Dimensional::Heat;

use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Dimensional::Flow;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(prandtl nusselt biot peclet stanton fourier jakob stefan graetz boiling);

# Each number calls the shared scaled evaluator of Flow with the Rust factor order.
sub _eval {
    my ( $rules, $names, $factors, $value ) = @_;
    return Math::RiceMath::Dimensional::Flow::evaluate( $rules, $names, $value, $factors );
}

sub prandtl { my @v = @_; return _eval( 'PPP', 'cp mu k', [ [ 0, 1 ], [2], 0 ], \@v ); }
sub nusselt { my @v = @_; return _eval( 'NPP', 'h l k', [ [ 0, 1 ], [2], 0 ], \@v ); }
sub biot    { my @v = @_; return _eval( 'NPP', 'h l k', [ [ 0, 1 ], [2], 0 ], \@v ); }
sub peclet  { my @v = @_; return _eval( 'NPP', 'v l alpha', [ [ 0, 1 ], [2], 0 ], \@v ); }
sub stanton { my @v = @_; return _eval( 'NPPP', 'h rho v cp', [ [0], [ 1, 2, 3 ], 0 ], \@v ); }
sub fourier { my @v = @_; return _eval( 'PNP', 'alpha t l', [ [ 0, 1 ], [ 2, 2 ], 0 ], \@v ); }
sub jakob   { my @v = @_; return _eval( 'PFP', 'cp dt h_fg', [ [ 0, 1 ], [2], 0 ], \@v ); }
sub stefan  { my @v = @_; return _eval( 'PFP', 'cp dt l_f', [ [ 0, 1 ], [2], 0 ], \@v ); }
sub graetz { my @v = @_; return _eval( 'NPPP', 'v d x alpha', [ [ 0, 1, 1 ], [ 2, 3 ], 0 ], \@v ); }
sub boiling { my @v = @_; return _eval( 'NPP', 'q mass_flux h_fg', [ [0], [ 1, 2 ], 0 ], \@v ); }

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Heat - Dimensionless heat transfer numbers

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Heat qw(prandtl); print prandtl(2, 3, 4);

=head1 DESCRIPTION

Calculate dimensionless numbers for heat transfer. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Heat> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
