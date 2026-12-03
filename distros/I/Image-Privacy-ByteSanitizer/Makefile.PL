use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Image::Privacy::ByteSanitizer',
    AUTHOR           => 'Islam Ayoub <info@utilvo.com>',
    VERSION_FROM     => 'lib/Image/Privacy/ByteSanitizer.pm',
    ABSTRACT_FROM    => 'lib/Image/Privacy/ByteSanitizer.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.014',
    EXE_FILES        => ['bin/image-privacy-sanitize'],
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
            'Image::Privacy::ByteSanitizer' => { file => 'lib/Image/Privacy/ByteSanitizer.pm', version => '1.00' },
        },
        resources     => {
            homepage   => 'https://utilvo.com/image-tools',
            repository => {
                type => 'git',
                url  => 'https://git.sr.ht/~utilvo/image-privacy-sanitizer',
                web  => 'https://git.sr.ht/~utilvo/image-privacy-sanitizer',
            },
            bugtracker => { web => 'https://git.sr.ht/~utilvo/image-privacy-sanitizer' },
        },
    },
);
