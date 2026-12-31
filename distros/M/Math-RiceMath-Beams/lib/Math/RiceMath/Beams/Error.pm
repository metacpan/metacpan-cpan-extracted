package Math::RiceMath::Beams::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
my @classes
    = qw(Ok InvalidInput LengthMismatch NoValue NullPointer Panic UnknownError LibraryNotFound);
my @names = qw(ok invalid_input length_mismatch no_value null_pointer panic unknown_error);

sub throw {
    my ( $class, $data ) = @_;
    croak bless $data, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    #<<< Decoded C detail fields.
    my %data = (status => $status, kind => $kind, kind_name => $names[$kind] // 'unknown',
        position => ($status >> 8) - 1, field => $detail->field, reason => $detail->reason);
    #>>>
    for my $text (qw(field reason)) { $data{$text} =~ s/\0.*\z//xms; }
    my $bit = 1;
    for my $field (qw(expected found index expected_value found_value)) {
        $data{$field} = $detail->$field() if $detail->set & $bit;
        $bit *= 2;
    }
    $data{message} = "$data{kind_name}: $data{field}: $data{reason} (status $status)";
    return bless \%data, $class . '::' . ( $classes[$kind] // 'UnknownError' );
}
{
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed accessor and subclass table.
    no strict 'refs';
    for my $field (
        qw(status kind kind_name field reason position expected found index expected_value found_value)
        )
    {
        *{ __PACKAGE__ . "::$field" } = sub { return $_[0]->{$field}; };
    }
    for my $class (@classes) { @{ __PACKAGE__ . "::${class}::ISA" } = (__PACKAGE__); }
}
1;
__END__
=head1 NAME

Math::RiceMath::Beams::Error - typed C errors with caller-owned details

Errors stringify to their message. Accessors are status (the complete C code),
kind, kind_name, field, reason and position (-1 when absent). Numeric accessors
expected, found, index, expected_value and found_value are undef unless set.
Subclasses match the C kinds; LibraryNotFound reports a missing library.

=cut
