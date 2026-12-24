#!perl -w

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Needs 'Test::Module::Used', 'CPAN::Meta';

my $meta_file = 'MYMETA.yml';

# Runtime prerequisites that the tests also load are already declared;
# don't ask for them to be repeated in TEST_REQUIRES
my @runtime = CPAN::Meta->load_file($meta_file)
	->effective_prereqs()
	->requirements_for('runtime', 'requires')
	->required_modules();

my $used = Test::Module::Used->new(
	meta_file => $meta_file,
	# Loaded by "use autodie qw(:all)", never by name
	exclude_in_requires => ['IPC::System::Simple'],
	# Declared in TEST_REQUIRES but loaded in ways this checker doesn't see
	exclude_in_build_requires => [
		# Loaded by the harnesses that t/fuzz.t generates
		qw(Data::Random Data::Random::String Data::Random::String::Matches Data::Random::Structure),
		'JSON::PP',	# Version pin for a dependency, see Makefile.PL
		'LWP::UserAgent',	# bin/testjson.pl
		# Loaded through Test::Needs
		qw(Package::Stash Sub::Identify Test::Compile Test::Script),
	],
);

# Loaded with a guarded require, only on Windows
$used->push_exclude_in_libdir('Win32');

$used->push_exclude_in_testdir(
	@runtime,
	# Optional: loaded through Test::Needs or a guarded require, the tests skip without them
	qw(CGI::IDS CGI::Untaint CHI Log::Any Log::Any::Adapter Log::Log4perl Test::DependentModules Test::NoShadow),
);

$used->ok();
