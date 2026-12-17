package Math::RiceMath::Thinfilm::FFI;

use strict;
use warnings;

use FFI::Platypus 2.00;

use Math::RiceMath::Thinfilm::Error ();

our $VERSION = 'v0.1.2';

## no critic (Modules::ProhibitMultiplePackages) -- one record class per C struct, as FFI::Platypus::Record needs
{

    package Math::RiceMath::Thinfilm::FFI::Complex;
    use FFI::Platypus::Record;

    record_layout_1( double => 're', double => 'im' );
}
{

    package Math::RiceMath::Thinfilm::FFI::Complex32;
    use FFI::Platypus::Record;

    record_layout_1( float => 're', float => 'im' );
}
{

    package Math::RiceMath::Thinfilm::FFI::Layer;
    use FFI::Platypus::Record;

    record_layout_1( double => 're', double => 'im', double => 'thickness' );
}
{

    package Math::RiceMath::Thinfilm::FFI::Layer32;
    use FFI::Platypus::Record;

    record_layout_1( float => 're', float => 'im', float => 'thickness' );
}
{

    package Math::RiceMath::Thinfilm::FFI::Detail;
    use FFI::Platypus::Record;

    record_layout_1(
        sint32        => 'code',
        uint32        => 'set',
        uint64        => 'expected',
        uint64        => 'found',
        uint64        => 'index',
        double        => 'expected_value',
        double        => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason',
    );
}
## use critic

my $FFI;

# Keep discovery available through the existing internal entry point.
sub library_path {
    require Math::RiceMath::Thinfilm;
    return Math::RiceMath::Thinfilm::library_path();
}

# A callable for one C function: the type list ends with the detail record.
sub function {
    my ( $class, $cname, $types ) = @_;
    if ( !$FFI ) {
        $FFI = FFI::Platypus->new( api => 2, lib => [ library_path() ] );
        $FFI->type("record(Math::RiceMath::Thinfilm::FFI::$_)*")
            for qw(Complex Complex32 Layer Layer32 Detail);
    }
    return $FFI->function( $cname => $types => 'sint32' );
}

sub detail_hash {
    my ( $class, $detail_record ) = @_;
    my %detail = map { $_ => $detail_record->$_ }
        qw(code set expected found index expected_value found_value);
    ( $detail{$_} = $detail_record->$_ // q{} ) =~ s/\0.*\z//xms for qw(field reason);
    return \%detail;
}

1;

__END__

=head1 NAME

Math::RiceMath::Thinfilm::FFI - Internal FFI::Platypus plumbing for Math::RiceMath::Thinfilm

=head1 DESCRIPTION

Internal. C<library_path> uses the discovery order in C<Math::RiceMath::Thinfilm>.
It returns an existing library file or throws C<LibraryNotFound>.
C<function> gives a callable for a C name and type list; C<detail_hash> gives a detail record as a hash.

=cut
