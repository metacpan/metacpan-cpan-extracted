package Math::RiceMath::Ode::Error;
use strict;
use warnings;
use overload q{""} => sub {
    my ($self) = @_;
    return $self->{message} // join ': ',
        grep { defined && length } @{$self}{qw(kind_name field reason)};
    },
    fallback => 1;
my @KINDS = qw(invalid_input step_size_too_small too_many_steps non_finite_value
    singular_matrix null_pointer panic unknown_error);
my @NUMBERS       = qw(expected found index expected_value found_value);
my %CLASS_OF_KIND = map {
    ( $_ + 1 => __PACKAGE__ . q{::} . join q{}, map {ucfirst} split /_/msx, $KINDS[$_] )
} 0 .. $#KINDS;
## no critic (TestingAndDebugging::ProhibitNoStrict) -- subclasses and accessors come from lists
no strict 'refs';
@{ $_ . '::ISA' } = (__PACKAGE__) for values %CLASS_OF_KIND, __PACKAGE__ . '::LibraryNotFound';

for my $name ( qw(status kind kind_name field reason position set), @NUMBERS ) {
    *{ __PACKAGE__ . q{::} . $name } = sub { return $_[0]{$name} };
}
use strict 'refs';
## no critic (ErrorHandling::RequireCarping) -- throw the typed exception object
sub throw {
    my ( $class, %args )   = @_;
    my ( $status, $flags ) = ( $args{status} // 0, $args{set} // 0 );
    my $kind = $status % 256;
    my $self = { %args, status => $status, kind => $kind, set => $flags };
    $self->{kind_name}      = $kind                ? ( $KINDS[ $kind - 1 ] // 'unknown' ) : undef;
    $self->{position}       = $status >= 256       ? int( $status / 256 ) - 1             : undef;
    $self->{ $NUMBERS[$_] } = ( $flags >> $_ ) & 1 ? $args{ $NUMBERS[$_] }                : undef
        for 0 .. $#NUMBERS;
    $class = $CLASS_OF_KIND{$kind} if $class eq __PACKAGE__ && $CLASS_OF_KIND{$kind};
    die bless $self, $class;
}
1;

=for comment Internal layer; see Math::RiceMath::Ode for the public API.
