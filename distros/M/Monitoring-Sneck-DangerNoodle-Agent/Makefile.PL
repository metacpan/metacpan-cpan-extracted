use 5.020;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
	NAME               => 'Monitoring::Sneck::DangerNoodle::Agent',
	AUTHOR             => q{Zane C. Bowers-Hadley <vvelox@vvelox.net>},
	VERSION_FROM       => 'lib/Monitoring/Sneck/DangerNoodle/Agent.pm',
	ABSTRACT_FROM      => 'lib/Monitoring/Sneck/DangerNoodle/Agent.pm',
	LICENSE            => 'agpl_3',
	MIN_PERL_VERSION   => '5.020',
	INST_SCRIPT        => 'bin',
	EXE_FILES          => ['src_bin/agent_dangernoodle'],
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => '0',
	},
	TEST_REQUIRES => {
		'Test::More' => '0',
	},
	PREREQ_PM => {
		'App::Cmd'          => '0',
		'Crypt::JSON::Sign' => '0',
		'File::Slurp'       => '0',
		'IO::Socket::SSL'   => '0',
		'JSON'              => '0',
		'List::Util'        => '1.45',
		'MIME::Base64'      => '0',
		'Mojolicious'       => '9.0',
		'System::InvAndConf' => '0.0.1',
		'System::Tasks'      => '0.0.1',
		'Time::HiRes'       => '0',
	},
	dist       => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
	clean      => { FILES    => 'Monitoring-Sneck-DangerNoodle-Agent-*' },
	META_MERGE => {
		"meta-spec" => { version => 2 },
		prereqs     => {
			runtime => {
				recommends => {
					'App::FatPacker' => '0',
					'JSON::XS' => '0',
				},
			},
		},
		resources => {
			repository => {
				type => 'git',
				url  => 'git@github.com:VVelox/Monitoring-Sneck-DangerNoodle-Agent.git',
				web  => 'https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent',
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

# make fatpack builds agent_dangernoodle.fat via agent_dangernoodle fatpack.
# Use FATPACK_ARGS for its options, such as
# -I ../System-InvAndConf/lib -I ../System-Tasks/lib -I ../Crypt-Json-Sign/lib.
sub MY::postamble {
	return "fatpack :\n\t\$(PERLRUN) -Ilib src_bin/agent_dangernoodle fatpack \$(FATPACK_ARGS)\n";
}
