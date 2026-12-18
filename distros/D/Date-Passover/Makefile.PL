use strict;
use warnings;
use ExtUtils::MakeMaker;

# See lib/ExtUtils/MakeMaker.pm for details of how to influence
# the contents of the Makefile that is written.
WriteMakefile(
    NAME         => 'Date::Passover',
    EXE_FILES    => ['bin/passover'],
    VERSION_FROM => 'lib/Date/Passover.pm',    # finds $VERSION
    AUTHOR       => 'Rich Bowen (rbowen@rcbowen.com)',
    ABSTRACT     => 'When is Passover? When is Rosh Hashanah?',
    LICENSE      => 'apache_2_0',
    MIN_PERL_VERSION => '5.006',
    PREREQ_PM    => {
        'Carp'         => 0,
        'Exporter'     => 0,
        'File::Spec'   => 0,
        'Scalar::Util' => 0,
        'Test::More'   => 0,
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/rbowen/date-passover.git',
                web  => 'https://github.com/rbowen/date-passover',
            },
            bugtracker =>
              { web => 'https://github.com/rbowen/date-passover/issues' },
        },
    },
);
