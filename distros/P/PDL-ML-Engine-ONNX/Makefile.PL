use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use Alien::ONNXRuntime;
use PDL::Core::Dev;

my $cflags  = Alien::ONNXRuntime->cflags // '';
my $libs    = Alien::ONNXRuntime->libs   // '-lonnxruntime';
my $pdl_inc = PDL::Core::Dev::PDL_INCLUDE();

WriteMakefile(
    NAME               => 'PDL::ML::Engine::ONNX',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Engine/ONNX.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Engine/ONNX.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        'Alien::ONNXRuntime'  => '0.011',
        'ExtUtils::MakeMaker' => '0',
        'PDL'                 => '2.080',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88' },
    PREREQ_PM     => { 'PDL' => '2.080' },
    INC           => '-I. ' . $pdl_inc . ' ' . $cflags,
    XSMULTI       => 1,
    LIBS          => [ $libs ],
    clean         => { FILES => 'PDL-ML-Engine-ONNX-* *.o ONNX.bs ONNX.c' },
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Engine-ONNX.git', web => 'https://github.com/PDLPorters/PDL-ML-Engine-ONNX' },
            bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Engine-ONNX/issues' },
        },
    },
);
