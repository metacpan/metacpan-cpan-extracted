use 5.008003;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
	NAME             => 'fields::guarded',
	AUTHOR           => ["Antoine Mar\x{e9}chal <a.marechal.1994\@gmail.com>"],
	VERSION_FROM     => 'lib/fields/guarded.pm',
	ABSTRACT_FROM    => 'lib/fields/guarded.pm',
	LICENSE          => 'artistic_2',
	MIN_PERL_VERSION => '5.009000',
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => '0',
	},
	TEST_REQUIRES => {
		'Test::More' => '0',
	},
	PREREQ_PM => {
		'base'       => 0,
		'fields'     => 0,
		'Hash::Util' => 0,
		'strict'     => 0,
		'Tie::Hash'  => 0,
		'warnings'   => 0
	},
	dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
	clean => { FILES => 'fields-guarded-*' },
	META_MERGE => {
		'meta-spec' => { version => 2 },
		resources   => {
			repository => {
				type => 'git',
				url  => 'https://github.com/antoinemarechal/perl-fields-guarded.git',
				web  => 'https://github.com/antoinemarechal/perl-fields-guarded',
			},
			bugtracker => {
				web => 'https://github.com/antoinemarechal/perl-fields-guarded/issues',
			},
		},
	},
);

# Compatibility with old versions of ExtUtils::MakeMaker
unless (eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 }) {
	my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES} || {};
	@{$WriteMakefileArgs{PREREQ_PM}}{keys %$test_requires} = values %$test_requires;
}

unless (eval { ExtUtils::MakeMaker->VERSION('6.55_03'); 1 }) {
	my $build_requires = delete $WriteMakefileArgs{BUILD_REQUIRES} || {};
	@{$WriteMakefileArgs{PREREQ_PM}}{keys %$build_requires} = values %$build_requires;
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
	unless eval { ExtUtils::MakeMaker->VERSION('6.52'); 1 };
delete $WriteMakefileArgs{MIN_PERL_VERSION}
	unless eval { ExtUtils::MakeMaker->VERSION('6.48'); 1 };
delete $WriteMakefileArgs{LICENSE}
	unless eval { ExtUtils::MakeMaker->VERSION('6.31'); 1 };

WriteMakefile(%WriteMakefileArgs);
