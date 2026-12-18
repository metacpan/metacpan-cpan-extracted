## no critic (Modules::ProhibitMultiplePackages) -- Error subclasses share their implementation.
## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Accessors preserve C detail field names.
package Math::RiceMath::Unitary::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
sub throw { my ( $class, $fields ) = @_; croak( bless $fields, $class ); }

sub from_detail {
    my ( $class, $status, $d ) = @_;
    my @classes = qw(Ok InvalidInput NoValue NullPointer Panic UnknownError);
    my @names   = qw(ok invalid_input no_value null_pointer panic unknown_error);
    my $kind    = $status & 255;
    my %fields  = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[$kind] // 'unknown',
        field     => $d->field,
        reason    => $d->reason,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    for my $name (qw(field reason)) { $fields{$name} =~ s/\x00.*\z//sx; }
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $d->$name() if $d->set & $bit;
        $bit *= 2;
    }
    $fields{message} = "$fields{kind_name}: $fields{field}: $fields{reason}";
    return bless \%fields, $class . '::' . ( $classes[$kind] // 'UnknownError' );
}
sub status         { my ($self) = @_; return $self->{status}; }
sub kind           { my ($self) = @_; return $self->{kind}; }
sub kind_name      { my ($self) = @_; return $self->{kind_name}; }
sub field          { my ($self) = @_; return $self->{field}; }
sub reason         { my ($self) = @_; return $self->{reason}; }
sub position       { my ($self) = @_; return $self->{position}; }
sub expected       { my ($self) = @_; return $self->{expected}; }
sub found          { my ($self) = @_; return $self->{found}; }
sub index          { my ($self) = @_; return $self->{index}; }
sub expected_value { my ($self) = @_; return $self->{expected_value}; }
sub found_value    { my ($self) = @_; return $self->{found_value}; }

package Math::RiceMath::Unitary::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::Unitary::Error';

package Math::RiceMath::Unitary::Error::NoValue;
use parent -norequire, 'Math::RiceMath::Unitary::Error';

package Math::RiceMath::Unitary::Error::NullPointer;
use parent -norequire, 'Math::RiceMath::Unitary::Error';

package Math::RiceMath::Unitary::Error::Panic;
use parent -norequire, 'Math::RiceMath::Unitary::Error';

package Math::RiceMath::Unitary::Error::UnknownError;
use parent -norequire, 'Math::RiceMath::Unitary::Error';

package Math::RiceMath::Unitary::Error::LibraryNotFound;
use parent -norequire, 'Math::RiceMath::Unitary::Error';
1;
__END__
=head1 NAME

Math::RiceMath::Unitary::Error - Structured C library errors

=head1 DESCRIPTION

Errors stringify to their message. Accessors expose status, kind, kind_name,
field, reason and position. Numeric accessors return undef unless the C detail
marks the corresponding number as present. Positions are zero-based or undef.
Subclasses are InvalidInput, NoValue, NullPointer, Panic, UnknownError and
LibraryNotFound in this namespace. Each call owns its detail record.

=cut
