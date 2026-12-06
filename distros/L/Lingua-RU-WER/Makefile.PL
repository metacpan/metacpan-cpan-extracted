use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Lingua::RU::WER',
    AUTHOR           => 'Andrey Petrov <APETROV@cpan.org>',
    VERSION_FROM     => 'lib/Lingua/RU/WER.pm',
    ABSTRACT_FROM    => 'lib/Lingua/RU/WER.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.010',
    EXE_FILES        => ['bin/wer-cer-ru'],
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
    PREREQ_PM => {
        'Carp'     => 0,
        'Encode'   => 0,
        'Exporter' => '5.57',
        'JSON::PP' => 0,
        'POSIX'    => 0,
    },
    TEST_REQUIRES => {
        'File::Spec' => 0,
        'File::Temp' => 0,
        'Test::More' => '0.88',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://codeberg.org/apetrov/wer-cer-ru.git',
                web  => 'https://codeberg.org/apetrov/wer-cer-ru',
            },
            bugtracker => { web => 'https://codeberg.org/apetrov/wer-cer-ru/issues' },
        },
    },
);
