use 5.020;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
	NAME               => 'Monitoring::Sneck::DangerNoodle',
	AUTHOR             => q{Zane C. Bowers-Hadley <vvelox@vvelox.net>},
	VERSION_FROM       => 'lib/Monitoring/Sneck/DangerNoodle.pm',
	ABSTRACT_FROM      => 'lib/Monitoring/Sneck/DangerNoodle.pm',
	LICENSE            => 'agpl_3',
	MIN_PERL_VERSION   => '5.020',
	INST_SCRIPT        => 'bin',
	EXE_FILES          => [ 'src_bin/dangernoodle', 'src_bin/mojo_dangernoodle' ],
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => '0',
	},
	TEST_REQUIRES => {
		'Test::More' => '0',
	},
	PREREQ_PM => {
		'App::Cmd'                         => '0',
		'Crypt::JSON::Sign'                => '0',
		'CryptX'                           => '0',
		'DBD::Pg'                          => '0',
		'DBIx::Class'                      => '0',
		'DateTime'                         => '0',
		'DateTime::Event::Cron'            => '0',
		'DateTime::TimeZone'               => '0',
		'DateTime::TimeZone::Tzfile'       => '0',
		'Digest::SHA'                      => '0',
		'File::Slurp'                      => '0',
		'HTTP::Tiny'                       => '0',
		'IO::Compress::Gzip'               => '0',
		'IO::Uncompress::Gunzip'           => '0',
		'IO::Socket::SSL'                  => '0',
		'JSON'                             => '0',
		'List::Util'                       => '1.45',
		'MIME::Base64'                     => '0',
		'Mojo::Pg'                         => '0',
		'Mojolicious'                      => '9.0',
		'POE'                              => '0',
		'POE::Component::Server::JSONUnix' => '0',
		'System::InvAndConf'               => '0',
		'Template'                         => '2.0',
		'Text::ANSITable'                  => '0',
		'YAML::XS'                         => '0.84',
	},
	dist       => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
	clean      => { FILES    => 'Monitoring-Sneck-DangerNoodle-*' },
	META_MERGE => {
		"meta-spec" => { version => 2 },
		prereqs     => {
			runtime => {
				recommends => {
					'JSON::XS' => '0',
				},
			},
			test => {
				recommends => {
					'Test::PostgreSQL' => '0',
				},
			},
		},
		resources => {
			repository => {
				type => 'git',
				url  => 'git@github.com:VVelox/Monitoring-Sneck-DangerNoodle.git',
				web  => 'https://github.com/VVelox/Monitoring-Sneck-DangerNoodle',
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
