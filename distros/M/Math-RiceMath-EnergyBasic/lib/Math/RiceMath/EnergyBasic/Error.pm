package Math::RiceMath::EnergyBasic::Error;
use strict;
use warnings;
use Carp   qw(croak);
use Symbol qw(qualify_to_ref);
use overload q{""} => 'message', fallback => 1;
my @names = qw(Ok InvalidInput NoValue NullPointer Panic UnknownError);

sub throw {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my $field  = $detail->field;
    my $reason = $detail->reason;
    $field  =~ s{\x00.*\z}{}xms;
    $reason =~ s{\x00.*\z}{}xms;
    my %error = (
        status    => $status,
        kind      => $kind,
        kind_name => (qw(ok invalid_input no_value null_pointer panic unknown_error))[$kind]
            // 'unknown',
        field    => $field,
        reason   => $reason,
        position => ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef
    );
    my @fields = qw(expected found index expected_value found_value);

    for my $i ( 0 .. $#fields ) {
        my $numeric_field = $fields[$i];
        $error{$numeric_field} = $detail->$numeric_field if $detail->set & ( 1 << $i );
    }
    my $type = $names[$kind] // 'UnknownError';
    croak bless \%error, "${class}::$type";
}

sub message {
    my ($self) = @_;
    return $self->{message} // "$self->{kind_name}: $self->{field}: $self->{reason}";
}
for my $field (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    *{ qualify_to_ref( $field, __PACKAGE__ ) } = sub { return $_[0]->{$field}; };
}
for my $type ( @names[ 1 .. $#names ], 'LibraryNotFound' ) {
    *{ qualify_to_ref( __PACKAGE__ . "::${type}::ISA" ) } = [__PACKAGE__];
}
1;
__END__
=head1 NAME

Math::RiceMath::EnergyBasic::Error - Typed C library failures

=head1 DESCRIPTION

Errors stringify to a message. Accessors expose status, kind, kind_name, field, reason, position and marked numeric details; absent values return undef. C<throw($detail)> raises a subclass for the C kind. LibraryNotFound names the variable, the file name and the release URL.
Licence: MIT OR Apache-2.0.

=cut
