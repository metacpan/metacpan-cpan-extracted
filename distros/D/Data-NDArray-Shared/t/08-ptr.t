use strict;
use warnings;
use Test::More;
use Data::NDArray::Shared;
use File::Temp qw(tempdir);
use POSIX qw(_exit);

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/array";
my $a = Data::NDArray::Shared->new($path, 'i32', 3, 4);
my $bytes = pack('l<*', 1 .. 12);
$a->update_from_bytes($bytes);

my $base = $a->ptr;
is $a->ptr_at(0, 0), $base, 'first element is at the data base';
is $a->ptr_at(2, 3), $base + 44, 'index uses row-major strides in bytes';
is unpack('P48', pack('J', $base)), $bytes, 'base points at the contiguous data';
is unpack('P4', pack('J', $a->ptr_at(1, 2))), pack('l<', 7), 'element pointer addresses bytes';
ok !exists $INC{'PDL.pm'} && !exists $INC{'PDL/Core.pm'}, 'pointer access works without loading PDL';

for my $case ([[], qr/expected 2 indices, got 0/],
              [[1], qr/expected 2 indices, got 1/],
              [[(0) x 9], qr/too many indices/],
              [[-1, 0], qr/index 0 = .* out of range/],
              [[0, 4], qr/index 1 = 4 out of range/]) {
    eval { $a->ptr_at(@{ $case->[0] }) };
    like $@, $case->[1], 'ptr_at rejects an invalid multi-index';
}

my $pid = fork // die "fork: $!";
if (!$pid) {
    $a->reshape(4, 3);
    _exit(0);
}
waitpid($pid, 0);
is $?, 0, 'child reshaped the array';
is $a->ptr, $base, 'reshape keeps the base address';
is $a->ptr_at(1, 2), $base + 20, 'ptr_at uses the new strides after a cross-process reshape';

$a->freeze;
my $ro = Data::NDArray::Shared->new_readonly($path);
is unpack('P48', pack('J', $ro->ptr)), $bytes, 'base address is readable on a PROT_READ map';
is unpack('P4', pack('J', $ro->ptr_at(3, 2))), pack('l<', 12), 'ptr_at works on a PROT_READ map';
eval { $ro->ptr_at(4, 0) };
like $@, qr/ptr_at: index 0 = 4 out of range/, 'PROT_READ map checks bounds too';

open my $file, '+<', $path or die "open: $!";
sysseek($file, 80, 0) == 80 or die "seek to strides: $!";
syswrite($file, pack('Q<', 1 << 63)) == 8 or die "write stride: $!";
eval { $ro->ptr_at(2, 0) };
like $@, qr/computed offset out of range/, 'ptr_at rejects wrapping stride arithmetic';
sysseek($file, 144, 0) == 144 or die "seek to size: $!";
syswrite($file, pack('Q<L<', 1000, 1024)) == 12 or die "write size and itemsize: $!";
sysseek($file, 176, 0) == 176 or die "seek to data offset: $!";
syswrite($file, pack('Q<', 0)) == 8 or die "write data offset: $!";
is $ro->ptr_at(0, 2), $ro->ptr + 8, 'ptr_at uses the cached item width';
is unpack('P4', pack('J', $ro->ptr)), pack('l<', 1), 'ptr ignores a corrupted header offset';
sysseek($file, 80, 0) == 80 or die "seek to strides: $!";
syswrite($file, pack('Q<', 12)) == 8 or die "write stride: $!";
eval { $ro->ptr_at(1, 0) };
like $@, qr/computed offset out of range/, 'ptr_at uses the cached element count';

done_testing;
