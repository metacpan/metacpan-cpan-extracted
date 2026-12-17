package Math::RiceMath::Activity::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;

sub throw {
    my ( $class, %fields ) = @_;
    croak bless \%fields, $class;
}

for my $field (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed accessors.
    *{$field} = sub { return $_[0]->{$field} };
}
for my $kind (qw(InvalidInput NoValue NotConverged NullPointer Panic UnknownError LibraryNotFound))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed exception classes.
    @{ __PACKAGE__ . "::${kind}::ISA" } = (__PACKAGE__);
}
1;
__END__
=head1 NAME

Math::RiceMath::Activity::Error - caller-owned C error details

=head1 DESCRIPTION

Exceptions stringify to their message. Accessors: status, kind, kind_name, field,
reason, and C parameter position (undef if absent). Numeric expected, found, index,
expected_value and found_value are undef unless set. C kinds map to InvalidInput,
NoValue, NotConverged, NullPointer, Panic and UnknownError subclasses.
LibraryNotFound names the override variable, the platform library file and the
prebuilt archive URL. C<throw> accepts named fields.

=cut
