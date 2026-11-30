use v5.40;
#
package Alien::PhysFS v0.0.1 {
    use feature 'class';
    no warnings 'experimental::class';
    use Alien::Xrepo::Runtime;
    use Config ();

    class Alien::PhysFS : isa(Alien::Xrepo::Runtime) {

        method recipe {
            my %defaults = ( $self->install_opts );
            return { name => 'Alien-PhysFS', packages => [ { name => 'physfs', kind => 'shared' } ], defaults => \%defaults };
        }

        # The target architecture must follow Perl, not the host: Affix dlopen()s the library into perl.exe, so an
        # ARM64 Perl under emulation still needsan x64 DLL. physfs is built with CMake, whose Windows generator prefers
        # the machine's Visual Studio install; unlike SDL3's hand-written recipes it does not honour xmake's
        # --toolchain=gcc, so deliberately leave the compiler at xmake's default.
        method install_opts {
            my %opts;
            my $arch = $Config::Config{archname} // '';
            my $win  = $^O eq 'MSWin32';
            if    ( $arch =~ /(?:^|-)(?:arm64|aarch64)(?:-|$)/i )        { $opts{arch} = 'arm64' }
            elsif ( $arch =~ /\bx86_64\b|\bamd64\b|(?:^|-)x64(?:-|$)/i ) { $opts{arch} = $win ? 'x64' : 'x86_64' }
            elsif ( $arch =~ /\bi86pc\b/i ) {
                my $is64 = ( $Config::Config{ptrsize} // 0 ) == 8 || $arch =~ /-64(?:-|$)/;
                $opts{arch} = $is64 ? ( $win ? 'x64' : 'x86_64' ) : 'x86';
            }
            elsif ( $arch =~ /\bi[3-6]86\b|(?:^|-)x86(?:-|$)/i ) { $opts{arch} = 'x86' }
            $opts{plat} = 'windows' if $win;

            # NetBSD 10 changed getmntinfo() to take struct statvfs**, but the pinned
            # PhysicsFS 3.3.0 source still uses struct statfs in its BSD CD-ROM probe.
            # Disable only that probe there; the rest of the library is unaffected and
            # getCdRomDirs() simply reports no drives, which is already the truth on
            # a headless runner. The value keeps its Lua quotes because xmake parses
            # --configs as a Lua table; an unquoted -D... is read as negation.
            $opts{configs} = { cflags => q{'-DPHYSFS_NO_CDROM_SUPPORT'} } if $^O eq 'netbsd';
            return %opts;
        }
    }
};
#
1;
