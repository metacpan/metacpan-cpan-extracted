use 5.006;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use File::ShareDir::Install;

# the shipped rules live under share/ and are installed into the dist share
# dir, resolved at runtime with File::ShareDir... a site's own rules under
# etc are searched ahead of these
install_share dist => 'share';

my %WriteMakefileArgs = (
	NAME               => 'App::Baphomet',
	AUTHOR             => q{Zane C. Bowers-Hadley <vvelox@vvelox.net>},
	VERSION_FROM       => 'lib/App/Baphomet.pm',
	ABSTRACT_FROM      => 'lib/App/Baphomet.pm',
	LICENSE            => 'gpl_2',
	MIN_PERL_VERSION   => '5.040',
	INST_SCRIPT        => 'bin',
	EXE_FILES          => [ 'src_bin/baphomet', 'src_bin/galla' ],
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker'     => '0',
		'File::ShareDir::Install' => '0.06',
	},
	TEST_REQUIRES => {
		'Test::More' => '0',
	},
	PREREQ_PM => {
		'App::Cmd'                         => '0',
		'Ereshkigal::Client'               => '0',
		'Error::Helper'                    => '0',
		'File::ShareDir'                   => '0',
		'JSON::MaybeXS'                    => '0',
		'Log::Drek'                        => '0',
		'Log::Gate'                        => '0',
		'Log::Munger'                      => '0.1.0',
		'Log::Parser'                      => '0',
		'Net::Server::Daemonize'           => '0',
		'Path::Tiny'                       => '0',
		'POE'                              => '0',
		'POE::Component::Server::JSONUnix' => '0.3.0',
		'POE::Wheel::ExtendedFollowTail'   => '0',
		'POE::Wheel::Run::DaemonHelper'    => '0.2.0',
		'Ref::Util'                        => '0',
		'Text::CSV_XS'                     => '0',
		'TOML::Tiny'                       => '0',
		'YAML::XS'                         => '0',
	},
	dist       => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
	clean      => { FILES    => 'App-Baphomet-*' },
	META_MERGE => {
		"meta-spec" => { version => 2 },
		resources   => {
			repository => {
				type => 'git',
				url  => 'https://github.com/LilithSec/Baphomet.git',
				web  => 'https://github.com/LilithSec/Baphomet',
			},
		},
		# only needed by optional pieces, soft requires at runtime... the
		# country gate's GeoIP, usedns and the reverse_dns gate, and the ClayTablet
		# redis backend
		prereqs => {
			runtime => {
				recommends => {
					'IP::Geolocation::MMDB'       => '0',
					'Net::DNS'                    => '0',
					'POE::Component::Client::DNS' => '0',
					'Redis::Fast'                 => '0',
				},
			},
			# only for spinning up a throwaway redis-server for the live redis tests,
			# which skip with out them
			test => {
				recommends => {
					'Net::EmptyPort'    => '0',
					'Test::RedisServer' => '0',
				},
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

# hook File::ShareDir::Install into the generated Makefile so the share dir
# is copied into blib at build time and installed with the dist
{
	package MY;
	use File::ShareDir::Install;

	sub postamble {
		my $self = shift;
		my @ret  = File::ShareDir::Install::postamble($self);
		return join( "\n", @ret );
	}
}
