use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Test::More;
use Perl::Standalone::Native;

# Check one condition at a time without loading any native code.
my sub target_or_error ($os, %config) {
    local $^O = $os;
    local *Perl::Standalone::Native::Config = {
        usedl => 1, ptrsize => 8, uvsize => 8, ccflags => '', sizesize => 8,
        i32size => 4, intsize => 4, byteorder => '12345678',
        archname => 'MSWin32-x64-multi-thread', usemultiplicity => 1,
        %config,
    };
    return eval { Perl::Standalone::Native::target() } // $@;
}

for my $case (
    [usedl => 0, 'usedl is disabled'],
    [ptrsize => 2, 'unsupported ptrsize 2'],
    [uvsize => 4, 'unsupported uvsize 4'],
    [sizesize => 4, 'sizesize != ptrsize'],
    [i32size => 8, 'i32size != 4'],
    [intsize => 8, 'intsize != 4'],
    [byteorder => '87654321', 'byteorder != 12345678'],
) {
    my ($key, $value, $message) = $case->@*;
    like target_or_error('linux', $key => $value), qr/^Unsupported native Perl ABI: \Q$message\E/, $key;
}

if (${^TAINT}) {
    like target_or_error('linux'), qr/taint mode/, 'taint mode';
} else {
    like target_or_error('MSWin32', archname => 'MSWin32-x86'),
        qr/expected MSWin32-x64-multi-thread, got MSWin32-x86/, 'Windows architecture';
    like target_or_error('MSWin32', usemultiplicity => 0), qr/usemultiplicity is disabled/, 'Windows multiplicity';
    like target_or_error('netbsd'), qr/^Unsupported native platform: netbsd/, 'operating system';
    no warnings 'redefine';
    my $machine = 'riscv64';
    local *POSIX::uname = sub { return ('', '', '', '', $machine) };
    like target_or_error('linux'), qr/^Unsupported native CPU: riscv64/, 'machine architecture';
    $machine = 'amd64';
    is target_or_error('freebsd'), 'freebsd_amd64', 'FreeBSD amd64';
    is target_or_error('linux', ccflags => '-DPERL_RC_STACK'), 'linux_amd64',
        'a reference-counted stack uses the same bridge';
    $machine = 'arm64';
    is target_or_error('freebsd'), 'freebsd_arm64', 'FreeBSD arm64';

    my %small = (ptrsize => 4, sizesize => 4);
    my $arm = 'arm-linux-gnueabihf-thread-multi-64int';
    is target_or_error('linux', %small, archname => $arm), 'linux_arm', 'armhf on a 64-bit kernel';
    like target_or_error('linux', %small, archname => 'arm-linux-gnueabi'),
        qr/^Unsupported native CPU/, 'reject soft-float ARM';
    $machine = 'x86_64';
    my $x86 = 'i686-linux-gnu-thread-multi-64int';
    is target_or_error('linux', %small, archname => $x86), 'linux_i686', 'i686 with 64-bit integers';
    is target_or_error('linux', %small, archname => 'i686-linux', uvsize => 4, byteorder => '1234'),
        'linux_i686', 'i686 with 32-bit integers';
    like target_or_error('linux', %small, archname => 'x86_64-linux-gnux32'),
        qr/^Unsupported native CPU/, 'reject x32';
    like target_or_error('freebsd', %small, archname => 'i686-freebsd'),
        qr/unsupported ptrsize/, 'reject 32-bit FreeBSD';
}

done_testing;
