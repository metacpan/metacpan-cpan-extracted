#!/usr/bin/env perl

# Zipped CSV backend: <name>.csv.zip / <name>.db.zip (first member is read)

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
use Test::Needs qw(Text::xSV::Slurp IO::Compress::Zip IO::Uncompress::Unzip);

{
	package Database::zipped;
	use parent 'Database::Abstraction';
}

my $csv = "entry,name\none,Alice\ntwo,Bob\n";

for my $ext (qw(csv.zip db.zip)) {
	subtest $ext => sub {
		my $dir = tempdir(CLEANUP => 1);
		my $zip = File::Spec->catfile($dir, "zipped.$ext");
		IO::Compress::Zip::zip(\$csv => $zip, Name => 'whatever.csv')
			or BAIL_OUT("cannot create $zip: $IO::Compress::Zip::ZipError");

		my $db = Database::zipped->new(directory => $dir, sep_char => ',');
		is($db->count(), 2, 'count');
		is($db->fetchrow_hashref(entry => 'two')->{'name'}, 'Bob', 'fetchrow_hashref');
		is(scalar(@{$db->selectall_arrayref()}), 2, 'selectall_arrayref');
		my $tmp = $db->{'_zip_tmpdir'}->dirname();
		ok(-d $tmp, 'temp dir held while open');
		undef $db;
		ok(!-d $tmp, 'temp dir removed on DESTROY');
	};
}

subtest 'xlsx.zip' => sub {
	test_needs 'Excel::Writer::XLSX', 'Spreadsheet::ParseXLSX';
	my $dir = tempdir(CLEANUP => 1);
	my $xlsx = File::Spec->catfile($dir, 'book.xlsx');
	my $wb = Excel::Writer::XLSX->new($xlsx);
	my $ws = $wb->add_worksheet('Sheet1');
	$ws->write_row(0, 0, [qw(entry name)]);
	$ws->write_row(1, 0, [qw(one Alice)]);
	$ws->write_row(2, 0, [qw(two Bob)]);
	$wb->close();

	my $zdir = tempdir(CLEANUP => 1);
	my $zip = File::Spec->catfile($zdir, 'zipped.xlsx.zip');
	IO::Compress::Zip::zip($xlsx => $zip, Name => 'readme.txt')
		or BAIL_OUT($IO::Compress::Zip::ZipError);
	# Put a decoy first, then the workbook, to prove member selection
	my $z = IO::Compress::Zip->new($zip, Name => 'readme.txt');
	$z->print('decoy');
	$z->newStream(Name => 'book.xlsx');
	open(my $in, '<:raw', $xlsx);
	local $/;
	$z->print(scalar <$in>);
	$z->close();

	my $db = Database::zipped->new(directory => $zdir);
	is($db->count(), 2, 'count');
	is($db->fetchrow_hashref(entry => 'two')->{'name'}, 'Bob', 'fetchrow_hashref');
	is($db->{'type'}, 'XLSX', 'type');
	my $tmp = $db->{'_zip_tmpdir'}->dirname();
	undef $db;
	ok(!-d $tmp, 'temp dir removed on DESTROY');

	my $nodir = tempdir(CLEANUP => 1);
	IO::Compress::Zip::zip(\'x' => File::Spec->catfile($nodir, 'zipped.xlsx.zip'), Name => 'a.txt');
	dies_ok { Database::zipped->new(directory => $nodir)->count() } 'no .xlsx member croaks';
};

subtest 'plain .zip, any stem' => sub {
	my $dir = tempdir(CLEANUP => 1);
	# decoy first, then the data; stem of the zip differs from the class name
	my $zip = File::Spec->catfile($dir, 'Overview_2026-12-20_x.zip');
	my $z = IO::Compress::Zip->new($zip, Name => 'readme.txt');
	$z->print('decoy');
	$z->newStream(Name => 'inner/Whatever.CSV');
	$z->print($csv);
	$z->close();

	# Older IO::Compress::Zip releases (core Perl <= 5.30) can write both
	# members with the first one's name, which would make the decoy the data.
	# Check what was written and skip when the writer, not the module, is at fault.
	{
		my $u = IO::Uncompress::Unzip->new($zip, Transparent => 0, MultiStream => 0);
		my @names;
		my $st = 1;
		while($u && $st > 0) {
			push @names, $u->getHeaderInfo()->{'Name'};
			$st = $u->nextStream();
		}
		if(join('|', @names) ne 'readme.txt|inner/Whatever.CSV') {
			diag("IO::Compress::Zip $IO::Compress::Zip::VERSION wrote members: @names");
			plan skip_all => 'IO::Compress::Zip newStream does not name members correctly';
		}
	}

	my $db = Database::zipped->new(directory => $dir, sep_char => ',', filename => 'Overview_2026-12-20_x.zip');
	is($db->count(), 2, 'explicit filename => *.zip');
	is($db->fetchrow_hashref(entry => 'one')->{'name'}, 'Alice', 'row');
	my $tmp = $db->{'_zip_tmpdir'}->dirname();
	ok(-d $tmp, 'temp dir exists while open');
	undef $db;
	ok(!-d $tmp, 'temp dir removed on DESTROY');

	my $dir2 = tempdir(CLEANUP => 1);
	rename($zip, File::Spec->catfile($dir2, 'zipped.zip'));
	$db = Database::zipped->new(directory => $dir2, sep_char => ',');
	is($db->count(), 2, '<name>.zip probe');

	my $dir3 = tempdir(CLEANUP => 1);
	IO::Compress::Zip::zip(\'x' => File::Spec->catfile($dir3, 'zipped.zip'), Name => 'a.txt');
	dies_ok { Database::zipped->new(directory => $dir3)->count() } 'no usable member croaks';
};

subtest 'max_zip_size' => sub {
	my $dir = tempdir(CLEANUP => 1);
	IO::Compress::Zip::zip(\$csv => File::Spec->catfile($dir, 'zipped.csv.zip'), Name => 'a.csv');

	my $db = Database::zipped->new(directory => $dir, sep_char => ',', max_zip_size => 10);
	throws_ok { $db->count() } qr/expands to more than 10 bytes/, 'member over the limit croaks';

	$db = Database::zipped->new(directory => $dir, sep_char => ',', max_zip_size => length($csv));
	is($db->count(), 2, 'member exactly at the limit is read');

	$db = Database::zipped->new(directory => $dir, sep_char => ',', max_zip_size => 'lots');
	throws_ok { $db->count() } qr/max_zip_size must be a non-negative integer/, 'invalid limit croaks';
};

subtest 'an un-zipped file wins over a zip' => sub {
	my $dir = tempdir(CLEANUP => 1);
	IO::Compress::Zip::zip(\$csv => File::Spec->catfile($dir, 'zipped.zip'), Name => 'a.csv');
	open(my $fh, '>', File::Spec->catfile($dir, 'zipped.csv'));
	print $fh "entry,name\nonly,One\n";
	close $fh;
	my $db = Database::zipped->new(directory => $dir, sep_char => ',');
	is($db->count(), 1, 'zipped.csv read, zipped.zip ignored');
	ok(!defined($db->{'_zip_tmpdir'}), 'nothing extracted');
};

subtest 'archives made by the zip command' => sub {
	my ($zip) = grep { -x $_ } map { File::Spec->catfile($_, 'zip') } File::Spec->path();
	plan skip_all => 'zip command not available' unless $zip;

	my $work = tempdir(CLEANUP => 1);
	my $data = File::Spec->catfile($work, 'data.csv');
	open(my $fh, '>', $data);
	print $fh $csv;
	close $fh;

	my %cases = (
		'plain' => [$zip, '-q', '-j'],
		'zip64' => [$zip, '-q', '-j', '-fz'],
	);
	for my $case (sort keys %cases) {
		my $dir = tempdir(CLEANUP => 1);
		my $out = File::Spec->catfile($dir, 'zipped.zip');
		system(@{$cases{$case}}, $out, $data) == 0 or BAIL_OUT("zip failed for $case");
		my $db = Database::zipped->new(directory => $dir, sep_char => ',');
		is($db->count(), 2, "$case archive");
	}

	# Streamed archive: sizes follow the data (data descriptor), as from "zip - file"
	my $dir = tempdir(CLEANUP => 1);
	my $out = File::Spec->catfile($dir, 'zipped.zip');
	system("cd '$work' && '$zip' -q - data.csv > '$out'") == 0 or BAIL_OUT('streamed zip failed');
	my $db = Database::zipped->new(directory => $dir, sep_char => ',');
	is($db->count(), 2, 'streamed archive (data descriptor)');

	# A directory entry before the member must not be taken as the data
	my $dir2 = tempdir(CLEANUP => 1);
	mkdir(File::Spec->catdir($work, 'sub'));
	rename($data, File::Spec->catfile($work, 'sub', 'data.csv'));
	my $out2 = File::Spec->catfile($dir2, 'zipped.csv.zip');
	system("cd '$work' && '$zip' -q -r '$out2' sub") == 0 or BAIL_OUT('zip -r failed');
	$db = Database::zipped->new(directory => $dir2, sep_char => ',');
	is($db->count(), 2, 'directory entry skipped in .csv.zip');
};

subtest 'corrupt zip croaks' => sub {
	my $dir = tempdir(CLEANUP => 1);
	open(my $fh, '>', File::Spec->catfile($dir, 'zipped.csv.zip'));
	print $fh 'not a zip file';
	close $fh;
	my $db = Database::zipped->new(directory => $dir, sep_char => ',');
	dies_ok { $db->count() } 'dies on unreadable archive';
};

done_testing();
