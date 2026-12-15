package Math::RiceMath;

use strict;
use warnings;

our $VERSION = 'v0.1.1';

my @PURE_PERL_MODULES = qw(
    Math::RiceMath::Algebras
    Math::RiceMath::Cgt
    Math::RiceMath::Dimensional
    Math::RiceMath::EllipticModular
    Math::RiceMath::Expmath
    Math::RiceMath::FiniteFieldsCodes
    Math::RiceMath::FiniteMath
    Math::RiceMath::GraphInvariants
    Math::RiceMath::Gum
    Math::RiceMath::Knots
    Math::RiceMath::Padic
    Math::RiceMath::Sequences
    Math::RiceMath::Uncertain
    Math::RiceMath::UnitsGlue
);

sub pure_perl_modules {
    return @PURE_PERL_MODULES;
}

1;

__END__

=head1 NAME

Math::RiceMath - Verified computational libraries for science and engineering

=head1 SYNOPSIS

    use Math::RiceMath;
    my @modules = Math::RiceMath->pure_perl_modules;

=head1 DESCRIPTION

C<Math::RiceMath> is the root namespace distribution for the RiceMath catalog
of verified, permissively licensed computational libraries for science,
mathematics, and engineering.

Each domain library is published as its own distribution under
C<Math::RiceMath::*>. Discrete mathematics, measurement, and uncertainty
distributions are pure Perl with zero non-core runtime dependencies.

=head1 METHODS

=head2 pure_perl_modules

Returns the list of Wave 1 pure-Perl module names in the C<Math::RiceMath::*>
catalog.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Dual-licensed under MIT OR Apache-2.0.

=cut
