use v5.40;
use Test2::V0;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

ok lives { require CUDA::DriverAPI }, 'CUDA::DriverAPI loads, with or without an NVIDIA driver';
is \@warnings, [], 'without warnings';

ok lives { my @version = CUDA::DriverAPI->nvrtc_version }, 'NVRTC is linked, not loaded with the driver';

# Without a usable driver, device() reports why instead of failing to load.
my $error = eval { CUDA::DriverAPI->device; 1 } ? undef : $@;
if (defined $error) {
    like "$error", qr/\A(?:CUDA driver |CUDA error at \w+:)/, "device() explains the missing driver or device: $error";
}
else {
    pass 'a CUDA device is available';
}

done_testing;
