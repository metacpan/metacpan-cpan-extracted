package Math::RiceMath::Extreme::Error;

use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;

my @classes = qw(Ok InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
my @names   = qw(ok invalid_input no_value no_convergence null_pointer panic unknown_error);
for my $name ( @classes, q{LibraryNotFound} ) {
    no strict q{refs};    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install error subclasses.
    @{ __PACKAGE__ . qq{::${name}::ISA} } = (__PACKAGE__);
}
for my $field (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    no strict q{refs};    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install read-only accessors.
    *{$field} = sub { return $_[0]->{$field} };
}

sub throw {
    my ( $class, %fields ) = @_;
    $fields{message} //= $fields{reason} // q{C library error};
    croak bless \%fields, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[$kind] // q{unknown_error},
        field     => $detail->field,
        reason    => $detail->reason,
        position  => ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef,
    );
    for my $text (qw(field reason)) { $fields{$text} =~ s/\x00.*\z//xms; }
    my $bit = 1;
    for my $field (qw(expected found index expected_value found_value)) {
        $fields{$field} = $detail->$field if $detail->set & $bit;
        $bit *= 2;
    }
    my $subclass = $classes[$kind] // q{UnknownError};
    return ( $class . qq{::$subclass} )->throw(%fields);
}

1;

__END__

=head1 NAME

Math::RiceMath::Extreme::Error - caller-owned C error details

=head1 DESCRIPTION

Errors stringify to C<reason>; C<throw> raises an instance. Accessors: C<status>, C<kind>,
C<kind_name>, C<field>, C<reason>, C<position> (undefined without an argument), and
C<expected>, C<found>, C<index>, C<expected_value>, C<found_value> (undefined unless set).
Subclasses: InvalidInput, NoValue, NoConvergence, NullPointer, Panic, UnknownError,
Ok and LibraryNotFound, all in this namespace.

=cut
