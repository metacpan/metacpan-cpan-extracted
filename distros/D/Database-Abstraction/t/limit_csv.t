#!/usr/bin/env perl
# limit/offset must work through DBD::CSV, which cannot bind LIMIT ?
use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::Most;

BEGIN {
	package Database::limitcsv;
	use base 'Database::Abstraction';
}

my $dir = tempdir(CLEANUP => 1);
open my $fh, '>', "$dir/limitcsv.csv" or die;
print $fh "entry,Name\n", map { "e$_,n$_\n" } 1 .. 10;
close $fh;

for my $max (0, 1_000_000) {	# SQL path, slurp path
	my $db = Database::limitcsv->new(directory => $dir, sep_char => ',', max_slurp_size => $max);
	is(scalar @{$db->selectall_arrayref(limit => 3, sort_by => 'entry')}, 3, "limit ($max)");
	is(scalar @{$db->selectall_arrayref(limit => 3, offset => 9, sort_by => 'entry')}, 1, "limit+offset ($max)");
	my @r = $db->selectall_array(limit => 2);
	is(scalar @r, 2, "selectall_array limit ($max)");
	my $n = 0;
	$db->each_row(sub { $n++ }, limit => 4);
	is($n, 4, "each_row limit ($max)");
}

done_testing();
