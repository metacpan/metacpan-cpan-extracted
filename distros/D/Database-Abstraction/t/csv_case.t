#!/usr/bin/env perl
# Column-name case must be the same whether a CSV is slurped or read via DBD::CSV.
use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::Most;

BEGIN {
	package Database::csvcase;
	use base 'Database::Abstraction';
}

my $dir = tempdir(CLEANUP => 1);
open my $fh, '>', "$dir/csvcase.csv" or die;
print $fh "entry,IP,Mixed_Case,Error\n1,1.2.3.4,a,x\n2,5.6.7.8,b,y\n";
close $fh;

my %seen;
for my $max (0, 1_000_000) {	# SQL path, slurp path
	my $db = Database::csvcase->new(directory => $dir, sep_char => ',', max_slurp_size => $max);
	is_deeply($db->columns(), [sort qw(entry IP Mixed_Case Error)], "columns keep header case ($max)");
	my $rows = $db->selectall_arrayref();
	is_deeply([sort keys %{$rows->[0]}], [sort qw(entry IP Mixed_Case Error)], "row keys keep header case ($max)");
	my $row = $db->fetchrow_hashref(entry => 2);
	is($row->{'IP'}, '5.6.7.8', "fetchrow_hashref ($max)");
	is($db->selectall_arrayref(IP => '1.2.3.4')->[0]{'Mixed_Case'}, 'a', "criteria on mixed-case column ($max)");
	is(scalar($db->query()->all()->[0]{'IP'}), '1.2.3.4', "query builder ($max)");
}

done_testing();
