# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.10.0';

requires 'Carp';
requires 'Config::Auto';
requires 'Config::IniFiles';
requires 'CryptX', '0.062';   # 0.049 fixed GCM encrypt failures (empty string; no AAD); 0.062 fixed GCM tag verification
requires 'Cwd';
requires 'File::Basename';
requires 'File::Slurp';
requires 'File::Spec';
requires 'File::Temp';   # INI parsing of remote config strings
requires 'Getopt::Long';
requires 'Hash::Flatten', '0.05';   # earlier versions mishandle keys containing dots
requires 'Hash::Merge';
requires 'JSON::MaybeXS';
requires 'JSON::Parse';
requires 'MIME::Base64', '3.11';   # encode_base64url and decode_base64url; Perl 5.10 ships 3.08
requires 'Params::Get', '0.15';
requires 'Params::Validate::Strict', '0.44';
requires 'Pod::Usage';
requires 'Readonly';   # used at module load time for AES-256-GCM size constants
requires 'Scalar::Util';
requires 'Sys::Hostname';
requires 'TOML::Tiny' if $] >= 5.018;   # TOML::Tiny needs 5.18
requires 'XML::PP', '0.06';
requires 'YAML::XS', '0.80';   # _sanitize_yaml_values guards against !!perl/code in any version
recommends 'Config::General';   # Apache-style *.conf files

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';   # Minimum version for TEST_REQUIRES
};

on 'test' => sub {
	requires 'Errno';
	requires 'Fcntl';
	requires 'File::Glob';
	requires 'File::Path';
	requires 'File::stat';
	requires 'IPC::System::Simple';   # for scripts/generate_index
	requires 'POSIX';
	requires 'Test::DescribeMe';
	requires 'Test::Memory::Cycle';
	requires 'Test::Mockingbird', '0.15';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::Permissions', '0.001.4';
	requires 'Test::Returns', '0.05';
	requires 'Test::TempDir::Tiny';
	requires 'Test::Without::Module';
	requires 'autodie';
	recommends 'Config::General';   # t/config-general.t is skipped without it
	recommends 'Test::Permissions';   # probes whether chmod can revoke read access; t/extended_tests.t falls back to -r
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
