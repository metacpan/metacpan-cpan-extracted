package NativeLib;
use strict;
use warnings;
use Math::RiceMath::Diamond::FFI;

# Return undef when the native calls can run, else the reason for a skip.
sub skip_reason {
    return 'native library not found: set RICEMATH_DIAMOND_LIB to the path of the library file; '
        . 'get it from https://github.com/ricemath/ricemath-diamond/releases'
        if !eval { Math::RiceMath::Diamond::FFI::find_library(); 1 };
    return 'FFI::Platypus required' if !eval { require FFI::Platypus; 1 };
    return;
}

1;
__END__
=head1 NAME

NativeLib - skip reason when the C library or FFI::Platypus is absent

=cut
