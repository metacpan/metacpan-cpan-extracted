package Math::RiceMath::Qmc::Error;
use 5.020;
use strict;
use warnings;
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;
my @classes = qw(Success InvalidInput LengthMismatch NullPointer Panic UnknownError);
my @names   = qw(ok invalid_input length_mismatch null_pointer panic unknown_error);

sub throw {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %error  = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[$kind],
        field     => $detail->field,
        reason    => $detail->reason,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    for my $name (qw(field reason)) { $error{$name} =~ s/\0 .* \z//xms; }
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $error{$name} = $detail->$name() if $detail->set & $bit;
        $bit *= 2;
    }
    $error{message} = "$error{kind_name}: $error{field} $error{reason}";
    ## no critic (ErrorHandling::RequireCarping) -- Throw the typed exception object without altering it.
    die bless \%error, $class . q{::} . $classes[$kind];
}

sub library_not_found {
    my ( $class, $message ) = @_;
    ## no critic (ErrorHandling::RequireCarping) -- Throw the typed exception object without altering it.
    die bless { message => $message }, $class . '::LibraryNotFound';
}
for my $class ( @classes[ 1 .. 5 ], 'LibraryNotFound' ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the error inheritance table.
    no strict 'refs';
    @{ 'Math::RiceMath::Qmc::Error::' . $class . '::ISA' } = (__PACKAGE__);
}
for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install read-only field accessors.
    no strict 'refs';
    *{$name} = sub { return $_[0]->{$name} };
}
1;
__END__
=head1 NAME

Math::RiceMath::Qmc::Error - C library error details

=head1 DESCRIPTION

Exceptions stringify to their message. Accessors status, kind, kind_name, field,
reason and position identify the failure. Position is zero based, or undefined.
Accessors expected, found, index, expected_value and found_value return undefined
unless marked in the C detail. throw raises InvalidInput, LengthMismatch,
NullPointer, Panic or UnknownError. library_not_found raises LibraryNotFound.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.
=cut
