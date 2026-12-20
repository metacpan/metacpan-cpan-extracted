use strict;
use warnings;
use Config;
use ExtUtils::MakeMaker;
use Devel::PPPort;

unless ($^O eq 'linux') { print "OS unsupported: requires Linux\n"; exit 0 }
if ($Config{ivsize} < 8 || $Config{ptrsize} < 8) {
    print "OS unsupported: requires 64-bit\n";
    exit 0;
}
if ($Config{byteorder} !~ /^1234/) { print "OS unsupported: requires little-endian\n"; exit 0 }
Devel::PPPort::WriteFile() unless -f 'ppport.h';

my ($define, $inc) = ('-D_GNU_SOURCE', '-I.');
my $test_hooks = grep { $_ eq 'TB_TEST_HOOKS=1' } @ARGV;
@ARGV = grep { $_ ne 'TB_TEST_HOOKS=1' } @ARGV;
$define .= ' -DTB_TEST_HOOKS' if $test_hooks;

my $min_pdl = '2.100';
if (eval { require PDL; PDL->VERSION($min_pdl); require PDL::Core::Dev; 1 }) {
    $define .= ' -DHAVE_PDL';
    $inc .= ' ' . PDL::Core::Dev::PDL_INCLUDE();
    print "PDL found: building the zero-copy as_pdl_alias C path\n";
} else {
    print "PDL $min_pdl or later is required to build as_pdl_alias support\n";
}

WriteMakefile(
    NAME               => 'Data::TripleBuffer::Shared',
    VERSION_FROM       => 'lib/Data/TripleBuffer/Shared.pm',
    ABSTRACT_FROM      => 'lib/Data/TripleBuffer/Shared.pm',
    AUTHOR             => 'vividsnow',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.022',
    PREREQ_PM          => {},
    TEST_REQUIRES      => { 'Test::More' => 0 },
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => 0, 'Devel::PPPort' => 0 },
    CCFLAGS            => "$Config{ccflags} -std=gnu11 -pthread",
    LDDLFLAGS          => "$Config{lddlflags} -pthread",
    DEFINE             => $define,
    INC                => $inc,
    XS                 => { 'Shared.xs' => 'Shared.c' },
    OBJECT             => 'Shared$(OBJ_EXT)',
    depend             => { 'Shared$(OBJ_EXT)' => 'triplebuffer.h' },
    META_MERGE         => {
        'meta-spec' => { version => 2 },
        dynamic_config => 1,
        prereqs => { runtime => { recommends => { 'PDL' => $min_pdl } } },
        resources => {
            repository => {
                type => 'git',
                url => 'https://github.com/vividsnow/perl5-data-triplebuffer-shared.git',
                web => 'https://github.com/vividsnow/perl5-data-triplebuffer-shared',
            },
            bugtracker => { web => 'https://github.com/vividsnow/perl5-data-triplebuffer-shared/issues' },
        },
    },
    clean => { FILES => '*.bs *.o Shared.c' },
);
