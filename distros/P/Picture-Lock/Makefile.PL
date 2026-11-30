use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::Depends;
use Config;
use File::Find ();
use File::Spec;
use File::Temp ();

# The engine is plain C under src/, one object a file, and never sees perl.h.
# Lock.xs sits at the top of the dist and the build is the single-extension
# one. MakeMaker's own .c rule drops an object in the current directory, so
# each src/ object gets a rule of its own in the postamble.
#
# The globs run at CONFIGURE time: re-run Makefile.PL after adding a file.
my @src     = sort glob('src/*.c');
my @objects = map { (my $o = $_) =~ s/\.c\z/\$(OBJ_EXT)/; $o } @src;
my @headers = ('include/piclock/config.h', 'include/piclock_abi.h',
               grep { $_ ne 'include/piclock/config.h' } sort glob('include/piclock/*.h'));
my @xs      = sort glob('xs/*.xs');

# ---- probes -------------------------------------------------------------- *
# Each one COMPILES AND LINKS a program: a function a header declares and the
# C library lacks must not be chosen. The answers go to
# include/piclock/config.h, which the module build and `make ctest` both read.
my $devnull = File::Spec->devnull;
my $tmp     = File::Temp::tempdir(CLEANUP => 1);

# bare is for a question about the compiler as the harness will run it, with
# none of perl's flags.
sub probe {
    my ($name, $code, $bare) = @_;
    my $c   = File::Spec->catfile($tmp, "$name.c");
    my $exe = File::Spec->catfile($tmp, "$name$Config{_exe}");
    my $flags = $bare ? '' : $Config{ccflags};
    open my $fh, '>', $c or die "cannot write $c: $!";
    print {$fh} $code;
    close $fh;
    my $ok = system(qq{$Config{cc} $flags -o "$exe" "$c" >$devnull 2>&1}) == 0
        && -e $exe;
    printf "probe %-18s %s\n", $name, $ok ? 'yes' : 'no';
    return $ok;
}

my %have;
if ($^O ne 'MSWin32') {
    $have{FSTAT} = probe('fstat', <<'C');
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
int main(void) { struct stat s; return stat(".", &s) != 0 || fstat(fileno(stdin), &s) != 0 || S_ISREG(s.st_mode) > 1 || S_ISDIR(s.st_mode) > 1; }
C
    $have{OPENAT} = probe('openat', <<'C');
#include <sys/types.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
int main(void) {
    struct stat s;
    char b[8];
    int fd = openat(AT_FDCWD, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    DIR *d = fdopendir(fd);
    return fstatat(fd, "x", &s, AT_SYMLINK_NOFOLLOW) + mkdirat(fd, "x", 0700)
        + symlinkat("x", fd, "y") + (int)readlinkat(fd, "y", b, sizeof b) + dirfd(d);
}
C
    $have{UTIMENSAT} = probe('utimensat', <<'C');
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
int main(void) {
    struct timespec t[2];
    t[0].tv_sec = 0; t[0].tv_nsec = UTIME_OMIT; t[1].tv_sec = 0; t[1].tv_nsec = 0;
    return futimens(0, t) + utimensat(AT_FDCWD, "x", t, AT_SYMLINK_NOFOLLOW);
}
C
    $have{ST_MTIM} = probe('st_mtim', <<'C');
#include <sys/types.h>
#include <sys/stat.h>
int main(void) { struct stat s; s.st_mtim.tv_nsec = 0; return (int)s.st_mtim.tv_nsec; }
C
    $have{ST_MTIMESPEC} = probe('st_mtimespec', <<'C');
#include <sys/types.h>
#include <sys/stat.h>
int main(void) { struct stat s; s.st_mtimespec.tv_nsec = 0; return (int)s.st_mtimespec.tv_nsec; }
C
    $have{ST_MTIMENSEC} = probe('st_mtimensec', <<'C');
#include <sys/types.h>
#include <sys/stat.h>
int main(void) { struct stat s; s.st_mtimensec = 0; return (int)s.st_mtimensec; }
C
    $have{TERMIOS} = probe('termios', <<'C');
#include <signal.h>
#include <termios.h>
#include <unistd.h>
int main(void) {
    struct termios t;
    struct sigaction s;
    return tcgetattr(0, &t) == 0 && tcsetattr(0, TCSAFLUSH, &t) != 0 && sigaction(SIGINT, NULL, &s) != 0;
}
C
    $have{SCREEN} = probe('screen', <<'C');
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/time.h>
#include <fcntl.h>
#include <signal.h>
#include <termios.h>
#include <unistd.h>
int main(void) {
    struct termios t;
    struct winsize w;
    struct sigaction s;
    struct timeval none;
    fd_set look;
    FD_ZERO(&look);
    FD_SET(0, &look);
    none.tv_sec = 0;
    none.tv_usec = 0;
    return tcgetattr(0, &t) == 0 && ioctl(0, TIOCGWINSZ, &w) != 0 && select(1, &look, NULL, NULL, &none) < 0
        && sigaction(SIGWINCH, NULL, &s) != 0 && open("/dev/tty", O_RDWR | O_NOCTTY) < 0;
}
C
    # A file may be longer than a long holds. Where the system counts its
    # place in a file in 64 bits there is nothing to ask for. Where it does
    # so only when asked, as glibc on a 32 bit machine, config.h asks, and
    # the files of the engine that open anything read config.h before any
    # header of the system's. Where it does not at all, a file of 2 GiB or
    # more is refused by the system in its own words.
    my $offsets = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>
typedef char long_enough[sizeof(off_t) >= 8 ? 1 : -1];
int main(void) { struct stat s; return sizeof s.st_size < 8; }
C
    $have{LARGE_FILES} = probe('large_files', $offsets, 1);
    $have{LARGE_FILES_ASKED} = !$have{LARGE_FILES}
        && probe('large_files_asked', "#define _FILE_OFFSET_BITS 64\n$offsets", 1);
    # What calibrate times a derivation with, and how it learns how much
    # memory could be had. A clock that cannot be set back is taken before
    # the time of day. Linux says what is free in a file, which needs no
    # question here, and the three after the clocks are for the others.
    $have{CLOCK_MONOTONIC} = probe('clock_monotonic', <<'C');
#include <time.h>
int main(void) { struct timespec t; return clock_gettime(CLOCK_MONOTONIC, &t) != 0 || t.tv_nsec < 0; }
C
    $have{GETTIMEOFDAY} = probe('gettimeofday', <<'C');
#include <stddef.h>
#include <sys/time.h>
int main(void) { struct timeval t; return gettimeofday(&t, NULL) != 0 || t.tv_usec < 0; }
C
    $have{MACH_VM} = probe('mach_vm', <<'C');
#include <mach/mach.h>
int main(void) {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    vm_size_t page = 0;
    mach_port_t host = mach_host_self();
    return host_page_size(host, &page) != KERN_SUCCESS
        || host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS
        || vm.free_count + vm.inactive_count == 0;
}
C
    $have{AVPHYS_PAGES} = probe('avphys_pages', <<'C');
#include <unistd.h>
int main(void) { return sysconf(_SC_AVPHYS_PAGES) <= 0 || sysconf(_SC_PAGESIZE) <= 0; }
C
    $have{PHYS_PAGES} = probe('phys_pages', <<'C');
#include <unistd.h>
int main(void) { return sysconf(_SC_PHYS_PAGES) <= 0 || sysconf(_SC_PAGESIZE) <= 0; }
C
}

{
    my $path = 'include/piclock/config.h';
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} "/* Written by Makefile.PL. Do not edit. */\n";
    print {$fh} "#ifndef PICLOCK_CONFIG_H\n#define PICLOCK_CONFIG_H\n";
    print {$fh} "#define PICLOCK_HAVE_$_ 1\n" for grep { $have{$_} } sort keys %have;
    print {$fh} "#ifndef _FILE_OFFSET_BITS\n#define _FILE_OFFSET_BITS 64\n#endif\n" if $have{LARGE_FILES_ASKED};
    print {$fh} "#endif\n";
    close $fh;
}

# The module asks Windows for nothing itself any more. The harness below
# still does: it compiles the random source of Crypt::Symmetric::Primitives.
my $win_libs = $^O eq 'MSWin32' ? '-lbcrypt' : '';

# ---- Picture::Lock as a CONSUMER --------------------------------------------- *
# The hash, the password hash and the seal are those of
# Crypt::Symmetric::Primitives, reached through symprim_abi.h with no Perl
# call between. ExtUtils::Depends finds that header where the module installed
# it, and Crypt::Symmetric::Primitives::_abi_ptr hands over the table when
# this loads. Nothing of it is linked.
#
# It must be installed, or in @INC, before this file can run: that is what
# CONFIGURE_REQUIRES says below, and a missing one stops here by name.

# ---- the header another extension is given -------------------------------- *
# include/piclock_abi.h is the whole of what a consumer compiles against. The
# table it describes is asked for when the consumer loads, by
# Picture::Lock::_abi_ptr, so nothing is linked and no symbol is exported by
# name. ExtUtils::Depends puts the header beside the built module, in
# Picture/Lock/Install/, and writes the Files.pm that a consumer's own
# ExtUtils::Depends reads to find it.
#
# NO set_inc. What is recorded there is handed to every consumer, and this
# dist's own -I. and -Iinclude mean nothing in a consumer's directory. The one
# path a consumer needs is where the header was installed, and its
# ExtUtils::Depends works that out for itself.
my @consumed = ('Crypt::Symmetric::Primitives', 'Image::Pixels');
my $pkg = eval { ExtUtils::Depends->new('Picture::Lock', @consumed) };
unless ($pkg) {
    warn "Picture::Lock needs @consumed to be installed before it is configured:\n$@";
    exit 0;
}
$pkg->install('include/piclock_abi.h');
mkdir 'Install' unless -d 'Install';
$pkg->save_config('Install/Files.pm');

my %dep = $pkg->get_makefile_vars;
# It hands back an empty LIBS and an LDFROM that would take the place of
# MakeMaker's own. Its INC is the one thing wanted of it: where the headers
# of what is consumed were installed.
delete @dep{qw(LIBS LDFROM)};
my $consumed_inc = delete $dep{INC} // '';
# Its PM map takes the place of the one MakeMaker would have found, so all
# that is under lib/ is put back by hand, the .pod with the .pm.
File::Find::find(sub {
    return unless -f && /\.(?:pm|pod)\z/;
    (my $rel = $File::Find::name) =~ s{^lib/}{};
    $dep{PM}{$File::Find::name} = "\$(INST_LIB)/$rel";
}, 'lib');

my %WriteMakefileArgs = (
    %dep,
    NAME             => 'Picture::Lock',
    AUTHOR           => ['LNATION <email@lnation.org>'],
    VERSION_FROM     => 'lib/Picture/Lock.pm',
    ABSTRACT_FROM    => 'lib/Picture/Lock.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
        'ExtUtils::Depends'   => '0.404',
        'Crypt::Symmetric::Primitives' => '0.01',
        'Image::Pixels'       => '0.01',
    },
    TEST_REQUIRES => {
        'Test::More'          => '0.88',
        'ExtUtils::Depends'   => '0.404',
    },
    PREREQ_PM => {
        'Ex::Op' => '0.03',
        'Crypt::Symmetric::Primitives' => '0.01',
        'Image::Pixels' => '0.01',
    },
    EXE_FILES => ['bin/piclock'],
    XS     => { 'Lock.xs' => 'Lock.c' },
    OBJECT => join(' ', 'Lock$(OBJ_EXT)', @objects),
    INC    => "-I. -Iinclude $consumed_inc",
    depend => {
        'Lock.c'         => join(' ', @xs),
        'Lock$(OBJ_EXT)' => join(' ', @headers),
    },
    # ExtUtils::Depends has macros of its own on Windows, and a macro key
    # written after %dep would take their place: INST_DYNAMIC_LIB would be
    # gone and the make would stop.
    macro => { %{ $dep{macro} || {} }, TARFLAGS => "--format=ustar -c -v -f" },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    clean => { FILES => join ' ', 'Picture-Lock-*', 'include/piclock/config.h',
                        'src/*$(OBJ_EXT)', 'ctest/piclock_ctest$(EXE_EXT)', 'Install' },
);

# Compatibility with old versions of ExtUtils::MakeMaker
unless (eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 }) {
    my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$test_requires} = values %$test_requires;
}

unless (eval { ExtUtils::MakeMaker->VERSION('6.55_03'); 1 }) {
    my $build_requires = delete $WriteMakefileArgs{BUILD_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$build_requires} = values %$build_requires;
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
    unless eval { ExtUtils::MakeMaker->VERSION('6.52'); 1 };
delete $WriteMakefileArgs{MIN_PERL_VERSION}
    unless eval { ExtUtils::MakeMaker->VERSION('6.48'); 1 };
delete $WriteMakefileArgs{LICENSE}
    unless eval { ExtUtils::MakeMaker->VERSION('6.31'); 1 };

WriteMakefile(%WriteMakefileArgs);

sub MY::postamble {
    my $out = "PICLOCK_HEADERS = @headers\n\n";
    for my $c (@src) {
        (my $o = $c) =~ s/\.c\z/\$(OBJ_EXT)/;
        $out .= "$o : $c \$(PICLOCK_HEADERS)\n"
              . "\t\$(CCCMD) \$(CCCDLFLAGS) \$(DEFINE) $c -o $o\n\n";
    }
    # The engine with no perl at all: the plain compiler, no perl flags. FORCE,
    # because ctest is also a directory and make would call it up to date.
    #
    # With no perl there is no table to ask Crypt::Symmetric::Primitives for,
    # nor Image::Pixels, so the harness compiles the sources of both beside
    # these and takes each table from them. SYMPRIM_SRC and IMGPIX_SRC say
    # where they are: the src directory of a Crypt-Symmetric-Primitives tree
    # and of an Image-Pixels tree, in each of which perl Makefile.PL has been
    # run, since it is that which writes the config.h they read. This is a
    # developer's tool, and it needs a shell that has test.
    $out .= "ctest : \$(PICLOCK_HEADERS) FORCE\n"
          . "\t\@test -n \"\$(SYMPRIM_SRC)\" -a -n \"\$(IMGPIX_SRC)\" || { "
          . "echo 'make ctest needs SYMPRIM_SRC and IMGPIX_SRC, the src directories of a Crypt-Symmetric-Primitives tree'; "
          . "echo 'and of an Image-Pixels tree in which perl Makefile.PL has been run:'; "
          . "echo 'make ctest SYMPRIM_SRC=/path/to/Crypt-Symmetric-Primitives/src IMGPIX_SRC=/path/to/Image-Pixels/src'; "
          . "exit 1; }\n"
          . "\t\$(CC) -Wall -Wextra -Iinclude -I\$(SYMPRIM_SRC)/../include -I\$(IMGPIX_SRC)/../include "
          . "-o ctest/piclock_ctest\$(EXE_EXT) "
          . "@src \$(SYMPRIM_SRC)/*.c \$(IMGPIX_SRC)/*.c ctest/main.c $win_libs\n"
          . "\tctest/piclock_ctest\$(EXE_EXT)\n";
    return $out;
}
