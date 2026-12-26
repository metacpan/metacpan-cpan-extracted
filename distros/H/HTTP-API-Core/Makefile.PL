use 5.008008;
use ExtUtils::MakeMaker 6.64;

WriteMakefile(
  NAME             => 'HTTP::API::Core',
  EXE_FILES        => ['bin/http-api-core'],
  VERSION_FROM     => 'lib/HTTP/API/Core.pm',
  ABSTRACT_FROM    => 'lib/HTTP/API/Core.pm',
  AUTHOR           => 'SHINGO <shingo@cpan.org>',
  LICENSE          => 'perl_5',
  MIN_PERL_VERSION => '5.008008',
  CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
  TEST_REQUIRES => {
    'Test::More' => '0.98',
    'parent'     => 0,
  },
  PREREQ_PM => {
    'HTTP::Tiny'    => '0.056',
    'Getopt::Long'  => 0,
    'JSON::PP'      => 0,
    'MIME::Base64'  => 0,
    'Scalar::Util'  => 0,
    'Time::HiRes'   => 0,
    'Time::Local'   => '1.1901',
  },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/kawamurashingo/HTTP-API-Core.git',
        web  => 'https://github.com/kawamurashingo/HTTP-API-Core',
      },
      bugtracker => {
        web => 'https://github.com/kawamurashingo/HTTP-API-Core/issues',
      },
      homepage => 'https://github.com/kawamurashingo/HTTP-API-Core',
    },
  },
);
