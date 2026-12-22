use 5.006;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME              => 'Perl::APIReference',
    VERSION_FROM      => 'lib/Perl/APIReference.pm',
    MIN_PERL_VERSION  => '5.006',
    LICENSE           => 'perl_5',
    PREREQ_PM         => {
      'parent'            => '0',
      'version'           => '0.77',
      'Class::XSAccessor' => '1.05',
      'Sereal::Decoder'   => '5.004',
    },
    TEST_REQUIRES     => {
      'Test::More'        => '0.88',
    },
    dist              => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    ABSTRACT_FROM     => 'lib/Perl/APIReference.pm',
    AUTHOR            => 'Steffen Mueller <smueller@cpan.org>',
    META_MERGE        => {
      'meta-spec' => { version => 2 },
      resources   => {
        repository => {
          type => 'git',
          url  => 'https://github.com/tsee/Perl-APIReference.git',
          web  => 'https://github.com/tsee/Perl-APIReference',
        },
        bugtracker => {
          web => 'https://github.com/tsee/Perl-APIReference/issues',
        },
      },
      prereqs => {
        runtime => {
          recommends => {
            'Sereal::Encoder' => '5.004',
            'YAML::Tiny'      => '0',
          },
        },
      },
    },
);
