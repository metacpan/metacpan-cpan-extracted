# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.010001';

requires 'Carp';
requires 'DBD::SQLite', '1.70';
requires 'DBI';
requires 'Database::Abstraction', '0.57';
requires 'File::Spec';
requires 'File::Temp';
requires 'List::Util', '1.33';
requires 'Log::Abstraction', '0.33';
requires 'Object::Configure';
requires 'Params::Get', '0.13';
requires 'Params::Validate::Strict', '0.40';
requires 'Readonly', '2.00';
requires 'Scalar::Util';
requires 'Sub::Protected';
requires 'autodie';
requires 'version';
recommends 'DBD::Excel', '0.06';
recommends 'Database::Abstraction', '0.59';
recommends 'Excel::Writer::XLSX', '1.09';
recommends 'JSON::MaybeXS';
recommends 'threads';

on 'test' => sub {
	requires 'DBD::CSV';
	requires 'Test::DescribeMe';
	requires 'Test::Exception';
	requires 'Test::Memory::Cycle';
	requires 'Test::Mockingbird', '0.13';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::NoWarnings';
	requires 'Test::Returns', '0.04';
	requires 'Test::Warn';
	requires 'Test::Without::Module';
	requires 'Text::xSV::Slurp';
	recommends 'AmberDB';
	recommends 'App::Test::Generator', '0.46';
	recommends 'DB_File';
	recommends 'IPC::Run3';
	recommends 'Test::Which';
	recommends 'YAML::XS';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::EOF';
	requires 'Test::EOL';
};
