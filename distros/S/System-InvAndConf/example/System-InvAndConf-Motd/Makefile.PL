use 5.020;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
	NAME             => 'System::InvAndConf::Motd',
	AUTHOR           => q{Zane C. Bowers-Hadley <vvelox@vvelox.net>},
	VERSION_FROM     => 'lib/System/InvAndConf/Motd.pm',
	ABSTRACT_FROM    => 'lib/System/InvAndConf/Motd.pm',
	LICENSE          => 'lgpl_2_1',
	MIN_PERL_VERSION => '5.020',
	TEST_REQUIRES    => {
		'File::Slurp' => '0',
		'Test::More'  => '0',
	},
	PREREQ_PM => {
		'Digest::SHA'        => '0',
		'System::InvAndConf' => '0',
	},
	test => { TESTS => 't/*.t' },
);
