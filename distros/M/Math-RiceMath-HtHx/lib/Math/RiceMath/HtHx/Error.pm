package Math::RiceMath::HtHx::Error;
use 5.020;
use strict;
use warnings;
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
my @classes = qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
my @names   = qw(invalid_input no_value no_convergence null_pointer panic unknown_error);

sub throw {
    my ( $class, $fields ) = @_;
    die ref $class ? $class : bless $fields, $class;    ## no critic (ErrorHandling::RequireCarping) -- Preserve the typed exception object.
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $names[ $kind - 1 ] // 'unknown',
        field     => $detail->field,
        reason    => $detail->reason,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $detail->$name if $detail->set & $bit;
        $bit *= 2;
    }
    for my $name (qw(field reason)) { $fields{$name} =~ s/\x00.*\z//sx; }
    $fields{message} = "$fields{kind_name}: $fields{field}: $fields{reason}";
    return bless \%fields, $class . '::' . ( $classes[ $kind - 1 ] // 'UnknownError' );
}
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed accessor and class table.
    for my $name (
        qw(status kind kind_name field reason position expected found index expected_value found_value)
        )
    {
        *{$name} = sub { return $_[0]->{$name}; };
    }
    for my $name ( @classes, 'LibraryNotFound' ) {
        @{ 'Math::RiceMath::HtHx::Error::' . $name . '::ISA' } = (__PACKAGE__);
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::HtHx::Error - Typed C errors with per-call details

Exceptions stringify to their message; C<throw> takes a hash reference.
Accessors expose C status and detail, with undefined position for unnamed errors
and undefined numbers unless their C<set> bit is present. Each C kind has a subclass.

=cut
