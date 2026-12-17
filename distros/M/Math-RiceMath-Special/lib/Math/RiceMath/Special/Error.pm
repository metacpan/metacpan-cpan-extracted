package Math::RiceMath::Special::Error;
## no critic (ErrorHandling::RequireCarping) -- Throw structured exception objects without modifying their messages.
use 5.020;
use strict;
use warnings;
use overload '""' => sub { return $_[0]->{message}; }, fallback => 1;

my @classes = qw(Ok InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);

sub throw {
    my ( $class, %fields ) = @_;
    die bless \%fields, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my @names  = qw(ok invalid_input no_value no_convergence null_pointer panic unknown_error);
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[$kind] // 'unknown',
        position  => ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef,
        field     => $detail->field,
        reason    => $detail->reason,
    );
    for my $name (qw(field reason)) {
        $fields{$name} =~ s/\x00.*\z//xms;
    }
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $detail->$name if $detail->set & $bit;
        $bit <<= 1;
    }
    $fields{message} = "$fields{kind_name}: $fields{field} $fields{reason}";
    return bless \%fields, $class . '::' . ( $classes[$kind] // 'UnknownError' );
}
for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table-driven public symbols.
    *{$name} = sub { return $_[0]->{$name}; };
}

for my $name ( @classes[ 1 .. $#classes ], 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table-driven error subclasses.
    @{ __PACKAGE__ . '::' . $name . '::ISA' } = (__PACKAGE__);
}
1;
__END__
=head1 NAME

Math::RiceMath::Special::Error - Caller-owned C error details as exceptions

=head1 DESCRIPTION

Accessors expose C detail fields; position is zero based or undef. Unset numeric
fields are undef. Subclasses match C kinds; LibraryNotFound names search paths.
C<throw> raises an object; stringification returns its message.

=cut
