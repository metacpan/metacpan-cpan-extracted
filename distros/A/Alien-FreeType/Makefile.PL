use strict;
use warnings;
use ExtUtils::MakeMaker;
use Alien::Build::MM 2.84;

my $abmm = Alien::Build::MM->new;

WriteMakefile($abmm->mm_args(
    NAME             => 'Alien::FreeType',
    DISTNAME         => 'Alien-FreeType',
    VERSION_FROM     => 'lib/Alien/FreeType.pm',
    ABSTRACT         => 'Find or build the FreeType font rendering library',
    AUTHOR           => 'Joshua S. Day',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '7.12',
        'Alien::Build::MM'   => '2.84',
    },
    PREREQ_PM => { 'Alien::Base' => '2.84' },
    TEST_REQUIRES => {
        'Test::Alien'      => '2.84',
        'Test2::V0'       => 0,
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => {
                type => 'git',
                url  => 'https://github.com/haxmeister/perl-Alien-FreeType.git',
                web  => 'https://github.com/haxmeister/perl-Alien-FreeType',
            },
            bugtracker => { web => 'https://github.com/haxmeister/perl-Alien-FreeType/issues' },
        },
    },
));

sub MY::postamble { $abmm->mm_postamble(@_) }
