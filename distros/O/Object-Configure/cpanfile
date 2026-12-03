# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.026';

requires 'Carp';
requires 'Config::Abstraction', '0.38';
requires 'Cwd';
requires 'Digest::SHA';   # cache keys
requires 'File::Spec';
requires 'File::stat';
requires 'IPC::System::Simple';   # Needed by autodie's :system (via :all)
requires 'List::Util', '1.33';   # any()
requires 'Log::Abstraction', '0.41';
requires 'POSIX';
requires 'Params::Get', '0.13';
requires 'Readonly';
requires 'Return::Set';
requires 'Scalar::Util';
requires 'Storable';   # dclone of cached settings
requires 'Time::HiRes';
requires 'autodie';
requires 'mro';
recommends 'Config::Abstraction', '0.44';   # hot reload refreshes kept parsers with reload()

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';   # Minimum version for TEST_REQUIRES
};

on 'test' => sub {
	requires 'Config';   # t/integration.t and t/transition.t: $Config{path_sep}
	requires 'Errno';
	requires 'File::Temp';
	requires 'IO::Handle';
	requires 'Test::DescribeMe';
	requires 'Test::Exception';
	requires 'Test::Mockingbird', '0.10';
	requires 'Test::Mockingbird::TimeTravel';   # ships with Test::Mockingbird (since 0.08)
	requires 'Test::More';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::NoWarnings';
	requires 'Test::Returns';
	requires 'Test::Without::Module';
	requires 'YAML::XS';
	recommends 'BSD::Resource';   # t/edge_cases.t skips the EMFILE subtest without it
	recommends 'CHI';   # t/integration.t skips the real-cache subtest without it
	recommends 'Test::Memory::Cycle';   # t/function.t skips without it
	recommends 'Test::Permissions';   # t/edge_cases.t skips one subtest without it
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
