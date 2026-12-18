use ExtUtils::MakeMaker;

# See lib/ExtUtils/MakeMaker.pm for details of how to influence
# the contents of the Makefile that is written.
WriteMakefile(
  'NAME'      => 'Date::Discordian',
  'PREREQ_PM' => {
      'Carp'        => 0,
      'Exporter'    => 0,
      'overload'    => 0,
      'Scalar::Util' => 0,
      'Test::More'  => 0,
      'Time::Local' => 0,
  },
  'VERSION_FROM' => 'lib/Date/Discordian.pm',    # finds $VERSION
  'LICENSE'      => 'apache_2_0',
  'EXE_FILES'    => ['bin/pddate'],
  'META_MERGE'   => {
      'meta-spec' => { version => 2 },
      'resources' => {
          'repository' => {
              'type' => 'git',
              'url'  => 'https://github.com/rbowen/date-discordian.git',
              'web'  => 'https://github.com/rbowen/date-discordian',
          },
          'bugtracker' => {
              'web' => 'https://github.com/rbowen/date-discordian/issues',
          },
      },
  },
);
