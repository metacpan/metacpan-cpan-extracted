use 5.008003;
use strict;
use warnings;
use lib 'lib';
use ExtUtils::Configure;

WriteMakefile(
    NAME             => 'ExtUtils::Configure',
    AUTHOR           => 'LNATION <email@lnation.org>',
    VERSION_FROM     => 'lib/ExtUtils/Configure.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.008003',
    TEST_REQUIRES    => {
        'Test::More' => '0.88',
    },
    macro => { TARFLAGS   => "--format=ustar -c -v -f" },
    PREREQ_PM => {
        'Config'              => '0',
        'Cwd'                 => '0',
        'Exporter'            => '0',
        'ExtUtils::MakeMaker' => '0',
        'File::Basename'      => '0',
        'File::Find'          => '0',
        'File::Spec'          => '0',
        'File::Temp'          => '0',
    },
);
