use strict;
use warnings;
use ExtUtils::MakeMaker;

# Test for broken smokers that don't set AUTOMATED_TESTING
if(my $reporter = $ENV{'PERL_CPAN_REPORTER_CONFIG'}) {
	if($reporter =~ /smoker/i) {
		warn 'AUTOMATED_TESTING added for you' if(!defined($ENV{'AUTOMATED_TESTING'}));
		$ENV{'AUTOMATED_TESTING'} = 1;
	}
}

my $dist = {
	COMPRESS => 'gzip -9f', # Compress tarball using gzip
	SUFFIX => 'gz',	# File suffix for tarball
};

if($^O eq 'darwin') {
	$dist->{'TAR'} = 'gtar';
}

WriteMakefile(
	NAME	 => 'Object::Configure',		# Name of the module
	VERSION_FROM => 'lib/Object/Configure.pm',	# Automatically fetch version from the module
	AUTHOR	=> 'Nigel Horne <njh@nigelhorne.com>',	# Author information
	ABSTRACT_FROM	=> 'lib/Object/Configure.pm',
	((defined($ExtUtils::MakeMaker::VERSION) && ($ExtUtils::MakeMaker::VERSION >= 6.3002))
		? ('LICENSE'=> 'gpl_2')
		: ()),
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => 6.64,	# Minimum version for TEST_REQUIRES
	}, PREREQ_PM => {			# Dependencies (with versions)
		'autodie' => 0,
		'Carp' => 0,
		'Config::Abstraction' => 0.38,
		'Cwd' => 0,
		'Digest::SHA' => 0,	# cache keys
		'File::Spec' => 0,
		'File::stat' => 0,
		'IPC::System::Simple' => 0,	# Needed by autodie's :system (via :all)
		'List::Util' => 1.33,	# any()
		'Log::Abstraction' => 0.41,
		'mro' => 0,
		'Params::Get' => 0.13,
		'POSIX' => 0,
		'Readonly' => 0,
		'Return::Set' => 0,
		'Scalar::Util' => 0,
		'Storable' => 0,	# dclone of cached settings
		'Time::HiRes' => 0,
	}, TEST_REQUIRES => {
		'Config' => 0,	# t/integration.t and t/transition.t: $Config{path_sep}
		'Errno' => 0,
		'File::Temp' => 0,
		'IO::Handle' => 0,
		'Test::DescribeMe' => 0,
		'Test::Exception' => 0,
		'Test::Mockingbird' => 0.10,
		'Test::Mockingbird::TimeTravel' => 0,	# ships with Test::Mockingbird (since 0.08)
		'Test::More' => 0,
		'Test::Most' => 0,
		'Test::Needs' => 0,
		'Test::NoWarnings' => 0,
		'Test::Returns' => 0,
		'Test::Without::Module' => 0,
		'YAML::XS' => 0,
	}, dist => $dist,
	clean	 => { FILES => 'Object-Configure-*', },
	META_MERGE => {	# https://perldoc.perl.org/CPAN::Meta::Spec
		'meta-spec' => { version => 2 },
		no_index => {
			package => [ 'Object::Configure::_Usr1Chain' ],	# internal guard class
		},
		prereqs => {
			runtime => {
				recommends => {
					'Config::Abstraction' => 0.44,	# hot reload refreshes kept parsers with reload()
				},
			},
			test => {
				recommends => {
					'Test::Memory::Cycle' => 0,	# t/function.t skips without it
					'BSD::Resource' => 0,	# t/edge_cases.t skips the EMFILE subtest without it
					'CHI' => 0,	# t/integration.t skips the real-cache subtest without it
					'Test::Permissions' => 0,	# t/edge_cases.t skips one subtest without it
				},
			},
		},
		resources => {
			homepage => 'https://metacpan.org/pod/Object::Configure',
			repository => {
				repository => 'https://github.com/nigelhorne/Object-Configure',
				type => 'git',
				url => 'git://github.com/nigelhorne/Object-Configure.git',
				web => 'https://github.com/nigelhorne/Object-Configure'
			}, bugtracker => {
				mailto => 'bug-Object-Configure@rt.cpan.org',
				url => 'https://rt.cpan.org/Public/Dist/Display.html?Name=Object-Configure',
				web => 'https://rt.cpan.org/Public/Dist/Display.html?Name=Object-Configure',
				# url => 'https://github.com/nigelhorne/Object-Configure/issues',
				# web => 'https://github.com/nigelhorne/Object-Configure/issues'
			}
		},
	},
	MIN_PERL_VERSION => '5.026'	# Log::Abstraction and Params::Validate::Strict need 5.26
);
