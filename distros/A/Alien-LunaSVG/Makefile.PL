use strict;
use warnings;
use ExtUtils::MakeMaker;
use Alien::Build::MM 2.84;

my $abmm = Alien::Build::MM->new;

WriteMakefile($abmm->mm_args(
    NAME             => 'Alien::LunaSVG',
    DISTNAME         => 'Alien-LunaSVG',
    VERSION_FROM     => 'lib/Alien/LunaSVG.pm',
    ABSTRACT         => 'Find or build the LunaSVG native library',
    AUTHOR           => 'Joshua S. Day',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '7.12',
        'Alien::Build::MM'   => '2.84',
    },
    PREREQ_PM => {
        'Alien::Base'     => '2.84',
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
                url  => 'https://github.com/haxmeister/perl-Alien-LunaSVG.git',
                web  => 'https://github.com/haxmeister/perl-Alien-LunaSVG',
            },
            bugtracker => { web => 'https://github.com/haxmeister/perl-Alien-LunaSVG/issues' },
        },
    },
));

sub MY::postamble { $abmm->mm_postamble(@_) }
