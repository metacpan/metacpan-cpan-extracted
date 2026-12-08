use strict;
use warnings;
use ExtUtils::MakeMaker;

my $dist = {
	COMPRESS => 'gzip -9f',	# Compress tarball using gzip
	SUFFIX => 'gz',	# File suffix for tarball
};

if($^O eq 'darwin') {
	$dist->{'TAR'} = 'gtar';
}

WriteMakefile(
	NAME => 'Test::Log::Abstraction',
	VERSION_FROM => 'lib/Test/Log/Abstraction.pm',
	ABSTRACT_FROM => 'lib/Test/Log/Abstraction.pm',
	AUTHOR => 'Nigel Horne <njh@nigelhorne.com>',
	LICENSE => 'gpl_2',
	MIN_PERL_VERSION => '5.026',	# Params::Validate::Strict needs 5.26
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => 6.64,	# TEST_REQUIRES
	},
	PREREQ_PM => {
		'Carp' => 0,
		'Encode' => 0,
		'Hash::Util' => 0,
		'List::Util' => 1.33,	# any()
		'overload' => 0,
		'Params::Get' => 0.17,
		'Params::Validate::Strict' => 0.41,	# union types
		'Readonly' => 0,
		'Readonly::Values::Syslog' => 0.04,	# %SYSLOG_LEVELS
		'Scalar::Util' => 0,
		'Test::Builder' => 0,
		'strict' => 0,
		'version' => 0,
		'warnings' => 0,
	}, TEST_REQUIRES => {
		'B' => 0,
		'Config' => 0,
		'Cwd' => 0,
		'Errno' => 0,
		'Exporter' => 0,
		'File::Spec' => 0,
		'File::Temp' => 0,
		'JSON::MaybeXS' => 0,
		'POSIX' => 0,
		'Test::Builder::Tester' => 0,
		'Test::Memory::Cycle' => 0,
		'Test::Permissions' => 0,
		'Test::Without::Module' => 0,
		'Time::HiRes' => 0,
		'Test::Mockingbird' => 0.14,
		'Test::More' => 0,
		'Test::Most' => 0,
		'Test::Returns' => 0.04,
		'Test::Warnings' => 0,
	}, dist => $dist,
	clean	 => { FILES => 'Test-Log-Abstraction-*' },
	META_MERGE => {
		'meta-spec' => { version => 2 },
		prereqs => {
			test => {
				# t/integration.t compares the two when it is installed,
				# and skips that part otherwise
				recommends => { 'Log::Abstraction' => '0.42' },
			},
		}, resources => {
			homepage => 'https://metacpan.org/pod/Test::Log::Abstraction',
			repository => {
				type => 'git',
				url => 'https://github.com/nigelhorne/Test-Log-Abstraction.git',
				web => 'https://github.com/nigelhorne/Test-Log-Abstraction',
			}, bugtracker => {
				web => 'https://rt.cpan.org/Public/Dist/Display.html?Name=Test-Log-Abstraction',
				# web => 'https://github.com/nigelhorne/Test-Log-Abstraction/issues',
				mailto => 'bug-Test-Log-Abstraction@rt.cpan.org'
			}
		},
	},
);
