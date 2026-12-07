use 5.020;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CBuilder;
use File::Temp qw(tempdir);
use File::Spec;

die "PXDE::XCB supports Linux only\n" unless $^O eq 'linux';
my $dir = tempdir(CLEANUP => 1);
my $source = File::Spec->catfile($dir, 'probe.c');
open my $xs, '<', 'XCB.xs' or die $!;
my $code = do { local $/; <$xs> };
my %symbols = map { $_ => 1 } $code =~ /\b(xcb_\w+)\s*\(/g;
open my $fh, '>', $source or die $!;
print {$fh} "#include <xcb/xcb.h>\n#include <xcb/xcbext.h>\n";
print {$fh} "static void (* volatile symbols[])(void) = {\n";
print {$fh} "(void (*)(void))$_,\n" for sort keys %symbols;
print {$fh} "};\nint main(void) { return symbols[0] == 0; }\n";
close $fh or die $!;
my $builder = ExtUtils::CBuilder->new(quiet => 1);
eval {
    my $obj = $builder->compile(source => $source, include_dirs => ['vendor']);
    $builder->link_executable(objects => $obj, extra_linker_flags => '-l:libxcb.so.1');
    1;
} or die "\nCannot link the required public libxcb symbols using -l:libxcb.so.1.\n"
    . "Install the libxcb runtime (Debian/Ubuntu: libxcb1; Fedora: libxcb;\n"
    . "Arch: libxcb; Alpine: libxcb), and a Perl XS C build toolchain.\n"
    . "XCB development headers, pkg-config and Python are not needed.\n"
    . "Compiler details: $@\n";
print 'Verified ', scalar(keys %symbols), " public libxcb symbols with bundled headers.\n";
WriteMakefile(
    NAME => 'PXDE::XCB', VERSION_FROM => 'lib/PXDE/XCB.pm',
    ABSTRACT => 'Small native XCB binding for PXDE',
    AUTHOR => 'Joshua S. Day', LICENSE => 'mit', MIN_PERL_VERSION => '5.020',
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64', 'ExtUtils::CBuilder' => 0 },
    TEST_REQUIRES => { 'Test::More' => '0.98' },
    INC => '-Ivendor',
    # Older MakeMaker Liblist drops -l:filename. Keep the verified flag intact.
    LIBS => [''], dynamic_lib => { OTHERLDFLAGS => '-l:libxcb.so.1' },
    META_MERGE => { 'meta-spec' => { version => 2 }, resources => {
        repository => { type => 'git', url => 'https://github.com/haxmeister/perl-PXDE-XCB.git',
          web => 'https://github.com/haxmeister/perl-PXDE-XCB' },
        bugtracker => { web => 'https://github.com/haxmeister/perl-PXDE-XCB/issues' },
    } },
    clean => { FILES => 'PXDE-XCB-*' },
);
