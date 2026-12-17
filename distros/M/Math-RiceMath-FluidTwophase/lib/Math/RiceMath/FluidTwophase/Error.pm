package Math::RiceMath::FluidTwophase::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => 'message', fallback => 1;

for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value message)
    )
{
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed set of public detail accessors.
    no strict 'refs';
    *{ __PACKAGE__ . "::$name" } = sub { my ($self) = @_; return $self->{$name}; };
}

sub throw {
    my ( $class, %fields ) = @_;
    $fields{message} //= join q{: }, grep { defined && length } @fields{qw(kind_name field reason)};
    croak bless \%fields, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my @classes = qw(UnknownError InvalidInput NoValue NullPointer Panic UnknownError);
    my @names   = qw(ok invalid_input no_value null_pointer panic unknown_error);
    my $status  = $detail->code;
    my $kind    = $status % 256;
    my $field   = $detail->field;
    my $reason  = $detail->reason;
    $field  =~ s/\x00.*\z//sx;
    $reason =~ s/\x00.*\z//sx;
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[$kind] // 'unknown',
        field     => $field,
        reason    => $reason,
        position  => $status > 255 ? int( $status / 256 ) - 1 : undef
    );
    my $bit = 1;

    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $detail->$name() if $detail->set & $bit;
        $bit *= 2;
    }
    return ( $class . '::' . ( $classes[$kind] // 'UnknownError' ) )->throw(%fields);
}

package Math::RiceMath::FluidTwophase::Error::InvalidInput;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the required error classes in Error.pm.
use parent -norequire, 'Math::RiceMath::FluidTwophase::Error';

package Math::RiceMath::FluidTwophase::Error::NoValue;         ## no critic (Modules::ProhibitMultiplePackages) -- Keep the required error classes in Error.pm.
use parent -norequire, 'Math::RiceMath::FluidTwophase::Error';

package Math::RiceMath::FluidTwophase::Error::NullPointer;     ## no critic (Modules::ProhibitMultiplePackages) -- Keep the required error classes in Error.pm.
use parent -norequire, 'Math::RiceMath::FluidTwophase::Error';

package Math::RiceMath::FluidTwophase::Error::Panic;           ## no critic (Modules::ProhibitMultiplePackages) -- Keep the required error classes in Error.pm.
use parent -norequire, 'Math::RiceMath::FluidTwophase::Error';

package Math::RiceMath::FluidTwophase::Error::UnknownError;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the required error classes in Error.pm.
use parent -norequire, 'Math::RiceMath::FluidTwophase::Error';

package Math::RiceMath::FluidTwophase::Error::LibraryNotFound;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the required error classes in Error.pm.
use parent -norequire, 'Math::RiceMath::FluidTwophase::Error';

1;
__END__
=head1 NAME

Math::RiceMath::FluidTwophase::Error - Typed C error details

=head1 DESCRIPTION

Errors stringify to their message. Accessors return status, kind, kind_name,
field, reason and the zero-based position (undef for an unnamed error).
expected, found, index, expected_value and found_value are undef unless their
C detail validity bit is set. throw accepts named fields and throws an object.
InvalidInput, NoValue, NullPointer, Panic and UnknownError correspond to C kinds;
LibraryNotFound reports the attempted library locations.

=cut
