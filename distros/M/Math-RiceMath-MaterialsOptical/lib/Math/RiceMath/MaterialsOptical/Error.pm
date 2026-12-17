package Math::RiceMath::MaterialsOptical::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => \&message, fallback => 1;
our $VERSION = 'v0.1.2';
my @FIELDS = qw(status kind kind_name field reason position
    expected found index expected_value found_value);
my %CLASS_OF = ( 1 => 'InvalidInput', 2 => 'NoValue', 3 => 'NullPointer', 4 => 'Panic' );

sub throw {
    my ( $class, %args ) = @_;
    if ( $class eq __PACKAGE__ ) {
        my $kind = $args{status} & 255;
        my $pos  = $args{status} >> 8;
        $class .= q{::} . ( $CLASS_OF{$kind} || 'UnknownError' );
        @args{qw(kind position)} = ( $kind, $pos ? $pos - 1 : undef );
    }
    croak bless \%args, $class;
}

sub message { my ($self) = @_; return $self->{reason} // $self->{kind_name}; }
for my $name (@FIELDS) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- accessors are made from one list
    no strict 'refs';
    *{$name} = sub { my ($self) = @_; return $self->{$name} };
}
for my $name ( values %CLASS_OF, 'UnknownError', 'LibraryNotFound' ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- install the shared base class
    no strict 'refs';
    @{ __PACKAGE__ . "::${name}::ISA" } = (__PACKAGE__);
}
1;
__END__

=head1 NAME

Math::RiceMath::MaterialsOptical::Error - error classes of the optical materials functions

=cut
