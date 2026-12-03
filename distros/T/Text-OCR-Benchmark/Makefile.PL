use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Text::OCR::Benchmark',
    AUTHOR           => 'Islam Ayoub <info@utilvo.com>',
    VERSION_FROM     => 'lib/Text/OCR/Benchmark.pm',
    ABSTRACT_FROM    => 'lib/Text/OCR/Benchmark.pm',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.014',
    EXE_FILES        => ['bin/ocr-benchmark'],
    PREREQ_PM        => {
        'Carp'         => 0,
        'Getopt::Long' => 0,
        'JSON::PP'     => 0,
    },
    TEST_REQUIRES    => {
        'Test::More'   => '0.98',
        'File::Temp'   => 0,
    },
    META_MERGE       => {
        'meta-spec'   => { version => 2 },
        'x_authority' => 'cpan:UTILVO',
        provides      => {
            'Text::OCR::Benchmark' => {
                file    => 'lib/Text/OCR/Benchmark.pm',
                version => '1.00',
            },
            'Text::OCR::Benchmark::Normalize' => {
                file    => 'lib/Text/OCR/Benchmark/Normalize.pm',
                version => '1.00',
            },
            'Text::OCR::Benchmark::Layout' => {
                file    => 'lib/Text/OCR/Benchmark/Layout.pm',
                version => '1.00',
            },
        },
        resources     => {
            homepage   => 'https://utilvo.com/ocr-tools',
            repository => {
                type => 'git',
                url  => 'https://git.sr.ht/~utilvo/text-ocr-benchmark',
                web  => 'https://git.sr.ht/~utilvo/text-ocr-benchmark',
            },
            bugtracker => {
                web => 'https://git.sr.ht/~utilvo/text-ocr-benchmark',
            },
        },
        keywords => [
            'ocr', 'cer', 'wer', 'levenshtein', 'hocr',
            'arabic', 'unicode', 'benchmark', 'document-analysis',
        ],
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean => { FILES => 'Text-OCR-Benchmark-*' },
);
