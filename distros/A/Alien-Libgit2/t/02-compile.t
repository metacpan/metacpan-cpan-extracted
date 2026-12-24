#!/usr/bin/env perl
use Test2::V0;
use Alien::Libgit2;
use ExtUtils::CBuilder;
use File::Basename qw( dirname );
use File::Spec;
use File::Temp qw( tempdir );

# A consumer that compiles against git2.h (XS, a probe) takes its include path
# from Alien::Libgit2->cflags and links with ->libs. The FFI test in
# t/01-alien.t reads neither, so a share build whose gather step left both
# empty passes it. Compile, link and run a program through them to catch that.
# (Test::Alien's xs_ok is no fit: for a share install it links libs_static.)

my $cflags = Alien::Libgit2->cflags;
my $libs   = Alien::Libgit2->libs;
$cflags = '' unless defined $cflags;
$libs   = '' unless defined $libs;

diag 'cflags: ', $cflags eq '' ? '(empty)' : $cflags;
diag 'libs:   ', $libs eq '' ? '(empty)' : $libs;

ok( length($cflags), 'cflags is set' );
ok( length($libs), 'libs is set' );

SKIP: {
    # cflags and libs do not carry a path with whitespace in one piece; FFI
    # consumers load the library by its full path and are not affected.
    skip 'the share dir path contains whitespace', 3
        if Alien::Libgit2->install_type eq 'share'
        && grep { /\s/ } Alien::Libgit2->runtime_prop->{prefix}, Alien::Libgit2->dist_dir;

    my $cb = ExtUtils::CBuilder->new( quiet => 1 );
    skip 'no C compiler available to build a test program', 3
        unless $cb->have_compiler;

    my $dir = tempdir( CLEANUP => 1 );
    my $src = File::Spec->catfile( $dir, 'probe.c' );
    open my $fh, '>', $src or die "cannot write $src: $!";
    print $fh <<'C';
#include <stdio.h>
#include <git2.h>
int main(void) {
  int major, minor, rev;
  git_libgit2_init();
  git_libgit2_version(&major, &minor, &rev);
  printf("%d.%d.%d\n", major, minor, rev);
  git_libgit2_shutdown();
  return 0;
}
C
    close $fh;

    my $obj = eval {
        $cb->compile( source => $src, extra_compiler_flags => [ split ' ', $cflags ] );
    };
    ok( $obj, 'a program including git2.h compiles with cflags' )
        or diag $@;
    skip 'cannot link without an object', 2 unless $obj;

    my $exe = eval {
        $cb->link_executable( objects => $obj, extra_linker_flags => [ split ' ', $libs ] );
    };
    ok( $exe, 'the program links with libs' )
        or diag $@;
    skip 'cannot run without an executable', 1 unless $exe;

    # The libgit2 may sit in a share dir that is on no loader path.
    my ($so) = Alien::Libgit2->dynamic_libs;
    # Windows looks the DLL up through PATH, whose separator is ';'.
    my $libdir = dirname($so);
    my $sep    = $^O eq 'MSWin32' ? ';' : ':';
    my $var    = $^O eq 'MSWin32' ? 'PATH' : $^O eq 'darwin' ? 'DYLD_LIBRARY_PATH' : 'LD_LIBRARY_PATH';
    local $ENV{$var} = join $sep, $libdir, ( defined $ENV{$var} && length $ENV{$var} ? $ENV{$var} : () );
    # No shell on the way: macOS drops DYLD_* variables when a program passes
    # through /bin/sh. Windows keeps the quoted command for paths with spaces.
    my $out;
    if ( $^O eq 'MSWin32' ) {
        $out = `"$exe"`;
    }
    else {
        open my $run, '-|', $exe or die "cannot run $exe: $!";
        local $/;
        $out = <$run>;
        close $run;
    }
    like( $out, qr/^1\.\d+\.\d+$/, 'the program runs and reports the libgit2 version' );
}

done_testing;
