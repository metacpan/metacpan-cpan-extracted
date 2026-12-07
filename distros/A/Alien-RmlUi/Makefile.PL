use strict;
use warnings;
use ExtUtils::MakeMaker;
use Alien::Build::MM 2.84;

my $abmm = Alien::Build::MM->new;

WriteMakefile($abmm->mm_args(
    NAME             => 'Alien::RmlUi',
    DISTNAME         => 'Alien-RmlUi',
    VERSION_FROM     => 'lib/Alien/RmlUi.pm',
    ABSTRACT         => 'Find or build the RmlUi C++ user interface library',
    AUTHOR           => 'Joshua S. Day',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '7.12',
        'Alien::Build::MM'   => '2.84',
        'ExtUtils::CBuilder' => '0.280236',
        'ExtUtils::CppGuess' => '0.26',
        'Text::Patch'        => '1.8',
    },
    PREREQ_PM => {
        'Alien::Base'     => '2.84',
        'Alien::FreeType' => '0.01',
        'Alien::LunaSVG'  => '0.02',
    },
    TEST_REQUIRES => {
        'Test::Alien::CPP' => '1.04',
        'Test2::V0'       => 0,
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => {
                type => 'git',
                url  => 'https://github.com/haxmeister/perl-Alien-RmlUi.git',
                web  => 'https://github.com/haxmeister/perl-Alien-RmlUi',
            },
            bugtracker => { web => 'https://github.com/haxmeister/perl-Alien-RmlUi/issues' },
        },
    },
));

sub MY::postamble { $abmm->mm_postamble(@_) }
