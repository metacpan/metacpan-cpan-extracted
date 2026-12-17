package Math::RiceMath::Combustion::Error;
use 5.020;
use strict;
use warnings;
use Carp   qw(croak);
use Symbol qw(qualify_to_ref);
use overload q{""} => sub { return $_[0]->{message}; }, fallback => 1;
our @KINDS
    = qw(Ok InvalidInput OutOfRange NoSolution NoConvergence Singular NullPointer Panic UnknownError);

for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    *{ qualify_to_ref( $name, __PACKAGE__ ) } = sub { return $_[0]->{$name}; };
}

sub throw {
    my ( $class, $detail, $name ) = @_;
    my $status = $detail->code;
    my $kind   = $status & 255;
    my %fields = map { $_ => $detail->$_ } qw(field reason);
    @fields{qw(status kind kind_name position)}
        = ( $status, $kind, $name, int( $status / 256 ) - 1 );
    $fields{$_} =~ s/\0.*//xms for qw(field reason);
    my $flag = 1;
    for my $key (qw(expected found index expected_value found_value)) {
        $fields{$key} = $detail->$key if $detail->set & $flag;
        $flag *= 2;
    }
    $fields{message} = "$name: $fields{field}: $fields{reason}";
    croak bless \%fields, __PACKAGE__ . '::' . ( $KINDS[$kind] // 'UnknownError' );
}
for my $kind ( @KINDS, 'LibraryNotFound' ) {
    *{ qualify_to_ref( 'ISA', __PACKAGE__ . '::' . $kind ) } = [__PACKAGE__];
}
1;
__END__
=head1 NAME

Math::RiceMath::Combustion::Error - Structured C diagnostics and exception subclasses
