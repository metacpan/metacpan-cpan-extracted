use strict;
use warnings;

use ExtUtils::MakeMaker;
use File::ShareDir::Install;

$File::ShareDir::Install::INCLUDE_DOTFILES = 1;

if ( -d 'share' ) {
  install_share 'share';
}

WriteMakefile(
  NAME             => 'App::FargateStack',
  MIN_PERL_VERSION => '5.016',
  AUTHOR           => 'Rob Lauer <rclauer@gmail.com>',
  VERSION_FROM     => 'lib/App/FargateStack.pm',
  ABSTRACT         => 'App::FargateStack',
  LICENSE          => 'perl',
  PL_FILES         =>     {}
,
  EXE_FILES        =>     [
      'bin/app-fargatestack-checker-docker',
      'bin/app-fargatestack',
      'bin/app-fargatestack-docker'
    ]
,
  MAN1PODS         =>     {}
,
  PREREQ_PM        => {
      'Amazon::API' => '2.8.3',
      'Amazon::API::ACM' => '1.43.103',
      'Amazon::API::ApplicationAutoScaling' => '1.43.103',
      'Amazon::API::CloudTrail' => '1.43.103',
      'Amazon::API::CloudWatchLogs' => '1.43.103',
      'Amazon::API::EC2' => '1.43.103',
      'Amazon::API::ECR' => '0',
      'Amazon::API::ECS' => '0',
      'Amazon::API::EFS' => '1.43.103',
      'Amazon::API::ELBv2' => '1.43.103',
      'Amazon::API::EventBridge' => '1.43.103',
      'Amazon::API::IAM' => '1.43.103',
      'Amazon::API::Route53' => '1.43.103',
      'Amazon::API::SQS' => '1.43.103',
      'Amazon::API::STS' => '1.43.90',
      'Amazon::API::SecretsManager' => '1.43.103',
      'Amazon::API::WAFV2' => '1.43.103',
      'Amazon::Credentials' => '2.0.1',
      'Amazon::S3::Lite' => '1.3.4',
      'CLI::Simple' => '2.1.0',
      'Class::Accessor::Fast' => '0.51',
      'Data::Compare' => '0',
      'Date::Parse' => '2.33',
      'JSON' => '4.10',
      'Log::Log4perl' => '1.57',
      'Readonly' => '2.05',
      'Role::Tiny' => '2.002004',
      'Sub::Util' => '1.70',
      'Text::ASCIITable::EasyTable' => '1.006',
      'Text::Diff' => '0',
      'URI::Escape' => '0',
      'YAML' => '1.31'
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
      'Class::Accessor::Fast' => '0.51',
      'JSON' => '4.12',
      'Role::Tiny::With' => '2.002005',
      'URI::Escape' => '5.40',
      'YAML' => '1.31'
    },
  META_MERGE =>    {
      'meta-spec'=>{
                       'version'=>2
                     },
      'prereqs'=>{
                     'runtime'=>{
                                    'suggests'=>{
                                                    'IO::Pager'=>'2.10'
                                                  }
                                  }
                   },
      'provides'=>{
                      'App::ACM'=>{
                                      'file'=>'lib/App/ACM.pm',
                                      'version'=>'undef'
                                    },
                      'App::AWS'=>{
                                      'file'=>'lib/App/AWS.pm',
                                      'version'=>'undef'
                                    },
                      'App::AWS::Native'=>{
                                              'file'=>'lib/App/AWS/Native.pm',
                                              'version'=>'undef'
                                            },
                      'App::ApplicationAutoscaling'=>{
                                                         'file'=>'lib/App/ApplicationAutoscaling.pm',
                                                         'version'=>'undef'
                                                       },
                      'App::BenchmarkRole'=>{
                                                'file'=>'lib/App/BenchmarkRole.pm',
                                                'version'=>'undef'
                                              },
                      'App::CloudTrail'=>{
                                             'file'=>'lib/App/CloudTrail.pm',
                                             'version'=>'undef'
                                           },
                      'App::Command'=>{
                                          'file'=>'lib/App/Command.pm',
                                          'version'=>'undef'
                                        },
                      'App::EC2'=>{
                                      'file'=>'lib/App/EC2.pm',
                                      'version'=>'undef'
                                    },
                      'App::EC2::VPC'=>{
                                           'file'=>'lib/App/EC2/VPC.pm',
                                           'version'=>'undef'
                                         },
                      'App::ECR'=>{
                                      'file'=>'lib/App/ECR.pm',
                                      'version'=>'undef'
                                    },
                      'App::ECS'=>{
                                      'file'=>'lib/App/ECS.pm',
                                      'version'=>'undef'
                                    },
                      'App::EFS'=>{
                                      'file'=>'lib/App/EFS.pm',
                                      'version'=>'undef'
                                    },
                      'App::ElbV2'=>{
                                        'file'=>'lib/App/ElbV2.pm',
                                        'version'=>'undef'
                                      },
                      'App::Events'=>{
                                         'file'=>'lib/App/Events.pm',
                                         'version'=>'undef'
                                       },
                      'App::FargateStack'=>{
                                               'file'=>'lib/App/FargateStack.pm',
                                               'version'=>'1.1.2'
                                             },
                      'App::FargateStack::Autoscaling'=>{
                                                            'file'=>'lib/App/FargateStack/Autoscaling.pm',
                                                            'version'=>'undef'
                                                          },
                      'App::FargateStack::AutoscalingConfig'=>{
                                                                  'file'=>'lib/App/FargateStack/AutoscalingConfig.pm',
                                                                  'version'=>'undef'
                                                                },
                      'App::FargateStack::Builder'=>{
                                                        'file'=>'lib/App/FargateStack/Builder.pm',
                                                        'version'=>'undef'
                                                      },
                      'App::FargateStack::Builder::Autoscaling'=>{
                                                                     'file'=>'lib/App/FargateStack/Builder/Autoscaling.pm',
                                                                     'version'=>'undef'
                                                                   },
                      'App::FargateStack::Builder::Certificate'=>{
                                                                     'file'=>'lib/App/FargateStack/Builder/Certificate.pm',
                                                                     'version'=>'undef'
                                                                   },
                      'App::FargateStack::Builder::Cluster'=>{
                                                                 'file'=>'lib/App/FargateStack/Builder/Cluster.pm',
                                                                 'version'=>'undef'
                                                               },
                      'App::FargateStack::Builder::EFS'=>{
                                                             'file'=>'lib/App/FargateStack/Builder/EFS.pm',
                                                             'version'=>'undef'
                                                           },
                      'App::FargateStack::Builder::Events'=>{
                                                                'file'=>'lib/App/FargateStack/Builder/Events.pm',
                                                                'version'=>'undef'
                                                              },
                      'App::FargateStack::Builder::HTTPService'=>{
                                                                     'file'=>'lib/App/FargateStack/Builder/HTTPService.pm',
                                                                     'version'=>'undef'
                                                                   },
                      'App::FargateStack::Builder::IAM'=>{
                                                             'file'=>'lib/App/FargateStack/Builder/IAM.pm',
                                                             'version'=>'undef'
                                                           },
                      'App::FargateStack::Builder::LogGroup'=>{
                                                                  'file'=>'lib/App/FargateStack/Builder/LogGroup.pm',
                                                                  'version'=>'undef'
                                                                },
                      'App::FargateStack::Builder::S3Bucket'=>{
                                                                  'file'=>'lib/App/FargateStack/Builder/S3Bucket.pm',
                                                                  'version'=>'undef'
                                                                },
                      'App::FargateStack::Builder::SQSQueue'=>{
                                                                  'file'=>'lib/App/FargateStack/Builder/SQSQueue.pm',
                                                                  'version'=>'undef'
                                                                },
                      'App::FargateStack::Builder::Secrets'=>{
                                                                 'file'=>'lib/App/FargateStack/Builder/Secrets.pm',
                                                                 'version'=>'undef'
                                                               },
                      'App::FargateStack::Builder::SecurityGroup'=>{
                                                                       'file'=>'lib/App/FargateStack/Builder/SecurityGroup.pm',
                                                                       'version'=>'undef'
                                                                     },
                      'App::FargateStack::Builder::Service'=>{
                                                                 'file'=>'lib/App/FargateStack/Builder/Service.pm',
                                                                 'version'=>'undef'
                                                               },
                      'App::FargateStack::Builder::TaskDefinition'=>{
                                                                        'file'=>'lib/App/FargateStack/Builder/TaskDefinition.pm',
                                                                        'version'=>'undef'
                                                                      },
                      'App::FargateStack::Builder::Utils'=>{
                                                               'file'=>'lib/App/FargateStack/Builder/Utils.pm',
                                                               'version'=>'undef'
                                                             },
                      'App::FargateStack::Builder::WafV2'=>{
                                                               'file'=>'lib/App/FargateStack/Builder/WafV2.pm',
                                                               'version'=>'undef'
                                                             },
                      'App::FargateStack::Checker'=>{
                                                        'file'=>'lib/App/FargateStack/Checker.pm',
                                                        'version'=>'undef'
                                                      },
                      'App::FargateStack::CloudTrail'=>{
                                                           'file'=>'lib/App/FargateStack/CloudTrail.pm',
                                                           'version'=>'undef'
                                                         },
                      'App::FargateStack::Constants'=>{
                                                          'file'=>'lib/App/FargateStack/Constants.pm',
                                                          'version'=>'undef'
                                                        },
                      'App::FargateStack::CreateStack'=>{
                                                            'file'=>'lib/App/FargateStack/CreateStack.pm',
                                                            'version'=>'undef'
                                                          },
                      'App::FargateStack::Image'=>{
                                                      'file'=>'lib/App/FargateStack/Image.pm',
                                                      'version'=>'undef'
                                                    },
                      'App::FargateStack::Init'=>{
                                                     'file'=>'lib/App/FargateStack/Init.pm',
                                                     'version'=>'1.1.2'
                                                   },
                      'App::FargateStack::Logs'=>{
                                                     'file'=>'lib/App/FargateStack/Logs.pm',
                                                     'version'=>'undef'
                                                   },
                      'App::FargateStack::Ownership'=>{
                                                          'file'=>'lib/App/FargateStack/Ownership.pm',
                                                          'version'=>'undef'
                                                        },
                      'App::FargateStack::Pod'=>{
                                                    'file'=>'lib/App/FargateStack/Pod.pm',
                                                    'version'=>'undef'
                                                  },
                      'App::FargateStack::Route53'=>{
                                                        'file'=>'lib/App/FargateStack/Route53.pm',
                                                        'version'=>'undef'
                                                      },
                      'App::IAM'=>{
                                      'file'=>'lib/App/IAM.pm',
                                      'version'=>'undef'
                                    },
                      'App::Logs'=>{
                                       'file'=>'lib/App/Logs.pm',
                                       'version'=>'undef'
                                     },
                      'App::Route53'=>{
                                          'file'=>'lib/App/Route53.pm',
                                          'version'=>'undef'
                                        },
                      'App::S3Api'=>{
                                        'file'=>'lib/App/S3Api.pm',
                                        'version'=>'undef'
                                      },
                      'App::SQS'=>{
                                      'file'=>'lib/App/SQS.pm',
                                      'version'=>'undef'
                                    },
                      'App::STS'=>{
                                      'file'=>'lib/App/STS.pm',
                                      'version'=>'undef'
                                    },
                      'App::SecretsManager'=>{
                                                 'file'=>'lib/App/SecretsManager.pm',
                                                 'version'=>'undef'
                                               },
                      'App::WafV2'=>{
                                        'file'=>'lib/App/WafV2.pm',
                                        'version'=>'undef'
                                      }
                    },
      'resources'=>{
                       'bugtracker'=>{
                                         'mailto'=>'rclauer@gmail.com',
                                         'web'=>'https://github.com/rlauer6/App-FargateStack/issues'
                                       },
                       'homepage'=>'https://github.com/rlauer6/App-FargateStack',
                       'repository'=>{
                                         'type'=>'git',
                                         'url'=>'git@github.com:rlauer6/App-FargateStack.git',
                                         'web'=>'https://github.com/rlauer6/App-FargateStack'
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
