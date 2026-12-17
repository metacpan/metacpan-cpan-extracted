package Math::RiceMath::OptimSmall::Error;
use 5.020;
use strict;
use warnings;
use Symbol qw(qualify_to_ref);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
use Carp qw(croak);
my @classes
    = qw(Ok InvalidInput NonFiniteValue IterationLimit NotPositiveDefinite NullPointer Panic UnknownError);
my @names
    = qw(ok invalid_input non_finite_value iteration_limit not_positive_definite null_pointer panic unknown_error);

for my $subclass ( @classes, 'LibraryNotFound' ) {
    *{ qualify_to_ref( __PACKAGE__ . q{::} . $subclass . '::ISA' ) } = [__PACKAGE__];
}
for my $key (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    *{ qualify_to_ref( $key, __PACKAGE__ ) } = sub { return $_[0]->{$key}; };
}

sub throw {
    my ( $class, $status, $detail ) = @_;
    my $kind = $status & 255;
    my %error;
    @error{qw(status kind kind_name field reason)}
        = ( $status, $kind, $names[$kind], $detail->field, $detail->reason );
    $error{position} = ( $status >> 8 ) - 1 if $status >> 8;
    my $bit = 1;
    for my $key (qw(expected found index expected_value found_value)) {
        $error{$key} = $detail->$key if $detail->set & $bit;
        $bit *= 2;
    }
    for my $key (qw(field reason)) { $error{$key} =~ s/\x00.*\z//xms; }
    $error{message} = "$error{kind_name}: $error{field} $error{reason}";
    croak bless \%error, $class . q{::} . $classes[$kind];
}

sub missing {
    my ( $class, $message ) = @_;
    croak bless { message => $message }, $class . '::LibraryNotFound';
}
1;
__END__
=head1 NAME

Math::RiceMath::OptimSmall::Error - Typed C status and per-call error details

=head1 DESCRIPTION

Typed C exceptions stringify to messages. Accessors expose status, kind, kind_name, field, reason, position and present numeric details (otherwise undef). Subclasses follow CamelCase C kinds; LibraryNotFound reports lookup paths.

=cut
