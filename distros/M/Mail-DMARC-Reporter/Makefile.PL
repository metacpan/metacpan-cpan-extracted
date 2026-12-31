#!/usr/bin/env perl

use strict;
use warnings;

use ExtUtils::MakeMaker;

my $dist = {
	COMPRESS => 'gzip -9f',
	SUFFIX => 'gz',
};

if($^O eq 'darwin') {
	$dist->{'TAR'} = 'gtar';
}

WriteMakefile(
	'NAME' => 'Mail::DMARC::Reporter',
	'ABSTRACT_FROM' => 'lib/Mail/DMARC/Reporter.pm',
	'VERSION_FROM' => 'lib/Mail/DMARC/Reporter.pm',
	'AUTHOR' => 'Nigel Horne <njh@nigelhorne.com>',
	'LICENSE' => 'gpl_2',
	'MIN_PERL_VERSION' => '5.016',
	dist => $dist,
	clean => { FILES => 'Mail-DMARC-Reporter-*' },
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => 6.64,
	},
	EXE_FILES => [
		'bin/dmarc-import-history',
		'bin/dmarc-send-reports',
	],
	PREREQ_PM => {
		'Carp' => 0,
		'DBD::SQLite' => 0,
		'DBI' => 0,
		'Digest::MD5' => 0,
		'Encode' => 0,
		'Errno' => 0,
		'Fcntl' => 0,
		'File::Spec' => 0,
		'FindBin' => 0,
		'Getopt::Long' => 0,
		'IO::Compress::Gzip' => 0,
		'MIME::Base64' => 0,
		'Net::DNS' => 0,
		'Object::Configure' => 0.28,
		'Params::Get' => 0,
		'Socket' => 0,
		'Pod::Usage' => 0,
		'Scalar::Util' => 0,
		'Time::Local' => 0,
		'version' => 0,
	}, TEST_REQUIRES => {
		'Errno' => 0,
		'File::Temp' => 0,
		'IO::Uncompress::Gunzip' => 0,
		'POSIX' => 0,
		'Readonly' => 0,
		'Test::Memory::Cycle' => 0,
		'Test::Mockingbird' => '0.14',
		'Test::More' => 0,
		'Test::Most' => 0,
		'Test::Needs' => 0,
		'Test::Returns' => '0.03',
		'Test::Permissions' => '0.001.0',
		'Test::Without::Module' => 0,
	},
	META_MERGE => {
		'meta-spec' => { version => 2 },
		'provides' => {
			'Mail::DMARC::Reporter' => {
				file => 'lib/Mail/DMARC/Reporter.pm',
				version => MM->parse_version('lib/Mail/DMARC/Reporter.pm'),
			},
		}, resources => {
			homepage => 'https://metacpan.org/pod/Mail::DMARC::Reporter',
			repository => {
				type => 'git',
				url => 'https://github.com/nigelhorne/Mail-DMARC-Reporter.git',
				web => 'https://github.com/nigelhorne/Mail-DMARC-Reporter',
				# license => 'http://dev.perl.org/licenses/',
			}, bugtracker => {
				web => 'https://rt.cpan.org/Public/Dist/Display.html?Name=Mail-DMARC-Reporter',
				# web => 'https://github.com/nigelhorne/Mail-DMARC-Reporter/issues',
				mailto => 'bug-Mail-DMARC-Reporter@rt.cpan.org'
			}
		},
	},
);
