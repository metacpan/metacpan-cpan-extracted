package Math::RiceMath::Orthopoly::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;
my @kinds = qw(OK InvalidInput OrderTooLarge LengthMismatch EmptySlice NoConvergence
    NullPointer Panic UnknownError UnknownFamily LibraryNotFound);
for my $kind (@kinds) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the finite error subclass set.
    no strict 'refs';
    @{ __PACKAGE__ . "::${kind}::ISA" } = (__PACKAGE__);
}
for my $field (
    qw(status kind kind_name field reason position value limit max found expected message))
{
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install documented read-only accessors.
    no strict 'refs';
    *{$field} = sub { return $_[0]->{$field} };
}

sub throw {
    my ( $class, %data ) = @_;
    my $status = $data{status};
    my $kind   = $status >= 0 && $status < @kinds ? $kinds[$status] : 'UnknownError';
    $data{kind}               = $status;
    $data{kind_name}          = $kind;
    $data{max}                = $data{limit}           if $status == 2;
    @data{qw(found expected)} = @data{qw(value limit)} if $status == 3;
    $data{message} //= join q{ }, $kind, $data{field} // q{}, $data{reason} // q{};
    croak bless \%data, __PACKAGE__ . "::$kind";
}
1;
__END__
=head1 NAME

Math::RiceMath::Orthopoly::Error - structured C library errors

=head1 DESCRIPTION

Errors stringify to their message. Accessors: status, kind (C status), kind_name (subclass suffix), field, reason, position, value, limit, max, found, expected. Absent C fields are undefined.
Each C kind has a subclass; LibraryNotFound names both library locations. C<throw> takes fields and selects by status. Unknown status codes use UnknownError and retain the original status.

=head1 LICENSE

MIT OR Apache-2.0

=cut
