package Math::RiceMath::Thinfilm::Error;

use strict;
use warnings;

use overload q{""} => sub { return $_[0]->message }, fallback => 1;

our $VERSION = 'v0.1.2';

# C kind number => [ kind name, class suffix ].
my %KIND = (
    1 => [ 'invalid_input', 'InvalidInput' ],
    2 => [ 'no_value',      'NoValue' ],
    3 => [ 'null_pointer',  'NullPointer' ],
    4 => [ 'panic',         'Panic' ],
    5 => [ 'unknown_error', 'UnknownError' ],
);
my @NUMBERS = qw(expected found index expected_value found_value);

for my $suffix ( ( map { $_->[1] } values %KIND ), 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- symbol table install
    @{"Math::RiceMath::Thinfilm::Error::${suffix}::ISA"} = ('Math::RiceMath::Thinfilm::Error');
}

for my $name ( qw(status kind kind_name field reason position set), @NUMBERS ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- symbol table install
    *{$name} = sub { return $_[0]{$name} };
}

sub class_for_kind {
    my ( $class, $kind ) = @_;
    return 'Math::RiceMath::Thinfilm::Error::' . ( $KIND{$kind} // $KIND{5} )->[1];
}

# Throw the subclass of a C status code, with the fields of the C detail record.
sub from_detail {
    my ( $class, $detail )   = @_;
    my ( $status, $present ) = @{$detail}{qw(code set)};
    my $kind = $status & 255;
    my %self = (
        status    => $status,
        kind      => $kind,
        kind_name => ( $KIND{$kind} // ['unknown'] )->[0],
        field     => $detail->{field},
        reason    => $detail->{reason},
        position  => ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef,
        set       => $present,
    );
    for my $bit ( 0 .. $#NUMBERS ) {
        $self{ $NUMBERS[$bit] }
            = ( $present & ( 1 << $bit ) ) ? $detail->{ $NUMBERS[$bit] } : undef;
    }
    return $class->class_for_kind($kind)->throw(%self);
}

sub throw {
    my ( $class, %fields ) = @_;
    die bless {%fields}, ref $class || $class;    ## no critic (ErrorHandling::RequireCarping) -- throw the typed exception object unchanged
}

sub message {
    my ($self) = @_;
    return $self->{message} // join q{: }, $self->{kind_name}, $self->{field} // q{},
        $self->{reason} // q{};
}

1;

__END__

=head1 NAME

Math::RiceMath::Thinfilm::Error - Exceptions of Math::RiceMath::Thinfilm

=head1 DESCRIPTION

A failed call throws this class or a subclass of the C kind in C<Math::RiceMath::Thinfilm::Error::>:
C<InvalidInput>, C<NoValue>, C<NullPointer>, C<Panic>, C<UnknownError>, and C<LibraryNotFound>
for a missing library. The object stringifies to its message.

=head1 METHODS

C<throw>, C<from_detail>, C<class_for_kind>, C<message>; the fields C<status>, C<kind>,
C<kind_name>, C<field>, C<reason>, C<position>, C<set>, and the number fields C<expected>,
C<found>, C<index>, C<expected_value>, C<found_value> (undef when not set in C<set>).

=cut
