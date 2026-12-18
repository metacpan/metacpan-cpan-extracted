package Math::RiceMath::ChemProps::Error;

use strict;
use warnings;

use Carp   qw(croak);
use Symbol qw(qualify_to_ref);
use overload
    q{""}    => \&message,
    q{bool}  => sub { return 1 },
    fallback => 1;

our $VERSION = 'v0.1.2';

my @FIELDS = qw(status kind kind_name field reason position
    expected found index expected_value found_value);
my %CLASS_OF_KIND = (
    1 => 'InvalidInput',
    2 => 'NoValue',
    3 => 'NullPointer',
    4 => 'Panic',
    5 => 'UnknownError'
);

for my $suffix ( values %CLASS_OF_KIND, 'LibraryNotFound' ) {
    *{ qualify_to_ref( 'ISA', __PACKAGE__ . q{::} . $suffix ) } = [__PACKAGE__];
}

for my $field (@FIELDS) {
    *{ qualify_to_ref( $field, __PACKAGE__ ) } = sub {
        my ($self) = @_;
        return $self->{$field};
    };
}

sub new {
    my ( $class, %arg ) = @_;
    return bless {%arg}, $class;
}

sub throw {
    my ( $class, @arg ) = @_;
    die $class->new(@arg);    ## no critic (ErrorHandling::RequireCarping) -- croak would turn the object into text
}

sub message {
    my ($self) = @_;
    return join q{: }, grep { defined $_ && length $_ } @{$self}{qw(kind_name field reason)};
}

sub from_detail {
    my ( $class, $code, $detail, $kind_name ) = @_;
    my $kind = $code & 255;
    my %arg  = (
        status    => $code,
        kind      => $kind,
        kind_name => $kind_name,
        position  => int( $code / 256 ) - 1,
        map { $_ => $detail->$_ =~ s/\0.*//msxr } qw(field reason),
    );
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $arg{$name} = $detail->$name if $detail->set & $bit;
        $bit <<= 1;
    }
    return ( __PACKAGE__ . q{::} . ( $CLASS_OF_KIND{$kind} // 'UnknownError' ) )->new(%arg);
}

1;

__END__

=head1 NAME

Math::RiceMath::ChemProps::Error - errors of the ChemProps functions

=head1 DESCRIPTION

Base class. A failed call throws a subclass per C kind (C<InvalidInput>, C<NoValue>,
C<NullPointer>, C<Panic>, C<UnknownError>, C<LibraryNotFound>). It has the methods
C<status>, C<kind>, C<kind_name>, C<field>, C<reason>, C<position>, C<message>, and the
number fields C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>.

=cut
