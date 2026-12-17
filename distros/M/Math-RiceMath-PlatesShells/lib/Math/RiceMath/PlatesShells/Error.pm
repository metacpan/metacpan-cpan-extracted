package Math::RiceMath::PlatesShells::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => 'message', fallback => 1;
my @classes = qw(Ok InvalidInput NullPointer Panic UnknownError);
my @kinds   = qw(ok invalid_input null_pointer panic unknown_error);

sub throw {
    my ( $class, %fields ) = @_;
    croak bless \%fields, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %fields;
    @fields{qw(status kind kind_name field reason position)} = (
        $status,        $kind, $kinds[$kind] // 'unknown',
        $detail->field, $detail->reason, ( $status >> 8 ) - 1
    );
    for my $name (qw(field reason)) {
        $fields{$name} =~ s/\x00.*\z//xms;
    }
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $detail->$name() if $detail->set & $bit;
        $bit <<= 1;
    }
    return bless \%fields, $class . '::' . ( $classes[$kind] // 'UnknownError' );
}

sub message {
    my ($self) = @_;
    return $self->{message} // "$self->{kind_name}: $self->{field}: $self->{reason}";
}
for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed accessor names only.
    no strict 'refs';
    *{$name} = sub { return $_[0]->{$name}; };
}

for my $name ( @classes, 'LibraryNotFound' ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Declare the fixed error subclass hierarchy.
    no strict 'refs';
    @{ __PACKAGE__ . '::' . $name . '::ISA' } = (__PACKAGE__);
}
1;
__END__
=head1 NAME

Math::RiceMath::PlatesShells::Error - Structured C library failures

=head1 DESCRIPTION

Accessors: status, kind, kind_name, field, reason, position, expected, found,
index, expected_value, found_value. Unmarked numeric fields return undef.
Positions start at zero; -1 means unknown. Errors stringify to a message.
C<throw> raises an instance from named fields. C kinds have matching subclasses.

=cut
