use ExtUtils::MakeMaker;

# See lib/ExtUtils/MakeMaker.pm for details of how to influence
# the contents of the Makefile that is written.
WriteMakefile(
    'NAME'             => 'Date::DayOfWeek',
    'VERSION_FROM'     => 'lib/Date/DayOfWeek.pm',    # finds $VERSION
    'ABSTRACT_FROM'    => 'lib/Date/DayOfWeek.pm',
    'AUTHOR'           => 'Rich Bowen <rbowen@rcbowen.com>',
    'LICENSE'          => 'apache_2_0',
    'MIN_PERL_VERSION' => '5.014',
    'EXE_FILES'        => ['bin/dayofweek'],
    'test'             => { TESTS => 't/*.t t/lore/*.t' },
    'PREREQ_PM'        => {
        'Carp'         => 0,
        'Exporter'     => 0,
        'Scalar::Util' => 0,
        'Getopt::Long' => 0,
        'File::Spec'   => 0,
        'JSON::PP'     => 0,
        'Storable'     => 0,
        'Pod::Usage'   => 0,
    },
    'TEST_REQUIRES' => {
        'File::Spec' => 0,
        'File::Temp' => 0,
        'Test::More' => '0.88',
        'Time::Local' => 0,
    },
    'META_MERGE' => {
        'meta-spec' => { version => 2 },
        'resources' => {
            'repository' => {
                'type' => 'git',
                'url'  => 'https://github.com/rbowen/date-dayofweek.git',
                'web'  => 'https://github.com/rbowen/date-dayofweek',
            },
            'bugtracker' => {
                'web' => 'https://github.com/rbowen/date-dayofweek/issues',
            },
        },
    },
);
