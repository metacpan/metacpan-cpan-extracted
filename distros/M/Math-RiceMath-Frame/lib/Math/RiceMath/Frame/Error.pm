package Math::RiceMath::Frame::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => 'message', fallback => 1;
my @classes
    = qw(UnknownError InvalidInput Unstable NoValue NullPointer Panic UnknownError BadStdDev BadCorrelation Unavailable);

sub throw {
    my ( $class, $detail ) = @_;
    my $code  = $detail->code;
    my $kind  = $code & 255;
    my %error = (
        status    => $code,
        kind      => $kind,
        kind_name => Math::RiceMath::Frame::FFI::ffi()
            ->function( 'rm_frame_error_kind_name', ['sint32'], 'string' )
            ->call($code),
        field    => $detail->field,
        reason   => $detail->reason,
        position => $code >= 256 ? int( $code / 256 ) - 1 : undef
    );
    $error{$_} =~ s/\x00.*\z//msx for qw(field reason);
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $error{$name} = $detail->set & $bit ? $detail->$name : undef;
        $bit *= 2;
    }
    croak bless \%error, $class . '::' . ( $classes[$kind] // 'UnknownError' );
}

sub message {
    my ($self) = @_;
    return $self->{message} // "$self->{kind_name}: $self->{field}: $self->{reason}";
}
for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install accessors by field name.
    *{$name} = sub { return $_[0]->{$name}; };
}

for my $class (
    qw(InvalidInput Unstable NoValue NullPointer Panic UnknownError BadStdDev BadCorrelation Unavailable LibraryNotFound)
    )
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- C kinds determine the exception subclasses.
    @{ __PACKAGE__ . "::${class}::ISA" } = (__PACKAGE__);
}
1;
__END__
=head1 NAME

Math::RiceMath::Frame::Error - Structured errors from the C interface

=head1 DESCRIPTION

Accessors: status, kind, kind_name, field, reason, position (zero based or undef),
expected, found, index, expected_value, found_value. Unset numbers are undef.
throw selects the C-kind subclass; errors own their detail and stringify to messages.

=cut
