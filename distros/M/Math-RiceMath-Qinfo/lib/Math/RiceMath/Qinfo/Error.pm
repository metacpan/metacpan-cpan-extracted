package Math::RiceMath::Qinfo::Error;

use strict;
use warnings;
use overload q{""} => \&message, fallback => 1;

our $VERSION = 'v0.2.0';

my @KIND_NAMES = qw(ok invalid_input no_value null_pointer panic unknown_error);

my %CLASS_OF = (
    1 => 'Math::RiceMath::Qinfo::Error::InvalidInput',
    2 => 'Math::RiceMath::Qinfo::Error::NoValue',
    3 => 'Math::RiceMath::Qinfo::Error::NullPointer',
    4 => 'Math::RiceMath::Qinfo::Error::Panic',
    5 => 'Math::RiceMath::Qinfo::Error::UnknownError',
);

# Bit of the C "set" mask and the detail field it marks.
my %SET_FIELD = (
    1  => 'expected',
    2  => 'found',
    4  => 'index',
    8  => 'expected_value',
    16 => 'found_value',
);

my @ACCESSORS = qw(status kind kind_name field reason position set);
push @ACCESSORS, qw(expected found index expected_value found_value);

for my $field (@ACCESSORS) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- accessors are made in a loop
    no strict 'refs';
    *{ __PACKAGE__ . "::$field" } = sub {
        my ($self) = @_;
        return $self->{$field};
    };
}

sub new {
    my ( $class, %fields ) = @_;
    return bless {%fields}, $class;
}

sub throw {
    my ( $class, %fields ) = @_;
    ## no critic (ErrorHandling::RequireCarping) -- the exception is an object
    die $class->new(%fields);
}

sub message {
    my ($self) = @_;
    my $text = $self->{kind_name} // 'error';
    $text .= " in $self->{field}" if defined $self->{field}  && $self->{field} ne q{};
    $text .= ": $self->{reason}"  if defined $self->{reason} && $self->{reason} ne q{};
    return $text;
}

sub _text {
    my ($value) = @_;
    return q{} if !defined $value;
    $value =~ s/\0.*//msx;
    return $value;
}

# Throws the class of the C kind; the detail is the record of the failed call.
sub from_detail {
    my ( $class, $status, $detail ) = @_;
    my $kind   = $status % 256;
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $KIND_NAMES[$kind] // 'unknown',
        field     => _text( $detail->field ),
        reason    => _text( $detail->reason ),
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef,
        set       => $detail->set,
    );
    for my $mask ( sort { $a <=> $b } keys %SET_FIELD ) {
        my $name = $SET_FIELD{$mask};
        $fields{$name} = $detail->$name if $detail->set & $mask;
    }
    my $target = $CLASS_OF{$kind} // $CLASS_OF{5};
    return $target->throw(%fields);
}

## no critic (Modules::ProhibitMultiplePackages) -- one subclass for each C kind
package Math::RiceMath::Qinfo::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::Qinfo::Error';

## no critic (Modules::ProhibitMultiplePackages) -- one subclass for each C kind
package Math::RiceMath::Qinfo::Error::NoValue;
use parent -norequire, 'Math::RiceMath::Qinfo::Error';

## no critic (Modules::ProhibitMultiplePackages) -- one subclass for each C kind
package Math::RiceMath::Qinfo::Error::NullPointer;
use parent -norequire, 'Math::RiceMath::Qinfo::Error';

## no critic (Modules::ProhibitMultiplePackages) -- one subclass for each C kind
package Math::RiceMath::Qinfo::Error::Panic;
use parent -norequire, 'Math::RiceMath::Qinfo::Error';

## no critic (Modules::ProhibitMultiplePackages) -- one subclass for each C kind
package Math::RiceMath::Qinfo::Error::UnknownError;
use parent -norequire, 'Math::RiceMath::Qinfo::Error';

## no critic (Modules::ProhibitMultiplePackages) -- the library is missing
package Math::RiceMath::Qinfo::Error::LibraryNotFound;
use parent -norequire, 'Math::RiceMath::Qinfo::Error';

1;

__END__

=head1 NAME

Math::RiceMath::Qinfo::Error - error classes of Math::RiceMath::Qinfo

=head1 SYNOPSIS

    use Scalar::Util qw(blessed);
    eval { Math::RiceMath::Qinfo::gell_mann_vector( 1, [], [] ); 1 } or do {
        my $e = $@;
        print $e->kind_name, q{ }, $e->field, "\n" if blessed $e;
    };

=head1 DESCRIPTION

The base class holds the status code of the C library and its error detail.
One subclass exists for each C kind: C<InvalidInput>, C<NoValue>, C<NullPointer>,
C<Panic> and C<UnknownError>.
C<LibraryNotFound> is thrown when the C library cannot be found.
An object gives its message when it is used as a string.

=head1 METHODS

=over 4

=item C<status>, C<kind>, C<kind_name>

The status code, its kind (1 to 5) and the name of the kind.

=item C<field>, C<reason>, C<position>

The core name of the input, the reason, and the C argument position (counted from 0), or undef.

=item C<set>, C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>

The number fields of the C detail. Only the fields that C<set> marks exist.

=item C<throw>

Class method: dies with a new object made from its named arguments.

=item C<from_detail>

Class method: dies with the class of the kind of a status and the fields of a detail record.

=back

=head1 LICENSE

MIT OR Apache-2.0

=cut
