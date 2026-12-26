#!perl
use 5.006;
use strict;
use warnings;
use Test::More;

my @modules = (
	'Log::Parser',
	'Log::Parser::ApacheError',
	'Log::Parser::BSDSyslog',
	'Log::Parser::HTTPAccess',
	'Log::Parser::IETFSyslog',
	'Log::Parser::Journal',
	'Log::Parser::JSON',
	'Log::Parser::JSONSyslog',
	'Log::Parser::NginxError',
	'Log::Parser::Raw',
	'Log::Parser::Syslog',
);

plan tests => scalar(@modules);

foreach my $module (@modules) {
	use_ok($module) || print "Bail out!\n";
}

diag("Testing Log::Parser $Log::Parser::VERSION, Perl $], $^X");
