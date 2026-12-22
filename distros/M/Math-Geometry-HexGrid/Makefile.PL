use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
    NAME               => 'Math::Geometry::HexGrid',
    VERSION_FROM       => 'lib/Math/Geometry/HexGrid.pm',
    ABSTRACT_FROM      => 'lib/Math/Geometry/HexGrid.pm',
    AUTHOR             => 'Steffen Mueller <cpan@steffen-mueller.net>',
    LICENSE            => 'mit',
    MIN_PERL_VERSION   => '5.014',
    OBJECT             => '$(O_FILES)',
    INC                => '-I.',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => 0,
    },
    PREREQ_PM          => {
        'XSLoader' => 0,
        'Carp'     => 0,
        'Exporter' => 0,
        'overload' => 0,
    },
    TEST_REQUIRES      => {
        'Test::More'     => '0.98',
        'JSON::PP'       => 0,
        'FindBin'        => 0,
        'File::Spec'     => 0,
        'File::Basename' => 0,
    },
    META_MERGE         => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/tsee/p5-Math-Geometry-HexGrid.git',
                web  => 'https://github.com/tsee/p5-Math-Geometry-HexGrid',
            },
            bugtracker => {
                web => 'https://github.com/tsee/p5-Math-Geometry-HexGrid/issues',
            },
        },
    },
);

unless ( eval { ExtUtils::MakeMaker->VERSION('6.64') } ) {
    my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$test_requires} = values %$test_requires;
}
unless ( eval { ExtUtils::MakeMaker->VERSION('6.52') } ) {
    delete $WriteMakefileArgs{CONFIGURE_REQUIRES};
}
delete $WriteMakefileArgs{MIN_PERL_VERSION} unless eval { ExtUtils::MakeMaker->VERSION('6.48') };
delete $WriteMakefileArgs{META_MERGE}       unless eval { ExtUtils::MakeMaker->VERSION('6.46') };
delete $WriteMakefileArgs{LICENSE}          unless eval { ExtUtils::MakeMaker->VERSION('6.31') };

WriteMakefile(%WriteMakefileArgs);
