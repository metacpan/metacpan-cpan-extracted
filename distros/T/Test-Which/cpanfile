# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.008';

requires 'File::Which';
requires 'parent';

recommends 'IPC::Run3';

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';
};

on 'test' => sub {
	requires 'Test::Most';
	requires 'Test::Needs';
};

on 'develop' => sub {
	requires 'Readonly';
	requires 'Test::Returns';
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
