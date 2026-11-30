# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.026';

requires 'Carp';
requires 'Compress::Raw::Zlib';
requires 'Config::Abstraction', '0.41';   # explain_sources()
requires 'Cwd';
requires 'Digest::SHA';
requires 'Errno';
requires 'Exporter';
requires 'Fcntl';
requires 'File::Basename';
requires 'File::Copy';
requires 'File::Path';
requires 'File::Spec';
requires 'File::Temp';
requires 'FindBin';
requires 'Getopt::Long';
requires 'IO::Handle';
requires 'IPC::Open3';
requires 'IPC::System::Simple', '1.30';
requires 'JSON::MaybeXS', '1.004';   # pulls in Cpanel::JSON::XS given a compiler
requires 'JSON::PP';
requires 'List::Util', '1.54';
requires 'Log::Abstraction', '0.36';   # structured fields
requires 'Object::Configure';
requires 'POSIX';
requires 'Params::Get', '0.17';
requires 'Params::Validate::Strict', '0.41';
requires 'Readonly', '2.05';
requires 'Scalar::Util';
requires 'Sub::Private', '0.07';
requires 'Sub::Protected', '0.03';
requires 'Sys::Hostname';
requires 'Time::HiRes';
requires 'Time::Local', '1.27';   # timegm_modern
requires 'autodie', '2.37';
requires 'parent';
requires 'version', '0.77';
recommends 'Cpanel::JSON::XS';   # JSON::MaybeXS adds it given a compiler

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';   # first to honour TEST_REQUIRES
};

on 'test' => sub {
	requires 'Encode';
	requires 'File::Find';
	requires 'File::Temp';
	requires 'IPC::Open2';
	requires 'Math::BigInt';
	requires 'Storable';
	requires 'Test::Exception', '0.43';
	requires 'Test::Memory::Cycle', '1.06';
	requires 'Test::Mockingbird', '0.14';
	requires 'Test::Mockingbird::TimeTravel', '0.14';
	requires 'Test::More', '0.96';   # done_testing and plan skip_all inside a subtest
	requires 'Test::Most';
	requires 'Test::Permissions', '0.001.3';   # :revoke, :guard, :report; FreeBSD st_dev fix
	requires 'Test::Returns', '0.05';   # no uninitialized-value warning on undef
	requires 'Test::Without::Module';
	requires 'Tie::Hash';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
