#!perl -w

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Most;
use Test::Needs { 'warnings::unused' => '0.04' };
use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);

# Loads every module so that a run with PERL5OPT=-Mwarnings::unused (the lint
# step in .github/workflows/perl-ci.yml) reports any unused variable in them.

my $lib = File::Spec->catdir($Bin, File::Spec->updir(), 'lib');
my @modules;
find(sub {
	return unless /\.pm\z/;
	my $rel = File::Spec->abs2rel($File::Find::name, $lib);
	$rel =~ s{\.pm\z}{};
	push @modules, join('::', File::Spec->splitdir($rel));
}, $lib);

use_ok($_) for grep { !/^Devel::/ } sort @modules;

done_testing();
