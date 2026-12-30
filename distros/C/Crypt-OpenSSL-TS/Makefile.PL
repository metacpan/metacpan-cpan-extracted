use 5.008008;
use ExtUtils::MakeMaker;
WriteMakefile(
    NAME				=> 'Crypt::OpenSSL::TS',
    VERSION_FROM		=> 'TS.pm',
    PREREQ_PM			=> {
	},
	TEST_REQUIRES		=> {
		'Data::Dumper'	=> 0,
		'Digest::SHA'	=> 0,
		'File::Temp'	=> 0,
		'IPC::Run3'		=> 0,
		'Path::Tiny'	=> 0,
		'Test::More'	=> 0,
	},					
    ($] >= 5.005 ?		
		(
		ABSTRACT_FROM	=> 'TS.pm',
		AUTHOR			=> 'R.Scussat <rscussat@dsplabs.net>',
		LICENSE			=> 'gpl_3',
		) :	()
	),
    LIBS				=> [ '-lcrypto' ],
    DEFINE				=> '',
    INC					=> '-I.',
	NO_MYMETA			=> 1,
);
