package Math::RiceMath::Steam::Error;

use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;

our @KINDS = qw(UnknownError InvalidInput OutOfRange NoValue NullPointer Panic UnknownError);
our @NAMES = qw(unknown invalid_input out_of_range no_value null_pointer panic unknown_error);

sub throw {
    my ( $class, %values ) = @_;
    croak bless \%values, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status % 256;
    my %values = (
        status    => $status,
        kind      => $kind,
        kind_name => $NAMES[$kind] // 'unknown',
        field     => $detail->field,
        reason    => $detail->reason,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    $values{$_} =~ s/\x00.*\z//xms for qw(field reason);
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $values{$name} = $detail->$name if $detail->set & $bit;
        $bit *= 2;
    }
    $values{message} = "$values{kind_name} $values{field}: $values{reason} (status $status)";
    my $subclass = $class . '::' . ( $KINDS[$kind] // 'UnknownError' );
    return $subclass->throw(%values);
}

for my $name (
    qw(status kind kind_name field reason position expected found index
    expected_value found_value message)
    )
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed accessors.
    *{$name} = sub { return $_[0]->{$name}; };
}
for my $name ( @KINDS, 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Declare fixed error classes.
    @{ __PACKAGE__ . "::${name}::ISA" } = (__PACKAGE__);
}

1;

__END__

=head1 NAME

Math::RiceMath::Steam::Error - Typed C error details

=head1 DESCRIPTION

Exceptions stringify to C<message>. Accessors: C<status>, C<kind>, C<kind_name>,
C<field>, C<reason>, C<position> (zero based, undef if unnamed), C<expected>,
C<found>, C<index>, C<expected_value>, C<found_value>. Numbers are undef unless
the corresponding C<set> bit is present. C<throw> accepts named fields.

Subclasses: C<InvalidInput>, C<OutOfRange>, C<NoValue>, C<NullPointer>, C<Panic>,
C<UnknownError>, C<LibraryNotFound>, all under C<Math::RiceMath::Steam::Error>.

=cut
