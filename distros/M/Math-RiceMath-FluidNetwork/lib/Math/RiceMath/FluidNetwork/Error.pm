package Math::RiceMath::FluidNetwork::Error;
#<<<
use strict; use warnings; use Carp qw(croak); use overload q{""} => sub { $_[0]->{message} }, fallback => 1;
my @classes = qw(OK InvalidInput Singular NoConvergence NoValue Parse NullPointer Panic UnknownError);
my @kinds = qw(ok invalid_input singular no_convergence no_value parse null_pointer panic unknown_error);
for my $class ( @classes, 'LibraryNotFound' ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Symbol installation uses fixed API names.
    no strict 'refs';
    @{ __PACKAGE__ . "::${class}::ISA" } = (__PACKAGE__);
}
for my $field (qw(status kind kind_name field reason position expected found index expected_value found_value)) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Symbol installation uses fixed API names.
    no strict 'refs';
    *{$field} = sub { return $_[0]->{$field}; };
}
sub throw {
    my ( $class, $status, $detail ) = @_; my $kind = $status & 255; my %error = ( status => $status, kind => $kind, kind_name => $kinds[$kind],
        field => $detail->field, reason => $detail->reason,
        position => $status >= 256 ? int( $status / 256 ) - 1 : undef );
    $error{$_} =~ s{\0.*\z}{}msx for qw(field reason); my $bit = 1;
    for my $field (qw(expected found index expected_value found_value)) {
        $error{$field} = $detail->$field if $detail->set & $bit;
        $bit *= 2;
    }
    $error{message} = "$error{kind_name}: $error{field}: $error{reason}";
    croak bless \%error, $class . '::' . ( $classes[$kind] // 'UnknownError' );
}
1;
#>>>
__END__
=head1 NAME

Math::RiceMath::FluidNetwork::Error - Per-call C error details

=head1 DESCRIPTION

Exceptions expose C<status>, C<kind>, C<kind_name>, C<field>, C<reason>, and
C<position> accessors. Numeric C<expected>, C<found>, C<index>,
C<expected_value> and C<found_value> are defined only when the C set bit is present.
C<throw> constructs and throws the subclass for the C kind. String conversion
returns the message. Subclasses are InvalidInput, Singular, NoConvergence,
NoValue, Parse, NullPointer, Panic, UnknownError and LibraryNotFound.

=cut
