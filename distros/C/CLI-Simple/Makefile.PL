use strict;
use warnings;

use ExtUtils::MakeMaker;
use File::ShareDir::Install;

$File::ShareDir::Install::INCLUDE_DOTFILES = 1;

if ( -d 'share' ) {
  install_share 'share';
}

WriteMakefile(
  NAME             => 'CLI::Simple',
  MIN_PERL_VERSION => '5.010',
  AUTHOR           => 'Rob Lauer <rclauer@gmail.com>',
  VERSION_FROM     => 'lib/CLI/Simple.pm',
  ABSTRACT         => 'Simple command line script accelerator',
  LICENSE          => 'perl',
  PL_FILES         =>     {}
,
  EXE_FILES        =>     [
      'bin/create-modulino',
      'bin/cli-simple'
    ]
,
  MAN1PODS         =>     {}
,
  PREREQ_PM        => {
      'Class::Accessor::Fast' => '0.51',
      'File::ShareDir' => '1.118',
      'File::Which' => '1.27',
      'IO::Interactive' => '1.027',
      'JSON' => '4.10',
      'List::Util' => '1.33',
      'Readonly' => '2.05',
      'Role::Tiny' => '2.002005',
      'YAML::Tiny' => '1.76'
    },
  BUILD_REQUIRES   => {
      'ExtUtils::MakeMaker' => '6.64',
      'File::ShareDir::Install' => 0
    },
  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker'     => '6.64',
    'File::ShareDir::Install' => 0,
    },
  TEST_REQUIRES => {
      'File::Which' => '1.27',
      'Role::Tiny' => '2.002005',
      'Test::Exit' => '0.11',
      'Test::Output' => '1.036',
      'YAML::Tiny' => '1.76'
    },
  META_MERGE =>    {
      'meta-spec'=>{
                       'version'=>2
                     },
      'prereqs'=>{
                     'runtime'=>{
                                    'suggests'=>{
                                                    'IO::Pager'=>'2.10',
                                                    'Log::Log4perl'=>'1.58',
                                                    'Perl::Tidy'=>'20260204'
                                                  }
                                  }
                   },
      'provides'=>{
                      'CLI::Simple'=>{
                                         'file'=>'lib/CLI/Simple.pm',
                                         'version'=>'2.8.0'
                                       },
                      'CLI::Simple::Completion'=>{
                                                     'file'=>'lib/CLI/Simple/Completion.pm',
                                                     'version'=>'2.8.0'
                                                   },
                      'CLI::Simple::Constants'=>{
                                                    'file'=>'lib/CLI/Simple/Constants.pm',
                                                    'version'=>'2.8.0'
                                                  },
                      'CLI::Simple::DumpSpec'=>{
                                                   'file'=>'lib/CLI/Simple/DumpSpec.pm',
                                                   'version'=>'2.8.0'
                                                 },
                      'CLI::Simple::Helpers'=>{
                                                  'file'=>'lib/CLI/Simple/Helpers.pm',
                                                  'version'=>'2.8.0'
                                                },
                      'CLI::Simple::Migrate'=>{
                                                  'file'=>'lib/CLI/Simple/Migrate.pm',
                                                  'version'=>'2.8.0'
                                                },
                      'CLI::Simple::Modulino'=>{
                                                   'file'=>'lib/CLI/Simple/Modulino.pm',
                                                   'version'=>'2.8.0'
                                                 },
                      'CLI::Simple::Options'=>{
                                                  'file'=>'lib/CLI/Simple/Options.pm',
                                                  'version'=>'2.8.0'
                                                },
                      'CLI::Simple::Scaffold'=>{
                                                   'file'=>'lib/CLI/Simple/Scaffold.pm',
                                                   'version'=>'2.8.0'
                                                 },
                      'CLI::Simple::Shell'=>{
                                                'file'=>'lib/CLI/Simple/Shell.pm',
                                                'version'=>'2.8.0'
                                              },
                      'CLI::Simple::TempDir'=>{
                                                  'file'=>'lib/CLI/Simple/TempDir.pm',
                                                  'version'=>'2.8.0'
                                                },
                      'CLI::Simple::TempFile'=>{
                                                   'file'=>'lib/CLI/Simple/TempFile.pm',
                                                   'version'=>'2.8.0'
                                                 },
                      'CLI::Simple::Utils'=>{
                                                'file'=>'lib/CLI/Simple/Utils.pm',
                                                'version'=>'2.8.0'
                                              }
                    },
      'resources'=>{
                       'bugtracker'=>{
                                         'mailto'=>'rlauer6@comcast.net',
                                         'web'=>'http://github.com/rlauer6/CLI-Simple/issues'
                                       },
                       'homepage'=>'http://github.com/rlauer6/CLI-Simple',
                       'repository'=>{
                                         'type'=>'git',
                                         'url'=>'git://github.com/rlauer6/CLI-Simple.git',
                                         'web'=>'http://github.com/rlauer6/CLI-Simple'
                                       }
                     }
    }

);
package MY;

use File::ShareDir::Install;
use English qw(-no_match_vars);

sub postamble {
  my $self = shift;

  my @ret = File::ShareDir::Install::postamble($self);

  my $postamble = join "\n", @ret;

  if ( -e 'postamble' ) {

    local $RS = undef;

    open my $fh, '<', 'postamble'
      or die "could not open postamble\n";

    $postamble .= <$fh>;

    close $fh;
  }

  return $postamble;
}

1;
