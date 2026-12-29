use strict;
use warnings;
use ExtUtils::MakeMaker;

my $dist = {
	COMPRESS => 'gzip -9f',
	SUFFIX => 'gz'
};

if($^O eq 'darwin') {
	$dist->{'TAR'} = 'gtar';
}

WriteMakefile(
	NAME		=> 'Database::Abstraction',
	AUTHOR		=> q{Nigel Horne <njh@nigelhorne.com>},
	VERSION_FROM	=> 'lib/Database/Abstraction.pm',
	ABSTRACT_FROM	=> 'lib/Database/Abstraction.pm',
	((defined($ExtUtils::MakeMaker::VERSION) && ($ExtUtils::MakeMaker::VERSION >= 6.3002))
		? ('LICENSE'=> 'gpl_2')
		: ()),
	'LIBS' => [''],	# e.g., '-lm'
	'DEFINE' => '',	# e.g., '-DHAVE_SOMETHING'
	'INC' => '',	# e.g., '-I/usr/include/other'
	PL_FILES	=> {},
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => 6.64,	# Minimum version for TEST_REQUIRES
	}, PREREQ_PM => {
		'autodie' => 0,
		'strict' => 0,
		'warnings' => 0,
		'Carp' => 0,
		'Class::Abstract' => 0,
		'Cwd' => 0,
		'DBI' => 1.6,
		'Data::Reuse' => 0,	# Required for result-set memory deduplication; see also RT#100461
		# 'Error' => 0,
		'DBD::SQLite::Constants' => 0,
		'DBD::CSV' => 0.64,	# CSV/PSV/TSV, the default format; 0.64+ (SQL::Statement 1.414+) for SELECT DISTINCT
		'Fcntl' => 0,
		'File::Spec' => 0,
		'File::Temp' => 0,
		'List::Util' => 1.33,
		'Log::Abstraction' => 0.40,
		'Object::Configure' => 0.24,
		'Params::Get' => 0.17,
		'Return::Set' => 0,
		'Scalar::Util' => 0,
		'Sub::Private' => 0.09,
		'Sub::Protected' => 0,
		'Text::xSV::Slurp' => 0,	# the CSV/PSV slurp path, taken for every file under max_slurp_size
		'XML::Simple' => 0,	# XML files
		# Core modules required lazily at runtime — not listed as deps because
		# MIN_PERL_VERSION (5.010) guarantees their presence on all targets:
		#   DB_File      (core since 5.004; used by BerkeleyDB backend)
		#   Sys::Hostname (core since 5.006; used by _is_local_host)
		#   IO::Compress::Gzip (core since 5.9.4; used in t/ fixture creation)
		#   IO::Uncompress::Unzip (core since 5.9.4; zip archives)
		#   POSIX        (core; remote parallel probe)
	}, TEST_REQUIRES => {
		'CHI' => 0,
		'DBD::XMLSimple' => 0.07,
		'DBM::Deep' => 0,
		'Excel::Writer::XLSX' => 0,
		'Fcntl' => 0,
		'File::Glob' => 0,
		'File::Slurp' => 0,
		'File::Spec' => 0,
		'File::stat' => 0,
		'File::Temp' => 0,
		'FindBin' => 0,
		'Gzip::Faster' => 0,
		'HTML::TableExtract' => 0,
		'HTTP::Response' => 0,
		'DBD::SQLite' => 0,
		'IPC::Run3' => 0,
		'IPC::System::Simple' => 0,
		'JSON::MaybeXS' => 0,
		'LWP::UserAgent' => 0,
		'LWP::UserAgent::Cached' => 0,
		'POSIX' => 0,
		'Readonly' => 0,
		'Spreadsheet::ParseXLSX' => 0,
		'Spreadsheet::WriteExcel' => 0,
		'Test::Carp' => 0,
		'Test::Compile' => 0,
		'Test::DescribeMe' => 0,
		'Test::Memory::Cycle' => 0,
		'Test::Most' => 0,
		'Test::Needs' => 0.002010,	# { Module => version } form
		'Test::Mockingbird' => 0.14,
		'Test::NoWarnings' => 0,
		'Test::Permissions' => 0,
		'Test::Returns' => 0.05,
		'Test::Warn' => 0,
		'Test::Warnings' => 0,
		'Test::Which' => 0,
		'Test::Without::Module' => 0,
		'Time::HiRes' => 0,
		'YAML::XS' => 0,
	}, dist => $dist,
	clean		=> { FILES => 'Database-Abstraction-*' },
	# META_ADD => {
		# provides => {}
	# },
	META_MERGE => {	# https://perldoc.perl.org/CPAN::Meta::Spec
		'meta-spec' => { version => 2 },
		prereqs => {
			test => {
				recommends => {
					'Test::Log::Abstraction' => 0,	# needs Perl 5.26; t/chi.t, t/logger.t and t/passwd.t skip without it
				},
			},
			runtime => {
				recommends => {
					# Optional runtime backends — lazy-loaded; install for full functionality
					'DBD::Excel' => 0,		# .xls (old binary Excel) backend
					'DBD::MariaDB' => 0,		# MariaDB/MySQL backend (preferred over DBD::mysql for MariaDB)
					'AmberDB' => 'v5.26.6',		# AmberDB simple-mode .db backend (flat <name>.db)
					'DBM::Deep' => 0,		# .dbm/.deep/magic-byte .db backend
					'File::Slurp::Remote' => 0,	# remote host backend (SSH/SCP)
					'Gzip::Faster' => 0,		# gzip CSV backend
					'HTML::TableExtract' => 0,	# HTML URL backend
					'JSON::MaybeXS' => 0,		# JSON backend
					'LWP::UserAgent::Cached' => 0,	# URL backend (HTML and JSON)
					'Redis::Fast' => 0,		# Redis backend (XS, preferred)
					'Redis' => 0,			# Redis backend (pure-Perl fallback)
					'Spreadsheet::ParseXLSX' => 0,	# .xlsx (OOXML Excel) backend
					'DB_File' => 0,			# BerkeleyDB backend (core, but some distributions package it separately)
				},
			},
		},
		resources => {
			repository => {
				repository => 'https://github.com/nigelhorne/Database-Abstraction',
				type => 'git',
				url => 'git://github.com/nigelhorne/Database-Abstraction.git',
				web => 'https://github.com/nigelhorne/Database-Abstraction',
				# license    => 'http://dev.perl.org/licenses/',
			}, bugtracker => {
				web    => 'https://rt.cpan.org/Public/Dist/Display.html?Name=Database-Abstraction',
				mailto => 'bug-Database-Abstraction@rt.cpan.org',
			}
		},
	},
	MIN_PERL_VERSION	=> '5.010'
);
