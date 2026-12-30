use strict;
use warnings;
use Config;
use ExtUtils::MakeMaker;

# dlopen is in libc on *BSD/macOS, needs -ldl on Linux
my $dl_lib = '';
if ($^O !~ /^(?:openbsd|freebsd|netbsd|darwin|dragonfly|MSWin32)$/) {
    $dl_lib = '-ldl';
}

my $module  = 'lib/Math/SegmentedEnvelope.pm';
my $version = MM->parse_version($module);

my %test_requires = ('Test::More' => '0.96');
my $has_test_requires = eval { ExtUtils::MakeMaker->VERSION(6.64); 1 };

WriteMakefile(
    NAME             => 'Math::SegmentedEnvelope',
    VERSION_FROM     => $module,
    ABSTRACT_FROM    => $module,
    AUTHOR           => 'Yegor Korablev <egor@cpan.org>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.010',
    PREREQ_PM        => $has_test_requires ? {} : \%test_requires,
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
    },
    $has_test_requires ? (TEST_REQUIRES => \%test_requires) : (),
    XS               => { 'SegmentedEnvelope.xs' => 'SegmentedEnvelope.c' },
    OBJECT           => 'SegmentedEnvelope$(OBJ_EXT) tinyexpr$(OBJ_EXT) morpher_jit$(OBJ_EXT)',
    LIBS             => [$^O eq 'MSWin32' ? '' : "-lm $dl_lib"],
    DEFINE           => $Config{useithreads} ? '-DMORPHER_JIT_THREADS' : '',
    INC              => '-I.',
    clean            => { FILES => 'Math-SegmentedEnvelope-* SegmentedEnvelope.c' },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => {
                type => 'git',
                url  => 'https://github.com/vividsnow/Math-SegmentedEnvelope.git',
                web  => 'https://github.com/vividsnow/Math-SegmentedEnvelope',
            },
            bugtracker => {
                web => 'https://github.com/vividsnow/Math-SegmentedEnvelope/issues',
            },
        },
        no_index => {
            directory => [ 'bench', 'eg', 'examples', 't' ],
            file      => [ 'bench/PurePerl.pm' ],
        },
        provides => {
            'Math::SegmentedEnvelope' => {
                file    => $module,
                version => $version,
            },
            'Math::SegmentedEnvelope::Static' => {
                file    => $module,
                version => $version,
            },
            'Math::SegmentedEnvelope::Bundle' => {
                file    => $module,
                version => $version,
            },
        },
    },
);
