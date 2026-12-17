package Math::RiceMath::Paraxial::Error;
use 5.020;
use strict;
use warnings;
use Symbol qw(qualify_to_ref);
use Carp   ();
use overload '""' => 'message', fallback => 1;
sub throw { my ( $class, $fields ) = @_; Carp::croak( bless $fields, $class ); }

sub message {
    my ($self) = @_;
    return join ': ', grep { defined && length } @{$self}{qw(kind_name field reason)};
}

sub from_detail {
    my ( $class, $status, $detail ) = @_;
    my @classes = qw(UnknownError InvalidInput NoValue NullPointer Panic UnknownError);
    my @names   = qw(unknown invalid_input no_value null_pointer panic unknown_error);
    my $kind    = $status & 255;
    my %fields  = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[$kind] // 'unknown',
        position  => ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef
    );
    for my $name (qw(field reason)) { ( $fields{$name} = $detail->$name ) =~ s/\x00.*\z//xms; }
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $detail->$name if $detail->set & $bit;
        $bit <<= 1;
    }
    return ( $class . '::' . ( $classes[$kind] // 'UnknownError' ) )->throw( \%fields );
}
for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    *{ qualify_to_ref( $name, __PACKAGE__ ) } = sub { return $_[0]->{$name}; };
}

for my $name (qw(InvalidInput NoValue NullPointer Panic UnknownError LibraryNotFound)) {
    *{ qualify_to_ref( "Math::RiceMath::Paraxial::Error::$name" . '::ISA' ) } = [__PACKAGE__];
}
1;
__END__
=head1 NAME

Math::RiceMath::Paraxial::Error - C status and caller-owned error details

=cut
