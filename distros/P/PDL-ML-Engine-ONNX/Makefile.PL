use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use Alien::libonnxruntime;
use PDL::Core::Dev;

my $cflags  = Alien::libonnxruntime->cflags // '';
my $libs    = Alien::libonnxruntime->libs   // '-lonnxruntime';
my $pdl_inc = PDL::Core::Dev::PDL_INCLUDE();

WriteMakefile(
    NAME               => 'PDL::ML::Engine::ONNX',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Engine/ONNX.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Engine/ONNX.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        'Alien::libonnxruntime' => '0.014',
        'ExtUtils::MakeMaker' => '0',
        'PDL'                 => '2.093',
    },
    TEST_REQUIRES => { 'PDL::ML' => '0.001', 'Test::More' => '0.88' },
    PREREQ_PM     => { 'PDL' => '2.093' },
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

{
    package MY;
    sub postamble {
        return PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
    }
}
