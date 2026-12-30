use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

package Perl::Standalone::Native::Memfd;

use Config;
use POSIX ();

# syscall.ph is optional. Check the running ELF executable as well as
# Config before using Linux's architecture-specific syscall numbers.
my sub memfd_create_number () {
    return unless $^O eq 'linux' && $Config{d_syscall} && $Config{ptrsize} == 8;
    open my $exe, '<:raw', '/proc/self/exe' or return;
    my $length = read($exe, my $header, 20);
    close $exe; # Perl can keep descriptors 0..2 open at scope exit.
    return unless defined($length) && $length == 20;
    return unless substr($header, 0, 6) eq "\x7fELF\x02\x01"; # ELF64, little endian
    my $machine = unpack('x18v', $header);
    return 319 if $machine == 62  && $Config{archname} =~ /\A(?:x86_64|amd64)-/;
    return 279 if $machine == 183 && $Config{archname} =~ /\A(?:aarch64|arm64)-/;
    return;
}

sub create () {
    # A worker interpreter releases its handles on exit, but dlopen's
    # pathname cache is process-wide. Let workers use unique temp files.
    return undef if $INC{'threads.pm'} && threads->tid;
    my $nr = memfd_create_number() or return undef;
    my $name = 'perl-native';
    my $fd = syscall($nr, $name, 0x01 | 0x02); # MFD_CLOEXEC | MFD_ALLOW_SEALING
    return undef if $fd < 0;
    local $^F = 2; # Keep close-on-exec when adopting the descriptor.
    my $fh;
    if ($fd <= 2 || !open($fh, '+<&=', $fd)) {
        POSIX::close($fd);
        return undef;
    }
    binmode $fh, ':raw' or return undef;
    # Respect vm.memfd_noexec, including systems that clear execute bits.
    my $mode = (stat $fh)[2];
    return undef unless defined($mode) && ($mode & 0100);
    chmod 0500, $fh or return undef;
    return $fh;
}

sub seal ($fh) {
    # Linux UAPI linux/fcntl.h: F_ADD_SEALS with F_SEAL_SEAL, SHRINK,
    # GROW and WRITE. Apply after the final syswrite and before dlopen.
    return $^O eq 'linux' && defined fcntl($fh, 1024 + 9, 0x0f);
}

1;
