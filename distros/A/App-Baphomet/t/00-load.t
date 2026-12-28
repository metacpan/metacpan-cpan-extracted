#!perl
use 5.006;
use strict;
use warnings;
use Test::More;

my @modules = (
	'App::Baphomet',
	'App::Baphomet::Config',
	'App::Baphomet::Rule',
	'Log::Gate::ban_not_internal',
	'Log::Gate::banished',
	'Log::Gate::breadth',
	'Log::Gate::ban_var',
	'Log::Gate::detection_var',
	'Log::Gate::forgive',
	'Log::Gate::namtar_list',
	'Log::Gate::pressure',
	'Log::Gate::scored',
	'App::Baphomet::Rules',
	'App::Baphomet::Rules::SelfTest',
	'App::Baphomet::Galla',
	'App::Baphomet::ClayTablet',
	'App::Baphomet::ClayTablet::File',
	'App::Baphomet::ClayTablet::Redis',
	'App::Baphomet::App',
);

plan tests => scalar(@modules);

foreach my $module (@modules) {
	use_ok($module) || print "Bail out!\n";
}

diag("Testing App::Baphomet $App::Baphomet::VERSION, Perl $], $^X");
