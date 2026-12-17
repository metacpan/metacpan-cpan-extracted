package Math::RiceMath::Conjunction::Error;
use strict;
use warnings;
use Carp   qw(croak);
use Symbol qw(qualify_to_ref);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
my @classes = qw(UnknownError InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
my @kinds   = qw(unknown invalid_input no_value no_convergence null_pointer panic unknown_error);

for my $field (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    *{ qualify_to_ref( $field, __PACKAGE__ ) } = sub { return $_[0]->{$field}; };
}

sub throw {
    my ( $class, %fields ) = @_;
    croak bless \%fields, $class;
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $kinds[$kind] // 'unknown',
        field     => $detail->field  =~ s/\x00.*\z//xmsr,
        reason    => $detail->reason =~ s/\x00.*\z//xmsr,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        $fields{$name} = $detail->$name() if $detail->set & $bit;
        $bit *= 2;
    }
    $fields{message} = "$fields{kind_name}: $fields{field}: $fields{reason}";
    my $subclass = $classes[$kind] // 'UnknownError';
    return "$class\::$subclass"->throw(%fields);
}
for my $subclass ( @classes, 'LibraryNotFound' ) {
    *{ qualify_to_ref( __PACKAGE__ . '::' . $subclass . '::ISA' ) } = [__PACKAGE__];
}

1;
__END__
=head1 NAME

Math::RiceMath::Conjunction::Error - Caller-owned C error details

=head1 DESCRIPTION

Errors stringify to their message. Accessors expose status, kind, kind_name, field,
reason, position and numeric details (undef unless their C validity bit is set).
C kinds map to InvalidInput, NoValue, NoConvergence, NullPointer, Panic and UnknownError.
LibraryNotFound reports search paths; C<throw> throws an object from named fields.

MIT OR Apache-2.0. Copyright Kevin J. Rice.

=cut
