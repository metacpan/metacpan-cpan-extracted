use 5.016;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
    NAME               => 'PDL::ML',
    DISTNAME           => 'PDL-ML',
    AUTHOR             => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM       => 'lib/PDL/ML.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.016',
    EXE_FILES          => ['bin/pdl-ml-profile'],
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM => {
        'Carp'         => '0',
        'Digest::SHA'  => '0',
        'Encode'       => '0',
        'Exporter'     => '0',
        'Fcntl'        => '0',
        'File::Copy'   => '0',
        'File::Path'   => '0',
        'File::Spec'   => '0',
        'File::Temp'   => '0',
        'HTTP::Tiny'   => '0',
        'JSON::PP'     => '0',
        'MIME::Base64' => '0',
        'PDL'          => '2.093',
        'Scalar::Util' => '0',
        'parent'       => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.88',
        'Test::PDL'  => '0',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/PDLPorters/PDL-ML.git',
                web  => 'https://github.com/PDLPorters/PDL-ML',
            },
            bugtracker => {
                web => 'https://github.com/PDLPorters/PDL-ML/issues',
            },
        },
        prereqs => {
            runtime => {
                suggests => {
                    'Google::Auth'                  => '0',
                    'IO::Socket::SSL'               => '0',
                    'Mozilla::CA'                   => '0',
                    'PDL::ML::Engine::ONNX'         => '0.014',
                    'PDL::ML::Engine::LiteRT'       => '0.013',
                    'PDL::ML::Engine::TensorRT'     => '0.013',
                    'PDL::ML::Engine::LibTorch'     => '0.013',
                    'PDL::ML::Hub'                  => '0.013',
                    'PDL::ML::Token::Tokenisers'    => '0.013',
                    'PDL::ML::Token::SentencePiece' => '0.013',
                    'PDL::IO::Safetensors'          => '0.013',
                },
            },
        },
    },
    clean => { FILES => 'PDL-ML-*' },
);

{
    package MY;
    sub postamble {
        return PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
    }
}
