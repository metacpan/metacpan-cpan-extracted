package Math::RiceMath::UnitsGlue::Error;

use strict;
use warnings;
use Carp qw(croak);
use overload '""' => 'message', fallback => 1;

sub new {
    my ( $class, %fields ) = @_;
    ( $fields{kind} ) = $class =~ m/([^:]+)\z/xms;
    return bless \%fields, $class;
}
sub kind     { my ($self) = @_; return $self->{kind}; }
sub name     { my ($self) = @_; return $self->{name}; }
sub reason   { my ($self) = @_; return $self->{reason}; }
sub position { my ($self) = @_; return $self->{position}; }
sub from     { my ($self) = @_; return $self->{from}; }
sub to       { my ($self) = @_; return $self->{to}; }
sub throw    { my ($self) = @_; return croak $self; }

sub message {
    my ($self) = @_;
    my $kind = $self->kind;
    return "invalid input $self->{name}: $self->{reason}"            if $kind eq 'InvalidInput';
    return "syntax error at byte $self->{position}: $self->{reason}" if $kind eq 'Syntax';
    return "unknown unit at byte $self->{position}"                  if $kind eq 'UnknownUnit';
    return "the unit at byte $self->{position} takes no prefix"      if $kind eq 'PrefixNotAllowed';
    return
        "the affine unit at byte $self->{position} is in a compound expression (use delta_degC or delta_degF)"
        if $kind eq 'AffineInCompound';
    if ( $kind eq 'DimensionMismatch' ) {
        return
              'dimension mismatch: ['
            . join( ', ', @{ $self->{from}->{exponents} } )
            . '] and ['
            . join( ', ', @{ $self->{to}->{exponents} } ) . ']';
    }
    return "no value: $self->{reason}";
}

package Math::RiceMath::UnitsGlue::Error::InvalidInput;    ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized module file.
use parent -norequire, 'Math::RiceMath::UnitsGlue::Error';

package Math::RiceMath::UnitsGlue::Error::Syntax;          ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized module file.
use parent -norequire, 'Math::RiceMath::UnitsGlue::Error';

package Math::RiceMath::UnitsGlue::Error::UnknownUnit;     ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized module file.
use parent -norequire, 'Math::RiceMath::UnitsGlue::Error';

package Math::RiceMath::UnitsGlue::Error::PrefixNotAllowed;    ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized module file.
use parent -norequire, 'Math::RiceMath::UnitsGlue::Error';

package Math::RiceMath::UnitsGlue::Error::AffineInCompound;    ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized module file.
use parent -norequire, 'Math::RiceMath::UnitsGlue::Error';

package Math::RiceMath::UnitsGlue::Error::DimensionMismatch;    ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized module file.
use parent -norequire, 'Math::RiceMath::UnitsGlue::Error';

package Math::RiceMath::UnitsGlue::Error::NoValue;              ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized module file.
use parent -norequire, 'Math::RiceMath::UnitsGlue::Error';

1;
__END__
=head1 NAME

Math::RiceMath::UnitsGlue::Error - typed Rust-compatible errors

=head1 SYNOPSIS

    my $error = Math::RiceMath::UnitsGlue::Error::InvalidInput->new(name => 'value', reason => 'must be finite');

=head1 DESCRIPTION

Construct a variant with C<new(name =E<gt> ..., reason =E<gt> ...)>.
The subclasses InvalidInput, Syntax, UnknownUnit, PrefixNotAllowed,
AffineInCompound, DimensionMismatch and NoValue retain the Rust variant fields.
C<kind>, C<name>, C<reason>, C<position>, C<from> and C<to> read those fields.
C<message> and stringification give Rust Display text; C<throw> dies with the object.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
