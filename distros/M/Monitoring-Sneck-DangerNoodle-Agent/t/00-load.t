#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;

my @modules = qw(
	Monitoring::Sneck::DangerNoodle::Agent
	System::Tasks::Type::sneck_fetch
	System::Tasks::Type::api_key_update
	System::Tasks::Type::cmdb_push
	Monitoring::Sneck::DangerNoodle::Agent::CMDB
	Monitoring::Sneck::DangerNoodle::Agent::Deploy
	Monitoring::Sneck::DangerNoodle::Agent::FatPack
	Monitoring::Sneck::DangerNoodle::Agent::RcFiles
	Monitoring::Sneck::DangerNoodle::Agent::Stream
	Monitoring::Sneck::DangerNoodle::Agent::Text
	Monitoring::Sneck::DangerNoodle::Agent::Inventory
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust
	Monitoring::Sneck::DangerNoodle::Agent::App
	Monitoring::Sneck::DangerNoodle::Agent::App::Command
	Monitoring::Sneck::DangerNoodle::Agent::App::Command::daemon
	Monitoring::Sneck::DangerNoodle::Agent::App::Command::inventory
	Monitoring::Sneck::DangerNoodle::Agent::App::Command::once
	Monitoring::Sneck::DangerNoodle::Agent::App::Command::register
	Monitoring::Sneck::DangerNoodle::Agent::App::Command::sneck
	Monitoring::Sneck::DangerNoodle::Agent::App::Command::status
);

plan tests => scalar(@modules);

foreach my $module (@modules) {
	use_ok($module) || print "Bail out!\n";
}

diag(
	"Testing Monitoring::Sneck::DangerNoodle::Agent $Monitoring::Sneck::DangerNoodle::Agent::VERSION, Perl $OLD_PERL_VERSION, $EXECUTABLE_NAME"
);
