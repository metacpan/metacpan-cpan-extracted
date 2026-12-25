use strict;
use warnings;
use ExtUtils::MakeMaker 6.64;
WriteMakefile(
    NAME => 'CPAN::Discovery', VERSION_FROM => 'lib/CPAN/Discovery.pm',
    ABSTRACT_FROM => 'lib/CPAN/Discovery.pm',
    AUTHOR => 'Shingo Kawamura <SHINGO@cpan.org>',
    LICENSE => 'perl', MIN_PERL_VERSION => '5.014',
    EXE_FILES => ['bin/cpan-discovery'],
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
    PREREQ_PM => { 'JSON::PP' => 0, 'Getopt::Long' => 0 },
    TEST_REQUIRES => { 'Test::More' => 0 },
    META_MERGE => { 'meta-spec' => {version => 2}, resources => {
        homepage => 'https://cpan-rescue.com/discovery/',
        repository => {type=>'git',url=>'https://github.com/kawamurashingo/cpan-discovery.git',
                       web=>'https://github.com/kawamurashingo/cpan-discovery'},
        bugtracker => {web=>'https://github.com/kawamurashingo/cpan-discovery/issues'}
    }},
);
