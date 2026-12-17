use 5.020;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
	NAME               => 'System::InvAndConf',
	AUTHOR             => q{Zane C. Bowers-Hadley <vvelox@vvelox.net>},
	VERSION_FROM       => 'lib/System/InvAndConf.pm',
	ABSTRACT_FROM      => 'lib/System/InvAndConf.pm',
	LICENSE            => 'lgpl_2_1',
	MIN_PERL_VERSION   => '5.020',
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => '0',
	},
	TEST_REQUIRES => {
		'Test::More' => '0',
	},
	PREREQ_PM => {
		'Algorithm::Diff'  => '0',
		'Config::Tiny'     => '0',
		'Digest::SHA'      => '0',
		'File::Find'       => '0',
		'File::Path'       => '0',
		'File::Slurp'      => '9999.26',
		'JSON'             => '0',
		'List::Util'       => '1.45',
		'Net::SSLeay'      => '1.46',
		'Module::CoreList' => '0',
		'POSIX'            => '0',
		'Test::Builder'    => '0',
		'Time::Local'      => '0',
		'XML::LibXML'      => '0',
	},
	test       => { TESTS    => 't/*.t t/*/*.t' },
	dist       => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
	clean      => { FILES    => 'System-InvAndConf-*' },
	META_MERGE => {
		"meta-spec" => { version => 2 },
		prereqs     => {
			runtime => {
				recommends => {
					'JSON::XS' => '0',
				},
			},
		},
		resources => {
			repository => {
				type => 'git',
				url  => 'https://github.com/VVelox/System-InvAndConf.git',
				web  => 'https://github.com/VVelox/System-InvAndConf',
			},
		},
	}
);

# Compatibility with old versions of ExtUtils::MakeMaker
unless ( eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 } ) {
	my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES} || {};
	@{ $WriteMakefileArgs{PREREQ_PM} }{ keys %$test_requires } = values %$test_requires;
}

unless ( eval { ExtUtils::MakeMaker->VERSION('6.55_03'); 1 } ) {
	my $build_requires = delete $WriteMakefileArgs{BUILD_REQUIRES} || {};
	@{ $WriteMakefileArgs{PREREQ_PM} }{ keys %$build_requires } = values %$build_requires;
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
	unless eval { ExtUtils::MakeMaker->VERSION('6.52'); 1 };
delete $WriteMakefileArgs{MIN_PERL_VERSION}
	unless eval { ExtUtils::MakeMaker->VERSION('6.48'); 1 };
delete $WriteMakefileArgs{LICENSE}
	unless eval { ExtUtils::MakeMaker->VERSION('6.31'); 1 };

WriteMakefile(%WriteMakefileArgs);
