use strict;
use warnings;
use ExtUtils::MakeMaker 7.12;    # XSMULTI: one .so per lib/**/*.xs

# 8.14 is the oldest libvips of supported LTS distribution (Debian 12),
# so the minimum can be tested with a distribution package.
my $MIN_VIPS = '8.14';

sub pkg_config {
    my $out = `pkg-config @_ 2>/dev/null`;
    return $? == 0 ? $out : undef;
}

unless (defined pkg_config('--exists', 'vips')) {
    # exit 0 without a Makefile: CPAN testers report NA instead of FAIL
    warn "libvips not found by pkg-config. Install the libvips development "
        . "package (e.g. libvips-dev) or set PKG_CONFIG_PATH.\n";
    exit 0;
}

my $version = pkg_config('--modversion', 'vips');
chomp $version;
unless (defined pkg_config("--atleast-version=$MIN_VIPS", 'vips')) {
    warn "libvips $version found, but Vips needs libvips $MIN_VIPS or later.\n";
    exit 0;
}
print "Using libvips $version\n";

my $libs = pkg_config('--libs',   'vips');
my $inc  = pkg_config('--cflags', 'vips');
chomp($libs, $inc);

WriteMakefile(
    NAME             => 'Vips',
    VERSION_FROM     => 'lib/Vips.pm',
    ABSTRACT_FROM    => 'lib/Vips.pm',
    AUTHOR           => 'Sergey Panteleev',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.020',    # caller_cx, croak_sv; copy-on-write for zero-copy new_from_memory
    LIBS             => [$libs],
    INC              => "-I. $inc",
    TYPEMAPS         => ['typemap'],
    XSMULTI          => 1,
    OBJECT           => '$(O_FILES)',
    depend           => {
        '$(O_FILES)' => 'vips_perl.h',
        '$(C_FILES)' => 'typemap',    # xsubpp output depends on it
    },

    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '7.12',    # XSMULTI
    },
    PREREQ_PM => {
        'Exporter'     => 0,
        'IO::Handle'   => 0,
        'Scalar::Util' => 0,
        'XSLoader'     => 0,
        'overload'     => 0,
    },
    TEST_REQUIRES => {
        'Test::More' => '0.96',    # subtest
        'Cwd'        => 0,
        'File::Copy' => 0,
        'File::Spec' => 0,
        'File::Temp' => 0,
        'FindBin'    => 0,
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        prereqs => {
            test => {
                recommends => {
                    'Devel::Leak' => 0,    # t/operation-leak.t
                    'Pod::Checker' => 0,   # t/operations-pod.t
                    'threads'     => 0,    # t/threads.t
                },
            },
        },
        resources => {
            repository => {
                type => 'git',
                url  => 'https://github.com/bambr/perlvips.git',
                web  => 'https://github.com/bambr/perlvips',
            },
            bugtracker => { web => 'https://github.com/bambr/perlvips/issues' },
        },
        x_libvips_min_version => $MIN_VIPS,
    },
    clean => { FILES => 'operations_pod_to_blib' },
);

# lib/Vips/Operations.pod is a snapshot made from the libvips used to
# prepare the release. After the XS modules are built, generate it again
# into blib from the libvips we build against, so the installed reference
# (perldoc and man page) describes the user's libvips. If that fails, the
# snapshot stays and the build goes on.
sub MY::postamble {
    my @so = map { "\$(INST_ARCHLIB)/auto/$_.\$(DLEXT)" }
        qw(Vips/Vips Vips/Image/Image Vips/Operation/Operation Vips/Source/Source Vips/Target/Target);
    return <<"MAKE";
pure_all :: operations_pod_to_blib

operations_pod_to_blib : pm_to_blib @so tools/gen-operations-pod.pl
\t\$(NOECHO) \$(ECHO) "Generating Vips::Operations from the libvips being built against"
\t\$(NOECHO) ( \$(FULLPERLRUN) -I\$(INST_ARCHLIB) -I\$(INST_LIB) tools/gen-operations-pod.pl > \$(INST_LIB)/Vips/Operations.pod.tmp \\
\t    && \$(MV) \$(INST_LIB)/Vips/Operations.pod.tmp \$(INST_LIB)/Vips/Operations.pod ) \\
\t  || ( \$(ECHO) "Warning: could not generate Vips::Operations, installing the shipped copy"; \\
\t       \$(RM_F) \$(INST_LIB)/Vips/Operations.pod.tmp )
\t\$(NOECHO) \$(TOUCH) operations_pod_to_blib
MAKE
}

# The man page of Vips::Operations is made from the generated copy in blib.
sub MY::manifypods {
    package MY;    # SUPER:: is resolved by the package the code is compiled in
    my $make = shift->SUPER::manifypods(@_);
    $make =~ s{\blib/Vips/Operations\.pod\b}{\$(INST_LIB)/Vips/Operations.pod}g;
    $make =~ s{^manifypods : pure_all}{manifypods : pure_all operations_pod_to_blib}m;
    return $make;
}
