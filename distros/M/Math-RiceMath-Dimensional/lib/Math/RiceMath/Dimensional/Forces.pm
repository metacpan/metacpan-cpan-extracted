package Math::RiceMath::Dimensional::Forces;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Dimensional::Flow;
sub _evaluate { my @v = @_; return Math::RiceMath::Dimensional::Flow::evaluate(@v); }

our $VERSION = 'v0.1.2';
our @EXPORT_OK
    = qw(strouhal knudsen weber capillary bond archimedes galilei morton ohnesorge dean rossby ekman cauchy stokes_number hartmann);
sub strouhal { my @v = @_; return _evaluate( 'NPP', 'f l v', \@v, [ [ 0, 1 ], [2], 0 ] ); }
sub knudsen { my @v = @_; return _evaluate( 'PP', 'lambda l', \@v, [ [0], [1], 0 ] ); }

sub weber {
    my @v = @_;
    return _evaluate( 'PNPP', 'rho v l sigma', \@v, [ [ 0, 1, 1, 2 ], [3], 0 ] );
}
sub capillary { my @v = @_; return _evaluate( 'PNP', 'mu v sigma', \@v, [ [ 0, 1 ], [2], 0 ] ); }

sub bond {
    my @v = @_;
    return _evaluate( 'FPPP', 'drho g l sigma', \@v, [ [ 0, 1, 2, 2 ], [3], 0 ] );
}

sub archimedes {
    my @v = @_;
    return _evaluate( 'PFPPP', 'rho drho g l mu', \@v, [ [ 0, 1, 2, 3, 3, 3 ], [ 4, 4 ], 0 ] );
}

sub galilei {
    my @v = @_;
    return _evaluate( 'PPP', 'g l nu', \@v, [ [ 0, 1, 1, 1 ], [ 2, 2 ], 0 ] );
}

sub morton {
    my @v = @_;
    return _evaluate( 'PNFPP', 'g mu drho rho sigma',
        \@v, [ [ 0, 1, 1, 1, 1, 2 ], [ 3, 3, 4, 4, 4 ], 0 ] );
}

sub ohnesorge {
    my @v = @_;
    return _evaluate( 'NPPP', 'mu rho sigma l', \@v, [ [ 0, 0 ], [ 1, 2, 3 ], 1 ] );
}

sub dean {
    my @v = @_;
    return _evaluate( 'PNPPP', 'rho v d mu dc', \@v, [ [ 0, 0, 1, 1, 2, 2, 2 ], [ 3, 3, 4 ], 1 ] );
}
sub rossby { my @v = @_; return _evaluate( 'NPP', 'v f l', \@v, [ [0], [ 1, 2 ], 0 ] ); }
sub ekman  { my @v = @_; return _evaluate( 'NPP', 'nu f l', \@v, [ [0], [ 1, 2, 2 ], 0 ] ); }
sub cauchy { my @v = @_; return _evaluate( 'PNP', 'rho v k_bulk', \@v, [ [ 0, 1, 1 ], [2], 0 ] ); }
sub stokes_number { my @v = @_; return _evaluate( 'NNP', 'tau v l', \@v, [ [ 0, 1 ], [2], 0 ] ); }

sub hartmann {
    my @v = @_;
    return _evaluate( 'NPNP', 'b l sigma_e mu', \@v, [ [ 0, 0, 1, 1, 2 ], [3], 1 ] );
}

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Forces - Dimensionless forces numbers

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Forces qw(weber); print weber(2, 3, 4, 2);

=head1 DESCRIPTION

Calculate dimensionless numbers for forces and motion. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Forces> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
