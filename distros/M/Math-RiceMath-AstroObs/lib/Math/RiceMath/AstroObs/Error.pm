package Math::RiceMath::AstroObs::Error;
use strict;
use warnings;
use Carp   qw(croak);
use Symbol qw(qualify_to_ref);
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1;
my @classes = qw(UnknownError InvalidInput NoValue NullPointer Panic UnknownError);
my @names   = qw(ok invalid_input no_value null_pointer panic unknown_error);

for my $field (
    qw(status kind kind_name field reason position set expected found index
    expected_value found_value)
    )
{
    *{ qualify_to_ref( $field, __PACKAGE__ ) } = sub { return $_[0]->{$field} };
}

sub throw {
    my ( $self, %fields ) = @_;
    croak ref $self ? $self : bless \%fields, $self;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[$kind] // 'unknown',
        position  => ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef,
        field     => $detail->field,
        reason    => $detail->reason,
        set       => $detail->set
    );
    for my $text (qw(field reason)) {
        $fields{$text} =~ s/\x00.*\z//xms;
    }
    my $bit = 1;
    for my $field (qw(expected found index expected_value found_value)) {
        $fields{$field} = $detail->$field() if $detail->set & $bit;
        $bit <<= 1;
    }
    $fields{message} = "$fields{kind_name}: $fields{field}: $fields{reason} (status $status)";
    return bless \%fields, __PACKAGE__ . '::' . ( $classes[$kind] // 'UnknownError' );
}
for my $subclass (qw(InvalidInput NoValue NullPointer Panic UnknownError LibraryNotFound)) {
    *{ qualify_to_ref( __PACKAGE__ . '::' . $subclass . '::ISA' ) } = [__PACKAGE__];
}

1;
__END__
=head1 NAME

Math::RiceMath::AstroObs::Error - typed C error details

Errors stringify to a message. Accessors expose C status, kind, kind_name, field,
reason, position (zero-based or undef), set, expected, found, index, expected_value
and found_value. Numeric details are undef unless set. Subclasses are InvalidInput,
NoValue, NullPointer, Panic, UnknownError and LibraryNotFound. C<throw> dies with
an error object. LibraryNotFound names the override, platform filenames and prebuilt archive URL.

=cut
