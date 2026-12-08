#!/usr/bin/env perl

# Check that no imported functions are left in the CGI::Info namespace, where
# they would be callable as methods and shadow AUTOLOAD.
#
# This makes the same check as Test::CleanNamespaces, with one exception:
# Sub::Protected replaces each :Protected method with a wrapper compiled in
# the Sub::Protected package (Sub::Protected::__ANON__), so
# Test::CleanNamespaces reports every protected method as an import.  Those
# wrappers are allowed, but only for subs declared :Protected in the source.

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Most;
use Test::Needs qw(Package::Stash Sub::Identify);

use FindBin qw($Bin);
use File::Spec;

my $ns = 'CGI::Info';
my $source = File::Spec->catfile($Bin, File::Spec->updir(), 'lib', 'CGI', 'Info.pm');

require_ok($ns);

open(my $fh, '<', $source) or BAIL_OUT("$source: $!");
my %declared_protected;
while(my $line = <$fh>) {
	$declared_protected{$1} = 1 if($line =~ /^sub\s+(\w+)\s*:\s*Protected\b/);
}
close $fh;

my $symbols = Package::Stash->new($ns)->get_all_symbols('CODE');

my (%imports, %wrapped);
foreach my $name (keys %{$symbols}) {
	next if(($name eq 'import') || ($name eq 'unimport'));

	my $stash = Sub::Identify::stash_name($symbols->{$name});
	next if($stash eq $ns);

	my $fullname = Sub::Identify::sub_fullname($symbols->{$name});
	if(($fullname eq 'Sub::Protected::__ANON__') && $declared_protected{$name}) {
		$wrapped{$name} = 1;
		next;
	}
	$imports{$name} = $fullname;
}

ok(!keys(%imports), "$ns contains no imported functions")
	or diag(explain('remaining imports: ' => \%imports));

# Every :Protected sub should be a Sub::Protected wrapper; if not, the
# exemption above is out of step with how Sub::Protected works.
is_deeply([sort keys %wrapped], [sort keys %declared_protected],
	'exactly the :Protected subs are Sub::Protected wrappers');

done_testing();
