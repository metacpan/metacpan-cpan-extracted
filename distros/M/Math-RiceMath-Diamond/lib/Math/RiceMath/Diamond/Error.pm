package Math::RiceMath::Diamond::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
for my $field (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install named accessors only.
    *{$field} = sub { return $_[0]->{$field}; };
}
my @classes = qw(InvalidInput NoValue NullPointer Panic UnknownError LibraryNotFound);
for my $name (@classes) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Set inheritance for fixed error classes.
    @{ __PACKAGE__ . "::${name}::ISA" } = (__PACKAGE__);
}

sub throw {
    my ( $class, %fields ) = @_;
    $fields{message} //= "$fields{kind_name}: $fields{field}: $fields{reason}";
    croak bless \%fields, $class;
}

sub check {
    my ( $status, $detail ) = @_;
    return if !$status;
    my @names = qw(ok invalid_input no_value null_pointer panic unknown_error);
    my $kind  = $status & 255;
    my %fields;
    @fields{qw(status kind kind_name field reason position)} = (
        $status,        $kind,           $names[$kind] // 'unknown',
        $detail->field, $detail->reason, $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    $fields{field}  =~ s/\x00.*//sx;
    $fields{reason} =~ s/\x00.*//sx;
    my $bit = 1;

    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $detail->$name if $detail->set & $bit;
        $bit *= 2;
    }
    my $class = __PACKAGE__ . '::'
        . ( $kind >= 1 && $kind <= 5 ? $classes[ $kind - 1 ] : 'UnknownError' );
    $class->throw(%fields);
    return;
}
1;
__END__
=head1 NAME

Math::RiceMath::Diamond::Error - C status and caller-owned error details

=head1 DESCRIPTION

Accessors: C<status>, C<kind>, C<kind_name>, C<field>, C<reason>, C<position>.
Errors stringify; C<throw> accepts fields. Position and unset numeric fields are undef.
Subclasses: C<InvalidInput>, C<NoValue>,
C<NullPointer>, C<Panic>, C<UnknownError> and C<LibraryNotFound>.

=cut
