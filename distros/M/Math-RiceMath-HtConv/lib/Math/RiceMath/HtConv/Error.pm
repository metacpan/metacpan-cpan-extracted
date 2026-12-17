package Math::RiceMath::HtConv::Error;
use 5.020;
use strict;
use warnings;
use overload
    '""'     => sub { return $_[0]{message} },
    'bool'   => sub {1},
    fallback => 1;
our $VERSION = 'v0.1.2';
my @FIELDS
    = qw(message status kind kind_name field reason position expected found index expected_value found_value);
my @KINDS = qw(InvalidInput NoValue OutOfRange NullPointer Panic UnknownError LibraryNotFound);
## no critic (TestingAndDebugging::ProhibitNoStrict) -- symbol table writes make accessors and subclasses
{
    no strict 'refs';
    for my $field (@FIELDS) {
        *{ __PACKAGE__ . "::$field" } = sub { return $_[0]{$field} };
    }
    for my $kind (@KINDS) {
        @{ __PACKAGE__ . "::${kind}::ISA" } = (__PACKAGE__);
    }
}
## use critic
sub throw {
    my ( $class, %args ) = @_;
    my $self = bless {%args}, $class;
    $self->{message} //= join q{: }, map { $self->{$_} // q{} } qw(kind_name field reason);
    die $self;    ## no critic (ErrorHandling::RequireCarping) -- the exception object is thrown as is
}

1;
__END__

=head1 NAME

Math::RiceMath::HtConv::Error - Exception classes of Math::RiceMath::HtConv

C<throw> creates and throws an exception that stringifies to C<message>.
Subclasses: C<InvalidInput>, C<NoValue>, C<OutOfRange>, C<NullPointer>, C<Panic>,
C<UnknownError>, and C<LibraryNotFound>. Accessors expose C<status>, C<kind>,
C<kind_name>, C<field>, C<reason>, C<position> (zero-based or undef), and
C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>
(undef unless the corresponding C C<set> bit is present).

=cut
