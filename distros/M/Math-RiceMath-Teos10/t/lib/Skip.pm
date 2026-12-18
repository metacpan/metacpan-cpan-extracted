package Skip;

use 5.020;
use strict;
use warnings;

use Exporter qw(import);
our @EXPORT_OK = qw(library_reason);

# Given a C library lookup, when no library file is found, then the reason names the missing
# library; when one is found, then there is no reason to skip.
sub library_reason {
    require Math::RiceMath::Teos10::FFI;
    my $path = eval { Math::RiceMath::Teos10::FFI::library_path() };
    return if defined $path;
    return 'C library not found: set RICEMATH_TEOS10_LIB to libricemath_teos10_capi';
}

1;

__END__

=head1 NAME

Skip - reason for skipping the tests that need the C library

=head1 SYNOPSIS

    use Skip qw(library_reason);
    my $reason = library_reason();
    plan( skip_all => $reason ) if defined $reason;

=head1 DESCRIPTION

C<library_reason> returns undef when the C library is found, and a sentence that names
C<RICEMATH_TEOS10_LIB> when it is not, so that a test can skip with the reason.

=cut
