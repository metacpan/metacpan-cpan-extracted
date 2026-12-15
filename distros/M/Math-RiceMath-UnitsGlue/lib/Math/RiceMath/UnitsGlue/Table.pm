package Math::RiceMath::UnitsGlue::Table;

use strict;
use warnings;

package Math::RiceMath::UnitsGlue::Kind;    ## no critic (Modules::ProhibitMultiplePackages) -- Classes of one Rust module share the authorized file.

use strict;
use warnings;

my @NAMES = qw(SiBase SiDerived SiAccepted Customary Temperature);

sub new {
    my ( $class, $name ) = @_;
    die "unknown kind\n" if !grep { $_ eq $name } @NAMES;
    return bless { name => $name }, $class;
}
sub name  { my ($self) = @_; return $self->{name}; }
sub names { return @NAMES; }

package Math::RiceMath::UnitsGlue::Role;    ## no critic (Modules::ProhibitMultiplePackages) -- Classes of one Rust module share the authorized file.

use strict;
use warnings;

sub new {
    my ( $class, $name ) = @_;
    die "unknown role\n" if $name ne 'Input' && $name ne 'Output';
    return bless { name => $name }, $class;
}
sub name   { my ($self)  = @_; return $self->{name}; }
sub Input  { my ($class) = @_; return $class->new('Input'); }
sub Output { my ($class) = @_; return $class->new('Output'); }

package Math::RiceMath::UnitsGlue::UnitDef;    ## no critic (Modules::ProhibitMultiplePackages) -- Classes of one Rust module share the authorized file.

use strict;
use warnings;

sub new {
    my ( $class, %f ) = @_;
    return bless { map { $_ => $f{$_} } qw(symbol name kind prefixable unit) }, $class;
}
sub symbol     { my ($self) = @_; return $self->{symbol}; }
sub name       { my ($self) = @_; return $self->{name}; }
sub kind       { my ($self) = @_; return $self->{kind}; }
sub prefixable { my ($self) = @_; return $self->{prefixable}; }
sub unit       { my ($self) = @_; return $self->{unit}; }

package Math::RiceMath::UnitsGlue::Prefix;    ## no critic (Modules::ProhibitMultiplePackages) -- Classes of one Rust module share the authorized file.

use strict;
use warnings;

sub new {
    my ( $class, %f ) = @_;
    return bless { map { $_ => $f{$_} } qw(symbol name exponent) }, $class;
}
sub symbol   { my ($self) = @_; return $self->{symbol}; }
sub name     { my ($self) = @_; return $self->{name}; }
sub exponent { my ($self) = @_; return $self->{exponent}; }

package Math::RiceMath::UnitsGlue::Argument;    ## no critic (Modules::ProhibitMultiplePackages) -- Classes of one Rust module share the authorized file.

use strict;
use warnings;

my @FIELDS = qw(krate function variant role name stated expression unit);

sub new {
    my ( $class, %f ) = @_;
    return bless { map { $_ => $f{$_} } @FIELDS }, $class;
}
for my $field (@FIELDS) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- accessor generation
    *{$field} = sub { my ($self) = @_; return $self->{$field}; };
}

1;

__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Table - row classes of the unit, prefix and signature tables

=head1 SYNOPSIS

    my $kind = Math::RiceMath::UnitsGlue::Kind->new('SiBase');

=head1 DESCRIPTION

Hash based ports of the Rust row types, with the same field names. C<Kind>
holds one of SiBase, SiDerived, SiAccepted, Customary and Temperature;
C<Role> holds Input or Output (C<Input> and C<Output> are constructors).
C<UnitDef> has symbol, name, kind, prefixable and unit. C<Prefix> has
symbol, name and exponent. C<Argument> has krate, function, variant, role,
name, stated, expression and unit. Each class has C<new(%fields)> and an
accessor for each field. The classes live in the packages
C<Math::RiceMath::UnitsGlue::Kind>, C<::Role>, C<::UnitDef>, C<::Prefix>
and C<::Argument>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
