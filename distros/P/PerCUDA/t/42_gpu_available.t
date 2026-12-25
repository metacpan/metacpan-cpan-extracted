use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;

# gpu_available decides on the CUDA::DriverAPI error object (->name), not on
# message text. A fake driver stands in for CUDA::DriverAPI.

package Fake::Error {

    sub new ($class, $name, $message = 'an unrelated message') {
        return bless { name => $name, message => $message }, $class;
    }
    sub name    ($self) { return $self->{name} }
    sub message ($self) { return $self->{message} }
}

package Fake::Driver {
    our ($COUNT, $ERROR_COUNT, $ERROR_DEVICE);
    sub device_count ($class)     { die $ERROR_COUNT  if $ERROR_COUNT;  return $COUNT }
    sub device       ($class, $n) { die $ERROR_DEVICE if $ERROR_DEVICE; return bless {}, 'Fake::Device' }
}
$INC{'Fake/Driver.pm'} = 1;

package main;

sub usable (%set) {
    local ($Fake::Driver::COUNT, $Fake::Driver::ERROR_COUNT, $Fake::Driver::ERROR_DEVICE) =
        ($set{count} // 1, $set{on_count}, $set{on_device});
    return PerCUDATest::_gpu_usable('Fake::Driver');
}

sub err ($name, @message) { return Fake::Error->new($name, @message) }

ok usable(),                                      'a device is usable';
ok !PerCUDATest::_gpu_usable('No::Such::Driver'), 'not installed: skip';

for my $name (
    qw(CUDA_ERROR_NO_DEVICE CUDA_ERROR_NOT_INITIALIZED CUDA_ERROR_STUB_LIBRARY CUDA_ERROR_INSUFFICIENT_DRIVER
    CUDA_ERROR_SYSTEM_DRIVER_MISMATCH CUDA_ERROR_COMPAT_NOT_SUPPORTED_ON_DEVICE)
    )
{
    ok !usable(on_count  => err($name)),            "$name from device_count: skip, whatever the message says";
    ok !usable(on_device => err($name)),            "$name from device: skip";
    ok !usable(on_count  => err($name, 'garbled')), "$name: the name decides";
}
ok !usable(count => 0), 'device_count 0: skip';

for my $name (qw(CUDA_ERROR_OUT_OF_MEMORY CUDA_ERROR_INVALID_DEVICE)) {
    like dies { usable(on_count => err($name, 'CUDA_ERROR_NO_DEVICE')) }, qr/not for lack of a GPU/,
        "$name from device_count dies";
    like dies { usable(on_device => err($name, 'CUDA_ERROR_NO_DEVICE')) }, qr/not for lack of a GPU/,
        "$name from device dies, even naming NO_DEVICE in its message";
}

# libcuda missing or unusable is a plain message of CUDA::DriverAPI
for my $text (
    'CUDA driver not found: libcuda.so.1',
    'CUDA driver not usable: cuDriverGetVersion returned CUresult 34',
    'CUDA driver too old: libcuda.so.1 lacks cuGetProcAddress_v2'
    )
{
    (my $copy = $text) =~ s/ at .*//;
    ok !usable(on_count => "$copy at x line 1.\n"), "driver message skips: $copy";
}

done_testing;
