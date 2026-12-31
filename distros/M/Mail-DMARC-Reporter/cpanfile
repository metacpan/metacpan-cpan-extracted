# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.016';

requires 'Carp';
requires 'DBD::SQLite';
requires 'DBI';
requires 'Digest::MD5';
requires 'Encode';
requires 'Errno';
requires 'Fcntl';
requires 'File::Spec';
requires 'FindBin';
requires 'Getopt::Long';
requires 'IO::Compress::Gzip';
requires 'MIME::Base64';
requires 'Net::DNS';
requires 'Object::Configure', '0.28';
requires 'Params::Get';
requires 'Pod::Usage';
requires 'Scalar::Util';
requires 'Socket';
requires 'Time::Local';
requires 'version';

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';
};

on 'test' => sub {
	requires 'Errno';
	requires 'File::Temp';
	requires 'IO::Uncompress::Gunzip';
	requires 'POSIX';
	requires 'Readonly';
	requires 'Test::Memory::Cycle';
	requires 'Test::Mockingbird', '0.14';
	requires 'Test::More';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::Permissions', '0.001.0';
	requires 'Test::Returns', '0.03';
	requires 'Test::Without::Module';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
