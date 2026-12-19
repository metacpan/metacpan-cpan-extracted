use strict;
use warnings;
use ExtUtils::MakeMaker;

my $dist = {
	COMPRESS => 'gzip -9f',	# Compress tarball using gzip
	SUFFIX => 'gz',	# File suffix for tarball
};

if($^O eq 'darwin') {
	$dist->{'TAR'} = 'gtar';
}

WriteMakefile(
	NAME => 'App::Test::Generator',
	VERSION_FROM => 'lib/App/Test/Generator.pm',
	ABSTRACT_FROM => 'lib/App/Test/Generator.pm',
	AUTHOR => 'Nigel Horne <njh@nigelhorne.com>',
	((defined($ExtUtils::MakeMaker::VERSION) && ($ExtUtils::MakeMaker::VERSION >= 6.3002))
		? ('LICENSE'=> 'gpl_2')
		: ()),
	EXE_FILES => [
		'bin/test-generator-mutate',
		'bin/benchmark-generator',
		'bin/deploy-workflows',
		'bin/fuzz-harness-generator',
		'bin/extract-schemas',
		'bin/test-generator-index',
		'bin/generate-test-dashboard',
		'bin/instrument-modules',
		'bin/pod-example-tester',
		'bin/run-all-fuzz',
	], MIN_PERL_VERSION => '5.036',
	# Test::Most, Test::Exception, Test::Returns, Test::LectroTest(::Compat),
	# Return::Set and the Data::Random* modules are runtime prerequisites, not
	# test ones: the harnesses that fuzz-harness-generator writes load them
	PREREQ_PM => {
		'autodie' => 0,
		'Carp' => 0,
		'Config' => 0,
		'Config::Abstraction' => 0.46,
		'Cwd' => 0,
		'Data::Dumper' => 0,
		'Data::Random' => 0,
		'Data::Random::String' => 0,
		'Data::Random::String::Matches' => 0.06,
		'Data::Random::Structure' => 0,
		'Data::Section::Simple' => 0,
		'Encode' => 0,
		'Exporter' => 0,
		'Fcntl' => 0,
		'File::Basename' => 0,
		'File::Copy::Recursive' => 0,
		'File::Find' => 0,
		'File::Glob' => 0,
		'File::Path' => 0,
		'File::Slurp' => 0,
		'File::Spec' => 0,
		'File::stat' => 0,
		'File::Temp' => 0,
		'FindBin' => 0,
		'Getopt::Long' => 0,
		'HTML::Entities' => 0,
		'HTTP::Tiny' => 0,
		'IPC::Open3' => 0,
		'IPC::Run3' => 0,
		'IPC::System::Simple' => 0,
		'JSON::MaybeXS' => 0,
		'JSON::PP' => 0,
		'List::Util' => 0,
		'Module::Load::Conditional' => 0,
		'Params::Get' => 0.18,
		'Params::Validate::Strict' => 0.44,
		'Pod::Simple' => 0,
		'Pod::Simple::Text' => 0,
		'Pod::Usage' => 0,
		'POSIX' => 0,
		'PPI' => 0,
		'Readonly' => 0,
		'Readonly::Values::Boolean' => 0,
		'Return::Set' => 0.06,
		'Safe' => 0,
		'Scalar::Util' => 0,
		'Storable' => 0,
		'Symbol' => 0,
		'Template' => 0,
		'Test::Exception' => 0,
		'Test::LectroTest' => 0,
		'Test::LectroTest::Compat' => 0,
		'Test::Most' => 0,
		'Test::Returns' => 0.03,
		'Text::Balanced' => 0,
		'Time::HiRes' => 0,
		'Unicode::GCString' => 0,
		'Unicode::Normalize' => 0,
		'URI' => 0,
		'URI::Escape' => 0,
		'UUID::Tiny' => 0,
		'WWW::RT::CPAN' => 0,
		'YAML::XS' => 0
	}, TEST_REQUIRES => {
		'Capture::Tiny' => 0,
		'Errno' => 0,
		'File::Copy' => 0,
		'Test::DescribeMe' => 0,
		'Test::Memory::Cycle' => 0,
		'Test::Mockingbird' => 0.15,
		'Test::Needs' => 0,
		'Test::Permissions' => '0.001.4',
		'Test::Which' => 0,
		'Test::Without::Module' => 0,
	}, dist => $dist,
	clean	 => { FILES => 'App-Test-Generator-*' },
	META_MERGE => {
		'meta-spec' => { version => 2 },
		optional_features => {
			coverage_guided_fuzzing => {
				description => 'Coverage-guided corpus pruning in CoverageGuidedFuzzer',
				prereqs => { runtime => { recommends => { 'Devel::Cover' => '1.51' } } },
			},
			type_params_extraction => {
				description => 'Accurate schema extraction from Type::Params signatures in SchemaExtractor',
				prereqs => { runtime => { recommends => {
					'Type::Params'   => 0,
					'Types::Common'  => 0,
					'BSD::Resource'  => 0,
				} } },
			},
		},
		no_index => { directory => [ 'doc' ] },
		resources => {
			homepage => 'https://metacpan.org/pod/App::Test::Generator',
			repository => {
				repository => 'https://github.com/nigelhorne/App-Test-Generator',
				type => 'git',
				url => 'git://github.com/nigelhorne/App-Test-Generator.git',
				web => 'https://github.com/nigelhorne/App-Test-Generator',
				# license => 'http://dev.perl.org/licenses/',
			}, bugtracker => {
				web => 'https://github.com/nigelhorne/App-Test-Generator/issues',
			}
		},
	},
);
