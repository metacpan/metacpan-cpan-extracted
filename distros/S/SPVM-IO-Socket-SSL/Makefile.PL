use 5.008_007;
use ExtUtils::MakeMaker;
use strict;
use warnings;
use Config;
use Getopt::Long 'GetOptions';

GetOptions(
  'meta' => \my $meta,
  'no-build-spvm-modules' => \my $no_build_spvm_modules,
);

if ($meta) {
  $no_build_spvm_modules = 1;
}

unless ($meta) {
  # Do something such as environment check.
}

my %configure_and_runtime_requires = ('SPVM' => '0.990102');
WriteMakefile(
  NAME => 'SPVM::IO::Socket::SSL',
  VERSION_FROM => 'lib/SPVM/IO/Socket/SSL.pm',
  LICENSE => 'mit',
  ($] >= 5.005 ?
    (ABSTRACT_FROM => 'lib/SPVM/IO/Socket/SSL.pm',
     AUTHOR => 'Yuki Kimoto<kimoto.yuki@gmail.com>') : ()),
  test => {TESTS => 't/*.t t/*/*.t t/*/*/*.t'},
  clean => {FILES => ['.spvm_build', 't/.spvm_build']},
  META_MERGE => {
    'meta-spec' => {
      version => 2,
      # release_status => 'stable', # stable, testing, or unstable
    },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/yuki-kimoto/SPVM-IO-Socket-SSL.git',
        web  => 'https://github.com/yuki-kimoto/SPVM-IO-Socket-SSL',
      },
    },
    no_index => {
      directory => [],
    }
  },
  NORECURS => 1,
  CONFIGURE_REQUIRES => {
    %configure_and_runtime_requires,
  },
  PREREQ_PM         => {
    %configure_and_runtime_requires,
    'SPVM::IO' => '0.268',
    'SPVM::Net::SSLeay' => '0.047',
    'SPVM::Sys' => '0.584',
    'SPVM::Regex' => '0.262',
    'SPVM::Go' => '0.087',
    'SPVM::IO::Socket' => '0.270',
    
    # Test only
    'SPVM::Mozilla::CA' => '0.002',
    'SPVM::FindBin' => '0.031',
    'SPVM::File::Temp' => '0.022',
  },
);

sub MY::postamble {

  my $make_rule = '';
  
  unless ($no_build_spvm_modules) {
    require SPVM::Builder::Util::API;
    
    local @INC = ('lib', @INC);
    
    
    
  }
  
  return $make_rule;
}

1;
