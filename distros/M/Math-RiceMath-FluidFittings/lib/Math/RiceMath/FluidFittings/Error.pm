package Math::RiceMath::FluidFittings::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => 'message', fallback => 1;

my @classes = qw(UnknownError InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
my @kinds   = qw(unknown invalid_input no_value no_convergence null_pointer panic unknown_error);
my @numbers = qw(expected found index expected_value found_value);

sub throw {
    my ( $class, $status, $detail ) = @_;
    if ( $class eq __PACKAGE__ . '::LibraryNotFound' ) {
        croak bless { message => $status }, $class;
    }
    my $kind  = $status & 255;
    my %error = (
        status    => $status,
        kind      => $kind,
        kind_name => $kinds[$kind] // 'unknown',
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef,
        field     => $detail->field,
        reason    => $detail->reason
    );
    $error{$_} =~ s/\x00.*\z//xms for qw(field reason);
    for my $i ( 0 .. $#numbers ) {
        my $name = $numbers[$i];
        $error{$name} = $detail->set & ( 1 << $i ) ? $detail->$name : undef;
    }
    $error{message} = "$error{kind_name}: $error{field}: $error{reason}";
    croak bless \%error, __PACKAGE__ . '::' . ( $classes[$kind] // 'UnknownError' );
}
for my $name ( qw(status kind kind_name field reason position message), @numbers ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install generated accessors and subclass inheritance.
    *{$name} = sub { return $_[0]->{$name} };
}
for my $name ( @classes, 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install generated accessors and subclass inheritance.
    @{ __PACKAGE__ . "::${name}::ISA" } = (__PACKAGE__);
}
1;
__END__
=head1 NAME

Math::RiceMath::FluidFittings::Error - structured C library errors

=head1 DESCRIPTION

C<throw(status, detail)> throws the subclass for the C kind: C<InvalidInput>,
C<NoValue>, C<NoConvergence>, C<NullPointer>, C<Panic>, or C<UnknownError>.
C<LibraryNotFound> reports the explicit and repository library paths.
Errors stringify to their message. Accessors expose C<status>, C<kind>,
C<kind_name>, C<field>, C<reason>, and the zero-based C<position> (undef when
absent). C<expected>, C<found>, C<index>, C<expected_value>, and C<found_value>
are undef unless their C<set> bit is present. Each error owns its values.

=cut
