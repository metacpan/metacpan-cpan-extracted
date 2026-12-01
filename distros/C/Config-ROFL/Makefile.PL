use inc::Module::Install;
use strict;
use warnings;

name 'Config-ROFL';
abstract 'Yet another config module';
author q{Nicolas Mendoza <mendoza@pvv.ntnu.no>};
license 'restrictive';
repository 'https://github.com/nicomen/config-rofl';
bugtracker 'https://github.com/nicomen/config-rofl/issues';
version_from 'lib/Config/ROFL.pm';
perl_version '5.010';

configure_requires 'Module::Install';

build_requires 'Test::More';

requires 'Cwd';
requires 'Carp';
requires 'Config::General';
requires 'Cpanel::JSON::XS' => '4.04';
requires 'Config::ZOMG';
requires 'Config::Any' => '0.33';
requires 'Data::Rmap';
requires 'File::Share' => '0.27';
requires 'File::Spec';
requires 'List::Util' => '1.33';    # 1.33 needed for 'any'
requires 'Moo';
requires 'MooX::Singleton';
requires 'namespace::clean';
requires 'Path::Tiny';
requires 'Types::Standard';
requires 'YAML::XS';

test_requires 'File::Share';
test_requires 'Test::More';
test_requires 'Test::Output';

auto_install;

WriteAll;

