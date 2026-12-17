package Math::RiceMath::Sections::Error;
use 5.020;
use strict;
use warnings;
use Carp ();
use overload q{""} => \&message, fallback => 1;
our $VERSION = 'v0.1.2';
my @FIELDS = qw(status kind kind_name field reason position
    expected found index expected_value found_value);
my @KINDS = qw(InvalidInput TooFewVertices ZeroArea OutOfRange NullPointer Panic
    UnknownError LibraryNotFound);

for my $name (@FIELDS) {
    no strict 'refs';    ## no critic (ProhibitNoStrict) -- accessors are made from one list
    *{$name} = sub { return $_[0]->{$name} };
}
for my $kind (@KINDS) {
    no strict 'refs';    ## no critic (ProhibitNoStrict) -- one class per C error kind
    @{ __PACKAGE__ . "::${kind}::ISA" } = (__PACKAGE__);
}
sub new   { my ( $class, %arg ) = @_; return bless {%arg}, $class }
sub throw { my ( $class, %arg ) = @_; return Carp::croak( $class->new(%arg) ) }

sub message {
    my ($self) = @_;
    return join ': ', grep { defined && length } @{$self}{qw(kind_name field reason)};
}
1;
__END__

=head1 NAME

Math::RiceMath::Sections::Error - Exception classes of Math::RiceMath::Sections

=head1 DESCRIPTION

L<Math::RiceMath::Sections> throws C<InvalidInput>, C<TooFewVertices>, C<ZeroArea>,
C<OutOfRange>, C<NullPointer>, C<Panic>, C<UnknownError> or C<LibraryNotFound>.
Objects stringify to C<message>. C<new(%fields)> constructs; C<throw(%fields)> throws.
Accessors: C<status> (kind + 256 * (position + 1)), C<kind>, C<kind_name>, C<field>,
C<reason>, C<position> (zero-based or undef), C<expected>, C<found>, C<index>,
C<expected_value>, C<found_value>. Number fields exist only when marked by C<set>.

=cut
