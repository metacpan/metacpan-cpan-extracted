use v5.20.3;
use ExtUtils::MakeMaker;

use strict;
use warnings;

use Getopt::Long 'GetOptions';

GetOptions(
  'meta' => \my $meta,
  'no-build-spvm-modules' => \my $no_build_spvm_modules,
);

if ($meta) {
  $no_build_spvm_modules = 1;
}

unless ($meta) {
  
}

my %configure_and_runtime_requires = (
  'SPVM' => '0.990102',
);

WriteMakefile(
  NAME              => 'SPVM::IO::Pipe',
  VERSION_FROM      => 'lib/SPVM/IO/Pipe.pm', # finds $VERSION
  LICENSE           => 'mit',
  ($] >= 5.005 ?     ## Add these new keywords supported since 5.005
    (ABSTRACT_FROM  => 'lib/SPVM/IO/Pipe.pm', # retrieve abstract from module
     AUTHOR         => 'Yuki Kimoto<kimoto.yuki@gmail.com>') : ()),
  test => {TESTS => 't/*.t'},
  clean => {FILES => ".spvm_build"},
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/yuki-kimoto/SPVM-IO-Pipe.git',
        web  => 'https://github.com/yuki-kimoto/SPVM-IO-Pipe',
      },
    },
  },
  NORECURS => 1,
  CONFIGURE_REQUIRES => {
    %configure_and_runtime_requires,
  },
  PREREQ_PM         => {
    %configure_and_runtime_requires,
    'SPVM::Sys' => '0.584',
    'SPVM::Math' => '1.013',
    'SPVM::Go' => '0.087',
    'SPVM::Net::DNS::Native' => '0.003',
    'SPVM::IO' => '0.268',
    
    # Test only
    'SPVM::File::Temp' => '0.029',
  },
);

# Add Build shared library make rule
sub MY::postamble {

  my $make_rule = '';
  
  unless ($no_build_spvm_modules) {
    require SPVM::Builder::Util::API;
  }
  
  return $make_rule;
}

1;
