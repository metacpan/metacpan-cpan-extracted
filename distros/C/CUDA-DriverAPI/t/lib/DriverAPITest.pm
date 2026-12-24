package DriverAPITest;
use v5.40;
use Exporter 'import';
use CUDA::DriverAPI;

our @EXPORT_OK = qw(no_device_reason);

# Why the GPU tests cannot run, or undef if a device works. Only "there is no
# usable driver or device" is a reason to skip (no libcuda, the toolkit's
# stub, a driver too old or mismatched, no device): any other failure (out of
# memory, a bug in the module) must fail the test, not hide it. On 2026-12-22
# a GPU host under memory pressure skipped most files and still reported
# success.
#
# $try is for the test of this helper; it defaults to creating the device.
sub no_device_reason ($try = sub { CUDA::DriverAPI->device }) {
    return undef if eval { $try->(); 1 };
    my $error = $@;
    if (ref $error && $error->isa('CUDA::DriverAPI::Error')) {
        return "CUDA device is not available: $error"
            if $error->name =~
            /\ACUDA_ERROR_(?:NO_DEVICE|NOT_INITIALIZED|INSUFFICIENT_DRIVER|SYSTEM_DRIVER_MISMATCH|COMPAT_NOT_SUPPORTED_ON_DEVICE|STUB_LIBRARY)\z/;
    }
    elsif (!ref $error && $error =~ /\ACUDA driver (?:not found|not usable|too old)[: ]/) {
        return "CUDA device is not available: $error";
    }
    die $error;
}

1;
