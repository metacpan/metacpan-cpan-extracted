#<<<
package Math::RiceMath::Dynamics::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => sub { return $_[0]->{message} }, fallback => 1; my @kinds = qw(Ok InvalidInput Unstable NotPositiveDefinite NotConverged NullPointer Panic UnknownError);
my @names = qw(ok invalid_input unstable not_positive_definite not_converged null_pointer panic unknown_error);
sub throw {
    my ( $class, %fields ) = @_;
    croak bless \%fields, $class;
}
sub from_detail {
    my ( $class, $detail ) = @_; my $status = $detail->code; my $kind   = $status % 256;
    my %fields = (status=>$status, kind=>$kind, kind_name=>$names[$kind],
        field=>$detail->field, reason=>$detail->reason,
        position=>$status >= 256 ? int($status/256)-1 : undef);
    $fields{field}  =~ s/\0.*\z//xms;
    $fields{reason} =~ s/\0.*\z//xms; my $bit = 1;
    for my $key (qw(expected found index expected_value found_value)) {
        $fields{$key} = $detail->$key if $detail->set & $bit;
        $bit *= 2;
    }
    $fields{message} = "$fields{kind_name}: $fields{field} $fields{reason}";
    my $subclass = $class . q{::} . $kinds[$kind];
    return $subclass->throw(%fields);
}
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install fixed error classes and accessors.
    for my $key (qw(status kind kind_name field reason position
        expected found index expected_value found_value)) {
        *{$key} = sub { return $_[0]->{$key} };
    }
    for my $kind ( @kinds, 'LibraryNotFound' ) {
        @{ __PACKAGE__ . "::${kind}::ISA" } = (__PACKAGE__);
    }
}
1;
#>>>
__END__
=head1 NAME

Math::RiceMath::Dynamics::Error - Per-call C error details

=head1 DESCRIPTION

Errors stringify to their message. Accessors: status, kind, kind_name, field, reason,
position (C argument or undef), expected, found, index, expected_value, found_value.
Numeric fields are undef unless present. Subclasses match C kinds; LibraryNotFound
reports loader paths. throw takes named fields; from_detail throws the matching class.

=cut
