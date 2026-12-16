# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.016';

requires 'Carp';
requires 'Config::Abstraction', '0.46';
requires 'Cwd';
requires 'Digest::SHA';   # cache keys
requires 'File::Spec';
requires 'File::stat';
requires 'IPC::System::Simple';   # Needed by autodie's :system (via :all)
requires 'List::Util', '1.33';   # any()
requires 'Log::Abstraction', '0.43';
requires 'POSIX';
requires 'Params::Get', '0.18';
requires 'Readonly';
requires 'Return::Set', '0.06';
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
	requires 'Test::Mockingbird', '0.15';
	requires 'Test::Mockingbird::TimeTravel';   # ships with Test::Mockingbird (since 0.08)
	requires 'Test::More';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::NoWarnings';
	requires 'Test::Returns', '0.05';
	requires 'Test::Without::Module';
	requires 'YAML::XS';
	recommends 'BSD::Resource';   # t/edge_cases.t skips the EMFILE subtest without it
	recommends 'CHI';   # t/integration.t skips the real-cache subtest without it
	recommends 'Test::Memory::Cycle';   # t/function.t skips without it
	recommends 'Test::Permissions', '0.001.4';   # t/edge_cases.t skips one subtest without it
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
