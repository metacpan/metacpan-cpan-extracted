#!/usr/bin/env perl

# column_names on a delimited file with no header row.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
use Test::Needs qw(DBI DBD::CSV);

{
	package Database::nohdr;
	use base 'Database::Abstraction';
}

my $dir = tempdir(CLEANUP => 1);
open(my $fh, '>', File::Spec->catfile($dir, 'nohdr.csv')) or die $!;
print $fh "alice,10\nbob,20\n";
close $fh;

my $db = Database::nohdr->new(
	directory => $dir, sep_char => ',', no_entry => 1,
	column_names => ['Who', 'Score'],
);
is($db->count(), 2, 'both rows are data');
my $rows = $db->selectall_arrayref(Who => 'bob');
is(scalar(@{$rows}), 1, 'criteria use the supplied name');
is($rows->[0]{'Score'}, 20, 'value read under the supplied name');

throws_ok { Database::nohdr->new(directory => $dir, column_names => 'x') } qr/must be an arrayref/, 'not an arrayref';
throws_ok { Database::nohdr->new(directory => $dir, column_names => ['a', undef]) } qr/non-empty strings/, 'undef entry';

done_testing();
