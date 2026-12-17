package Math::RiceMath::Cosmo::Error;

use strict;
use warnings;
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;

my @kinds = qw(UnknownError InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
my @names
    = qw(unknown_error invalid_input no_value no_convergence null_pointer panic unknown_error);
for my $name ( @kinds, 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install error subclasses.
    @{ __PACKAGE__ . '::' . $name . '::ISA' } = (__PACKAGE__);
}
for my $field (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install read-only accessors.
    *{$field} = sub { return $_[0]->{$field} };
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $code = $detail->code;
    my $kind = $code & 255;
    my %data = (
        status    => $code,
        kind      => $kind,
        kind_name => $names[$kind],
        field     => $detail->field,
        reason    => $detail->reason,
        position  => ( $code >> 8 ? ( $code >> 8 ) - 1 : undef )
    );
    $data{$_} =~ s/\0.*\z//sx for qw(field reason);
    my $bit = 1;
    for my $field (qw(expected found index expected_value found_value)) {
        $data{$field} = $detail->$field if $detail->set & $bit;
        $bit <<= 1;
    }
    $data{message} = "$data{kind_name}: $data{field}: $data{reason}";
    return bless \%data, $class . '::' . $kinds[$kind];
}

sub throw {
    my ( $class, $data ) = @_;
    my $error = ref $class ? $class : bless $data, $class;
    die $error;    ## no critic (ErrorHandling::RequireCarping) -- Preserve the typed exception object.
}

1;

__END__

=head1 NAME

Math::RiceMath::Cosmo::Error - Typed C library errors

=head1 DESCRIPTION

Accessors expose the C status, kind, kind_name, field, reason and argument position.
Numeric payload accessors return undef unless their C detail bit is set.
Errors stringify to their message; C<throw> throws the typed object.
Subclasses: InvalidInput, NoValue, NoConvergence, NullPointer, Panic, UnknownError,
and LibraryNotFound, all under this namespace.

=cut
