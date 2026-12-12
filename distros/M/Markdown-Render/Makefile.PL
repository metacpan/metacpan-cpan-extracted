use strict;
use warnings;

use ExtUtils::MakeMaker;
use File::ShareDir::Install;

$File::ShareDir::Install::INCLUDE_DOTFILES = 1;

if ( -d 'share' ) {
  install_share 'share';
}

WriteMakefile(
  NAME             => 'Markdown::Render',
  MIN_PERL_VERSION => '5.010',
  AUTHOR           => 'Rob Lauer <rclauer@gmail.com>',
  VERSION_FROM     => 'lib/Markdown/Render.pm',
  ABSTRACT         => 'Markdown::Render',
  LICENSE          => 'perl',
  PL_FILES         =>     {}
,
  EXE_FILES        =>     [
      'bin/md-utils.pl',
      'bin/markdown-render'
    ]
,
  MAN1PODS         =>     {}
,
  PREREQ_PM        => {
      'CLI::Simple' => '2.1.1',
      'Class::Accessor::Fast' => '0.51',
      'Config::Tiny' => '2.30',
      'Date::Format' => '2.24',
      'HTTP::Tiny' => '0.088',
      'IO::Interactive' => '1.027',
      'IO::Scalar' => '2.113',
      'IO::Socket' => '0',
      'JSON' => '4.10',
      'Net::SSLeay' => '0',
      'Readonly' => '2.05'
    },
  BUILD_REQUIRES   => {
      'ExtUtils::MakeMaker' => '6.64',
      'File::ShareDir::Install' => 0
    },
  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker'     => '6.64',
    'File::ShareDir::Install' => 0,
    },
  TEST_REQUIRES => {},
  META_MERGE =>    {
      'meta-spec'=>{
                       'version'=>2
                     },
      'prereqs'=>{
                     'runtime'=>{
                                    'suggests'=>{
                                                    'Pod::Markdown'=>'3.400',
                                                    'Text::Markdown::Discount'=>'0.18'
                                                  }
                                  }
                   },
      'provides'=>{
                      'HTML::Entities::Lite'=>{
                                                  'file'=>'lib/HTML/Entities/Lite.pm',
                                                  'version'=>'2.1.2'
                                                },
                      'Markdown::Render'=>{
                                              'file'=>'lib/Markdown/Render.pm',
                                              'version'=>'2.1.2'
                                            },
                      'Markdown::Render::CLI'=>{
                                                   'file'=>'lib/Markdown/Render/CLI.pm',
                                                   'version'=>'2.1.2'
                                                 }
                    },
      'resources'=>{
                       'bugtracker'=>{
                                         'mailto'=>'rclauer@gmail.com',
                                         'web'=>'https://github.com/rlauer6/Markdown-Render/issues'
                                       },
                       'homepage'=>'https://github.com/rlauer6/Markdown-Render',
                       'repository'=>{
                                         'type'=>'git',
                                         'url'=>'git@github.com:rlauer6/Markdown-Render.git',
                                         'web'=>'https://github.com/rlauer6/Markdown-Render'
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
