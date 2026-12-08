# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.026';

requires 'Carp';
requires 'Cwd';
requires 'File::Basename';
requires 'File::Spec', '3.4';
requires 'HTTP::BrowserDetect', '3.10';   # Include bingbot
requires 'IPC::System::Simple';   # Needed by "use autodie qw(:all)"
requires 'JSON::MaybeXS';
requires 'Log::Abstraction', '0.10';
requires 'Net::CIDR';
requires 'Object::Configure', '0.19';
requires 'Params::Get', '0.13';
requires 'Params::Validate::Strict', '0.40';
requires 'Readonly';
requires 'Return::Set';
requires 'Scalar::Util';
requires 'Socket';
requires 'String::Clean::XSS';
requires 'Sub::Protected';
requires 'Sys::Hostname';
requires 'Sys::Path';
requires 'URI::Heuristic';
requires 'autodie';
requires 'boolean';
requires 'namespace::clean';

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';   # Minimum version for TEST_REQUIRES
};

on 'test' => sub {
	requires 'Config';
	requires 'Data::Dumper';
	requires 'Data::Random';
	requires 'Data::Random::String';
	requires 'Data::Random::String::Matches';
	requires 'Data::Random::Structure';
	requires 'Encode';
	requires 'Errno';
	requires 'File::Find';
	requires 'File::Path';
	requires 'File::Temp';
	requires 'FindBin';
	requires 'IO::Interactive';
	requires 'IPC::Run3';
	requires 'JSON::PP', '4.02';   # Fix http://www.cpantesters.org/cpan/report/78a1401c-42de-11e9-bf31-80c71e9d5857
	requires 'LWP::UserAgent';
	requires 'POSIX';
	requires 'Package::Stash';
	requires 'Sub::Identify';
	requires 'Taint::Runtime';
	requires 'Test::Carp';
	requires 'Test::Compile';
	requires 'Test::DescribeMe';
	requires 'Test::Log::Abstraction';
	requires 'Test::Memory::Cycle';
	requires 'Test::Mockingbird', '0.08';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::NoWarnings';
	requires 'Test::RequiresInternet';
	requires 'Test::Returns';
	requires 'Test::Script', '1.12';
	requires 'Test::Which';
	requires 'Tie::Filehandle::Preempt::Stdin';
	requires 'YAML::XS';
	requires 'strict';
	requires 'warnings';
	recommends 'CHI';   # Optional: t/is_robot.t, t/is_search.t
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
