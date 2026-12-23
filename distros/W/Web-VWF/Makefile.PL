use strict;
use warnings;
use ExtUtils::MakeMaker 6.64;	# 6.64 for TEST_REQUIRES

my $dist = {
	COMPRESS => 'gzip -9f',
	SUFFIX => 'gz'
};

if($^O eq 'darwin') {
	$dist->{'TAR'} = 'gtar';
}

WriteMakefile(
	NAME => 'Web::VWF',
	AUTHOR		=> q{Nigel Horne <njh@nigelhorne.com>},
	ABSTRACT_FROM	=> 'lib/Web/VWF.pm',
	VERSION_FROM	=> 'lib/Web/VWF.pm',
	((defined($ExtUtils::MakeMaker::VERSION) &&
	 ($ExtUtils::MakeMaker::VERSION >= 6.3002))
		? ('LICENSE'=> 'gpl_2')
		: ()),
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => 6.64,	# Minimum version for TEST_REQUIRES
	}, PREREQ_PM => {
		'Carp' => 0,
		'Carp::Always' => 0,
		'CGI::ACL' => 0.06,		# For deny_cloud
		'CGI::Carp' => 0,
		'CGI::IDS' => 0,		# Intrusion detection, used by Allow.pm and Display.pm
		'CGI::Info' => 1.14,		# 1.14 for is_ai()
		'CGI::Lingua' => 0.61,
		'autodie' => 0,
		'base' => 0,
		'CHI' => 0,
		'Class::Simple' => 0,
		'constant' => 0,
		'Config::Abstraction' => 0,
		'Config::Auto' => 0,		# Display/table.pm
		'Crypt::URandom' => 0,		# CSPRNG for CSRF tokens
		'Data::Dumper' => 0,
		'Data::Throttler' => 0,
		'Data::Validate::URI' => 0,	# Allow.pm and Display.pm, to check Referer URLs
		'Database::Abstraction' => 0,
		'DateTime' => 0,		# Allow.pm, for the DShield feed date
		'DBD::CSV' => 0,
		'DBI' => 0,
		'Digest::MD5' => 0,
		'Digest::SHA' => 0,
		'Error' => 0,
		'Exporter' => 0,
		'Fcntl' => 0,
		'FCGI' => 0,
		'FCGI::Buffer' => 0,
		'File::Basename' => 0,
		'File::Path' => 0,
		'File::pfopen' => 0,
		'File::Slurp' => 0,		# Display/table.pm
		'File::Spec' => 0,
		# Filesys::Df is a recommendation, not a prerequisite: see META_MERGE.
		'HTML::D3' => 0.30,	# Display/meta_data.pm; 0.23 and earlier take positional arguments, not the hashes it passes
		'HTML::SocialMedia' => 0,
		'HTTP::Date' => 0,		# For the Last-Modified header
		'HTTP::Status' => 0,
		'IPC::System::Simple' => 0,	# For `use autodie qw(:all)`
		'JSON::MaybeXS' => 0,
		'List::Util' => '1.26',		# For sum0()
		'Log::Abstraction' => 0,
		'Log::WarnDie' => 0.09,
		'LWP::Protocol::https' => 0,	# For the https URLs of reCAPTCHA and DShield
		'LWP::Simple::WithCache' => 0,	# Allow.pm, the DShield feed
		'LWP::UserAgent' => 0,
		'Math::Trig' => 0,
		'Module::Runtime' => 0,		# Safe dynamic loading; avoids string eval
		'Object::Configure' => 0.27,
		'Params::Get' => 0.13,
		'Params::Validate::Strict' => 0,
		'parent' => 0,
		'POSIX' => 0,
		'Readonly' => 0,
		'Scalar::Util' => 0,
		'Sys::MemInfo' => 0,
		'Sys::Syslog' => 0,
		'System::Info' => 0,
		'Template' => 0,		# The rendering engine behind the .tmpl files
		'Template::Filters' => 0,
		'Template::Plugin::EnvHash' => 0,	# For templates that USE it
		'Template::Plugin::JSON' => 0,
		'Template::Plugin::Math' => 0,
		'Text::xSV::Slurp' => 0,
		'Time::HiRes' => 0,
		'Time::Piece' => 0,
		'Time::Seconds' => 0,
		'Time::Duration::Parse' => 0,	# VWF.pm, rate-limit durations such as '5 minutes'
		'Timer::Simple' => 0,
		'Try::Tiny' => 0,
		'version'       => '0.77',
		'XML::LibXML' => 0,		# Allow.pm, parses the DShield feed
		'YAML' => 0,			# Throttle.pm, Allow.pm and Display.pm
	}, TEST_REQUIRES => {
		'Cwd' => 0,
		'File::Copy' => 0,
		'File::Copy::Recursive' => 0,	# t/example-site.t, to run the example from a copy
		'File::Temp' => 0,
		'FindBin' => 0,
		'HTTP::Response' => 0,
		'Test::DescribeMe' => 0,
		'Test::Memory::Cycle' => 0,
		'Test::Mockingbird' => 0,
		'Test::Most' => 0,
		'Test::Needs' => 0,		# t/pod.t, t/pod-coverage.t
		'Test::Returns' => 0,
		'Time::Local' => 0,
	}, dist => $dist,
	clean => { FILES => 'Web-VWF-*' },
	META_MERGE => {
		'meta-spec' => { version => 2 },
		# The example site is not part of the library, and its states driver
		# is Web::VWF::Data::states.  Data::Throttler::Backend::VWF has to be in
		# Data::Throttler's namespace for that module to find it, which is not
		# ours for PAUSE to index.
		no_index => {
			directory => ['example'],	# MakeMaker adds t and inc itself
			package => ['Data::Throttler::Backend::VWF'],
		},
		prereqs => {
			test => {
				recommends => {
					# t/mail.t signs a message for real when both are installed,
					# and skips that part when they are not.
					'Crypt::OpenSSL::RSA' => 0,
					'Mail::DKIM' => 0,
					# t/all-fuzz.t skips itself unless these are installed.
					'App::Test::Generator' => 0.46,
					'IPC::Run3' => 0,
					'Test::Which' => 0,
					'YAML::XS' => 0,
				},
			},
			develop => {
				requires => {
					'Test::Pod' => '1.22',
					'Test::Pod::Coverage' => '1.08',	# What t/pod-coverage.t asks for
					'Pod::Coverage' => '0.18',
				},
			},
			runtime => {
				recommends => {
					# Web::VWF::Mail signs with DKIM when a site configures a key,
					# and sends unsigned without Mail::DKIM, so a site that does
					# not sign does not have to install it.
					'Mail::DKIM' => 0,
					# CGI::Alert mails the administrator when a request dies or warns.  It
					# refuses to install on Windows ("OS unsupported" from its Build.PL and
					# Makefile.PL), so it cannot be a prerequisite: cpanm --installdeps would
					# fail there.  Web::VWF leaves it out on Windows and loads it elsewhere
					# when it is installed.  It is a recommendation on every platform, and
					# not a conditional prerequisite, for the reason given for Filesys::Df.
					'CGI::Alert' => 0,
					# Filesys::Df refuses to configure for MSWin32 - its own Makefile.PL
					# says "This module does not support Windows" - so it cannot be a
					# prerequisite: it would make `cpanm --installdeps` fail there.  It is
					# a recommendation on every platform, and not a conditional
					# prerequisite, because makefilepl2cpanfile and App::GHGen evaluate
					# this file on Linux and would write the Windows condition away.
					# Display/meta_data.pm leaves the disk figure out when it is missing.
					'Filesys::Df' => 0,
				},
			},
		},
		resources => {
			repository => {
				type => 'git',
				url => 'https://github.com/nigelhorne/Web-VWF.git',
				web => 'https://github.com/nigelhorne/Web-VWF',
			}, bugtracker => {
				web => 'https://github.com/nigelhorne/Web-VWF/issues',
				url => 'https://github.com/nigelhorne/Web-VWF/issues',
			}
		},
	},
	MIN_PERL_VERSION => '5.26.0',	# Dependencies such as Params::Validate::Strict need it
);
