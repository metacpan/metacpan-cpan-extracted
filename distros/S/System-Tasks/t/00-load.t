#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;

my @modules = qw(
	System::Tasks::Confirm
	System::Tasks
	System::Tasks::Type::ansible
	System::Tasks::Type::bmc_config
	System::Tasks::Type::boot_config
	System::Tasks::Type::ensure
	System::Tasks::Type::files_deploy
	System::Tasks::Type::gen_config
	System::Tasks::Type::inventory
	System::Tasks::Type::locale_config
	System::Tasks::Type::multi
	System::Tasks::Type::network_config
	System::Tasks::Type::package_config
	System::Tasks::Type::package
	System::Tasks::Type::package_upgrade
	System::Tasks::Type::reboot
	System::Tasks::Type::repo_config
	System::Tasks::Type::repo
	System::Tasks::Type::script
	System::Tasks::Type::service_config
	System::Tasks::Type::service
	System::Tasks::Type::shell
	System::Tasks::Type::user_config
	System::Tasks::UnitConfig
);

plan tests => scalar(@modules);

foreach my $module (@modules) {
	use_ok($module) || print "Bail out!\n";
}

diag("Testing System::Tasks $System::Tasks::VERSION, Perl $OLD_PERL_VERSION, $EXECUTABLE_NAME");
