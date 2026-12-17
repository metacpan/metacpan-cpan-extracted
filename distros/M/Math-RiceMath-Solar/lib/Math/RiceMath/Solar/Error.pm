package Math::RiceMath::Solar::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;
my @classes = qw(UnknownError InvalidInput NoValue NullPointer Panic UnknownError);
my @kinds   = qw(unknown_error invalid_input no_value null_pointer panic unknown_error);

sub from_detail {
    my ( $class, $status, $detail ) = @_;
    my $kind = $status & 255;
    my $self = {
        status    => $status,
        kind      => $kind,
        kind_name => $kinds[$kind] // 'unknown_error',
        field     => $detail->field,
        reason    => $detail->reason,
        position  => $status >= 256 ? ( $status >> 8 ) - 1 : undef
    };
    for my $text (qw(field reason)) { $self->{$text} =~ s/\x00.*\z//xms; }
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $self->{$name} = $detail->set & $bit ? $detail->$name() : undef;
        $bit <<= 1;
    }
    $self->{message} = join ': ', @{$self}{qw(kind_name field reason)};
    return bless $self, $class . '::' . ( $classes[$kind] // 'UnknownError' );
}

sub throw {
    my ( $self, $fields ) = @_;
    croak ref $self ? $self : bless $fields, $self;
}
for my $name (
    qw(status kind kind_name field reason position expected found index
    expected_value found_value)
    )
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed accessors.
    *{$name} = sub { return $_[0]->{$name} };
}
for my $name ( @classes, 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed subclasses.
    @{"Math::RiceMath::Solar::Error::${name}::ISA"} = (__PACKAGE__);
}
1;
__END__

=head1 NAME

Math::RiceMath::Solar::Error - Structured exceptions from the C library

=head1 DESCRIPTION

Unset details return undef. The throw method raises the object; it stringifies to its message.

=cut
