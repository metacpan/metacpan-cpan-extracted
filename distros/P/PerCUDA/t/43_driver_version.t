use v5.40;
use Test2::V0;
use PerCUDA;
use PerCUDA::Engine::GPU;

# An old CUDA::DriverAPI (one that wraps values it cannot store) is refused
# with a message that says what to do; a fake module stands in for it, so
# this runs everywhere.

BEGIN {

    package CUDA::DriverAPI;
    our $VERSION = 'v0.0.1';
    sub device       { die "not reached\n" }
    sub device_count { 1 }
    $INC{'CUDA/DriverAPI.pm'} = __FILE__;
}

my $error =
    dies { PerCUDA->new(engine => 'gpu', argument => [ a => 'i' ], size => [1], source => 'my $i = thread_index();') };
like $error, qr/CUDA::DriverAPI v0\.1\.0 or later \(this is v0\.0\.1\)/, 'the version is named';
like $error, qr/update it/,                                              'and what to do';
is [ PerCUDA->devices ], [], 'no device is listed';

done_testing;
