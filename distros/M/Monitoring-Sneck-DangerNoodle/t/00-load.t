#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;

my @modules = qw(
	Monitoring::Sneck::DangerNoodle
	Monitoring::Sneck::DangerNoodle::ACL
	Monitoring::Sneck::DangerNoodle::App
	Monitoring::Sneck::DangerNoodle::Audit
	Monitoring::Sneck::DangerNoodle::App::Command
	Monitoring::Sneck::DangerNoodle::App::Command::acl
	Monitoring::Sneck::DangerNoodle::App::Command::cmdb
	Monitoring::Sneck::DangerNoodle::App::Command::completion
	Monitoring::Sneck::DangerNoodle::App::Command::compliance
	Monitoring::Sneck::DangerNoodle::App::Command::config
	Monitoring::Sneck::DangerNoodle::App::Command::cron
	Monitoring::Sneck::DangerNoodle::App::Command::evidence
	Monitoring::Sneck::DangerNoodle::App::Command::daemon
	Monitoring::Sneck::DangerNoodle::App::Command::extend
	Monitoring::Sneck::DangerNoodle::App::Command::group
	Monitoring::Sneck::DangerNoodle::App::Command::instance
	Monitoring::Sneck::DangerNoodle::App::Command::inventory
	Monitoring::Sneck::DangerNoodle::App::Command::job
	Monitoring::Sneck::DangerNoodle::App::Command::migrate
	Monitoring::Sneck::DangerNoodle::App::Command::package
	Monitoring::Sneck::DangerNoodle::App::Command::regkey
	Monitoring::Sneck::DangerNoodle::App::Command::secret
	Monitoring::Sneck::DangerNoodle::App::Command::slug
	Monitoring::Sneck::DangerNoodle::App::Command::sneck
	Monitoring::Sneck::DangerNoodle::App::Command::task
	Monitoring::Sneck::DangerNoodle::App::Command::template
	Monitoring::Sneck::DangerNoodle::App::Command::trust
	Monitoring::Sneck::DangerNoodle::App::Command::vuln
	Monitoring::Sneck::DangerNoodle::App::Command::vuln_exception
	Monitoring::Sneck::DangerNoodle::App::Command::waiver
	Monitoring::Sneck::DangerNoodle::App::Command::whoami
	Monitoring::Sneck::DangerNoodle::App::Named
	Monitoring::Sneck::DangerNoodle::Client
	Monitoring::Sneck::DangerNoodle::CMDB
	Monitoring::Sneck::DangerNoodle::Cron
	Monitoring::Sneck::DangerNoodle::Daemon
	Monitoring::Sneck::DangerNoodle::Evidence
	Monitoring::Sneck::DangerNoodle::Export
	Monitoring::Sneck::DangerNoodle::Inventory
	Monitoring::Sneck::DangerNoodle::InventoryTables
	Monitoring::Sneck::DangerNoodle::Sections
	Monitoring::Sneck::DangerNoodle::Jobs
	Monitoring::Sneck::DangerNoodle::Migrations
	Monitoring::Sneck::DangerNoodle::Names
	Monitoring::Sneck::DangerNoodle::Prune
	Monitoring::Sneck::DangerNoodle::RepoKeys
	Monitoring::Sneck::DangerNoodle::ManagedFiles
	Monitoring::Sneck::DangerNoodle::RepoJobs
	Monitoring::Sneck::DangerNoodle::SBOM
	Monitoring::Sneck::DangerNoodle::Secrets
	Monitoring::Sneck::DangerNoodle::Schema
	Monitoring::Sneck::DangerNoodle::Sneck
	Monitoring::Sneck::DangerNoodle::Syslog
	Monitoring::Sneck::DangerNoodle::Target
	Monitoring::Sneck::DangerNoodle::Templates
	Monitoring::Sneck::DangerNoodle::Version
	Monitoring::Sneck::DangerNoodle::VulnExceptions
	Monitoring::Sneck::DangerNoodle::Waivers
	Monitoring::Sneck::DangerNoodle::Web
	Monitoring::Sneck::DangerNoodle::Web::AccessLog
	Monitoring::Sneck::DangerNoodle::Web::Controller::Agent
	Monitoring::Sneck::DangerNoodle::YAML
);

plan tests => scalar(@modules);

foreach my $module (@modules) {
	use_ok($module) || print "Bail out!\n";
}

diag(
	"Testing Monitoring::Sneck::DangerNoodle $Monitoring::Sneck::DangerNoodle::VERSION, Perl $OLD_PERL_VERSION, $EXECUTABLE_NAME"
);
