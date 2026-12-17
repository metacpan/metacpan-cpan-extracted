package Math::RiceMath::Special::FFI;
## no critic (Modules::ProhibitMultiplePackages) -- ABI detail record shares its internal loader file.
package Math::RiceMath::Special::FFI::Detail;
use 5.020;
use strict;
use warnings;

sub layout {
    require FFI::Platypus::Record;
    FFI::Platypus::Record->import;
    return FFI::Platypus::Record::record_layout_1(
        'sint32'      => 'code',
        'uint32'      => 'set',
        'uint64'      => 'expected',
        'uint64'      => 'found',
        'uint64'      => 'index',
        'double'      => 'expected_value',
        'double'      => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason',
    );
}

package Math::RiceMath::Special::FFI;
use Math::RiceMath::Special::Error;
my $ffi;

sub instance {
    return $ffi if $ffi;
    my $path = Math::RiceMath::Special::_library_path();    ## no critic (Subroutines::ProtectPrivateSubs) -- Discovery is shared with the parent module.
    require FFI::Platypus;
    Math::RiceMath::Special::FFI::Detail::layout();
    my $loaded = FFI::Platypus->new( api => 2 );
    $loaded->lib($path);
    $loaded->type( 'record(Math::RiceMath::Special::FFI::Detail)*' => 'detail' );
    $ffi = $loaded;
    return $ffi;
}
1;
__END__
=head1 NAME

Math::RiceMath::Special::FFI - Internal C library loader and ABI records

=cut
