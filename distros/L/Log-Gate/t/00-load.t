#!perl
use 5.006;
use strict;
use warnings;
use Test::More;

my @modules = (
	'Log::Gate',
	'Log::Gate::Correlation',
	'Log::Gate::IP',
	'Log::Gate::Marks',
	'Log::Gate::Predicate',
	'Log::Gate::Primitives',
	'Log::Gate::Rule',
	'Log::Gate::Shape',
	'Log::Gate::Tokens',
	'Log::Gate::Tracks',
	'Log::Gate::account',
	'Log::Gate::active_time',
	'Log::Gate::address',
	'Log::Gate::after',
	'Log::Gate::asn',
	'Log::Gate::beacon',
	'Log::Gate::capture',
	'Log::Gate::capture_regexp',
	'Log::Gate::concurrent',
	'Log::Gate::condition',
	'Log::Gate::country',
	'Log::Gate::daemons',
	'Log::Gate::digest',
	'Log::Gate::dnsbl',
	'Log::Gate::epoch',
	'Log::Gate::extract',
	'Log::Gate::forwarded',
	'Log::Gate::fresh',
	'Log::Gate::gate',
	'Log::Gate::ignore',
	'Log::Gate::ignore_regexp',
	'Log::Gate::key',
	'Log::Gate::keywords',
	'Log::Gate::level',
	'Log::Gate::limit',
	'Log::Gate::mark',
	'Log::Gate::marked',
	'Log::Gate::match',
	'Log::Gate::message_json',
	'Log::Gate::message_regexp',
	'Log::Gate::method',
	'Log::Gate::module',
	'Log::Gate::mungers',
	'Log::Gate::network',
	'Log::Gate::normalize',
	'Log::Gate::not_marked',
	'Log::Gate::not_tracked',
	'Log::Gate::novel',
	'Log::Gate::reverse_dns',
	'Log::Gate::sample',
	'Log::Gate::sequence',
	'Log::Gate::stages',
	'Log::Gate::startup',
	'Log::Gate::status',
	'Log::Gate::sum',
	'Log::Gate::track',
	'Log::Gate::tracked',
	'Log::Gate::travel',
	'Log::Gate::unmark',
	'Log::Gate::weigh',
);

plan tests => scalar(@modules);

foreach my $module (@modules) {
	use_ok($module) || print "Bail out!\n";
}

diag("Testing Log::Gate $Log::Gate::VERSION, Perl $], $^X");
