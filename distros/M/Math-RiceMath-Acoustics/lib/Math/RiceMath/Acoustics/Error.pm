package Math::RiceMath::Acoustics::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
my @classes = qw(Ok InvalidInput NoValue NullPointer Panic UnknownError);
my @names   = qw(ok invalid_input no_value null_pointer panic unknown_error);
my @numbers = qw(expected found index expected_value found_value);

sub throw {
    my ( $class, $status, $detail ) = @_;
    my $kind  = $status & 255;
    my $name  = $names[$kind] // 'unknown';
    my %error = (
        status    => $status,
        kind      => $kind,
        kind_name => $name,
        field     => $detail->field,
        reason    => $detail->reason,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    for my $text (qw(field reason)) { $error{$text} =~ s/\x00.*\z//xms; }
    for my $i    ( 0 .. $#numbers ) {
        my $field = $numbers[$i];
        $error{$field} = $detail->set & ( 1 << $i ) ? $detail->$field : undef;
    }
    $error{message} = "$name: $error{field}: $error{reason}";
    my $subclass = $classes[$kind] // 'UnknownError';
    croak bless \%error, $class . '::' . $subclass;
}

sub library_not_found {
    my ( $class, $message ) = @_;
    croak bless { message => $message }, $class . '::LibraryNotFound';
}

# Accessors and subclass inheritance have the same shape for every C kind.
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed accessor and class names only.
    for my $field ( qw(status kind kind_name field reason position), @numbers ) {
        *{$field} = sub { return $_[0]->{$field}; };
    }
    for my $suffix ( @classes, 'LibraryNotFound' ) {
        @{ __PACKAGE__ . '::' . $suffix . '::ISA' } = (__PACKAGE__);
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Acoustics::Error - Structured C error details

=cut
