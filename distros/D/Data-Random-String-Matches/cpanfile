# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.014';

requires 'Carp';
requires 'Getopt::Long';
requires 'IPC::System::Simple';   # Params::Get 0.17 needs it to load, but does not require it
requires 'Params::Get', '0.13';
requires 'Pod::Usage';

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';   # Minimum version for TEST_REQUIRES
};

on 'test' => sub {
	requires 'File::Temp';
	requires 'IPC::Run3';
	requires 'Test::DescribeMe';
	requires 'Test::More';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'strict';
	requires 'warnings';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
