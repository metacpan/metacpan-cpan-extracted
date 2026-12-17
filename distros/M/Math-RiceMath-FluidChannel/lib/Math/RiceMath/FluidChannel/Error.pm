package Math::RiceMath::FluidChannel::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;
my @classes
    = qw(UnknownError InvalidInput OutOfRange NoValue NoConvergence NullPointer Panic UnknownError);
my @kinds
    = qw(ok invalid_input out_of_range no_value no_convergence null_pointer panic unknown_error);

sub throw {
    my ( $class, %values ) = @_;
    croak bless \%values, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %values = (
        status    => $status,
        kind      => $kind,
        kind_name => $kinds[$kind] // 'unknown',
        field     => $detail->field,
        reason    => $detail->reason,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    for my $text (qw(field reason)) { $values{$text} =~ s/\x00.*\z//xms; }
    my $bit = 1;
    for my $field (qw(expected found index expected_value found_value)) {
        $values{$field} = $detail->set & $bit ? $detail->$field : undef;
        $bit *= 2;
    }
    $values{message} = "$values{kind_name}: $values{field}: $values{reason}";
    return ( __PACKAGE__ . '::' . ( $classes[$kind] // 'UnknownError' ) )->throw(%values);
}
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed accessors and typed subclasses.
    for my $field (
        qw(status kind kind_name field reason position expected found index expected_value found_value)
        )
    {
        *{ __PACKAGE__ . "::$field" } = sub { return $_[0]->{$field} };
    }
    for my $name ( @classes, 'LibraryNotFound' ) {
        @{ __PACKAGE__ . "::${name}::ISA" } = (__PACKAGE__);
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::FluidChannel::Error - Stateless typed C error details

=head1 DESCRIPTION

Accessors: status, kind, kind_name, field, reason, position (zero-based; undef without a parameter),
expected, found, index, expected_value and found_value (undef when their C set bit is absent).
throw takes named fields. Errors stringify to their message.

=cut
