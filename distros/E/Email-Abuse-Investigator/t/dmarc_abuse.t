#!/usr/bin/env perl
# t/dmarc_abuse.t -- black-box tests for bin/dmarc_abuse
#
# The exit status is half of what the programme is for, so each case runs it as
# a program and reads its status, its output and the files it wrote.  The one
# network-touching method is replaced in the child before the script runs, so no
# test makes a WHOIS lookup.

use strict;
use warnings;

use File::Basename qw(basename dirname);
use File::Copy qw(copy);
use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;

my $HERE = dirname(File::Spec->rel2abs($0));
my $ROOT = File::Spec->catdir($HERE, File::Spec->updir());
my $SCRIPT = File::Spec->catfile($ROOT, 'bin', 'dmarc_abuse');
my $LIB    = File::Spec->catdir($ROOT, 'lib');
my $CONF   = File::Spec->catdir($HERE, 'conf', 'dmarc');

my $FORGED = File::Spec->catfile($CONF, 'bandsman-forgeries.xml');
my $CLEAN  = File::Spec->catfile($CONF, 'google-clean.xml');

BAIL_OUT("Cannot find $SCRIPT") unless(-r $SCRIPT);

my $OURS    = '67.205.23.146,34.201.186.177';
my $CONTACT = 'alerts@bandsman.co.uk';

my $TMP = tempdir(CLEANUP => 1);

# The six DigitalOcean addresses of the 12 December report, and the two others.
my @DIGITALOCEAN = qw(64.227.112.18 167.99.176.209 159.223.238.217 157.230.88.49 134.209.124.108 143.198.103.106);

sub slurp {
	my ($path) = @_;

	open(my $fh, '<:raw', $path) or return '';
	local $/;
	my $bytes = <$fh>;
	close($fh);

	return $bytes // '';
}

sub write_file {
	my ($path, $text) = @_;

	open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} $text;
	close($fh) or die "Cannot close $path: $!";

	return $path;
}

# A directory holding one report, under the name the programme will read.
sub report_dir {
	my ($name, $fixture) = @_;

	my $dir = File::Spec->catdir($TMP, $name);
	mkdir($dir) or die "Cannot mkdir $dir: $!";
	copy($fixture, File::Spec->catfile($dir, basename($fixture)))
		or die "Cannot copy $fixture: $!";

	return $dir;
}

# The contacts that WHOIS would give, so the run is offline and repeatable.
my $MAP = write_file(
	File::Spec->catfile($TMP, 'contacts.tsv'),
	join('', map { "$_\tabuse\@digitalocean.com\tDigitalOcean\n" } @DIGITALOCEAN)
	. "124.243.185.192\tabuse\@huawei.com\tHuawei Cloud\n"
	. "202.131.237.181\t\tMobinet LLC\n",
);

# The programme is run by a small runner, not by exec alone: the runner loads
# the class, replaces the one method that uses the network, and then runs the
# script in the same process.  An exec would lose the replacement.
my $RUNNER = File::Spec->catfile($TMP, 'offline-runner.pl');
write_file($RUNNER, <<'RUNNER');
use strict;
use warnings;

my ($map_file, $script, @args) = @ARGV;

use Email::Abuse::Investigator::DMARC;

my %map;
open(my $map, '<', $map_file) or die "Cannot read $map_file: $!";
while(my $line = <$map>) {
	chomp($line);
	next unless(length($line));
	my ($ip, $abuse, $org) = split(/\t/, $line);
	$map{$ip} = { 'org' => $org, 'abuse' => $abuse, 'country' => 'US', 'rdns' => '' };
}
close($map);

{
	no warnings 'redefine';
	local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
		my ($self, $ip) = @_;
		return $map{$ip};
	};
	$0 = $script;
	@ARGV = @args;
	do $script;
}

die "the script returned without exiting: " . ($@ || $!) . "\n";
RUNNER

# Run the programme, return (exit status, stdout, stderr).  Output goes to files
# so that a child writing more than a pipe buffer cannot deadlock the test.
sub run_script {
	my $env = (ref($_[0]) eq 'HASH') ? shift : {};
	my (@args) = @_;

	my $out = File::Spec->catfile($TMP, 'stdout.txt');
	my $err = File::Spec->catfile($TMP, 'stderr.txt');

	my $pid = fork();
	die "fork: $!" unless(defined($pid));

	if(!$pid) {
		open(STDOUT, '>', $out) or exit 127;
		open(STDERR, '>', $err) or exit 127;
		delete $ENV{'DMARC_EXPECTED'};
		delete $ENV{'DMARC_DIR'};
		delete $ENV{'DMARC_CONTACT'};
		$ENV{$_} = $env->{$_} foreach(keys %{$env});
		exec($^X, "-I$LIB", $RUNNER, $MAP, $SCRIPT, @args) or exit 127;
	}

	waitpid($pid, 0);

	# Windows writes \r\n to a text-mode handle; the tests compare with \n.
	my ($stdout, $stderr) = (slurp($out), slurp($err));
	s/\r\n/\n/g for $stdout, $stderr;

	return ($? >> 8, $stdout, $stderr);
}

subtest 'a report with no forgery exits 0 and writes nothing' => sub {
	my $dir = report_dir('clean', $CLEAN);
	my $out = File::Spec->catdir($TMP, 'clean-out');

	my ($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--out' => $out,
		'--contact' => $CONTACT, '--xarf' => 'v3',
	);

	is($status, 0, 'exit status 0');
	like($stdout, qr/1 report\(s\) read/, 'the report was read');
	like($stdout, qr/No forgery found/, 'and it says so');
	unlike($stdout, qr/Wrote \d+ X-ARF/, 'no X-ARF files are written');
	ok(!-d File::Spec->catdir($out, 'v3'), 'and no v3 directory is made');
	is($stderr, '', 'nothing on stderr');
};

subtest 'a forgery exits 1 and writes one file for each address' => sub {
	my $dir = report_dir('forged', $FORGED);
	my $out = File::Spec->catdir($TMP, 'forged-out');

	my ($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--out' => $out,
		'--contact' => $CONTACT, '--xarf' => 'v3',
	);

	is($status, 1, 'exit status 1');
	like($stdout, qr/8 forging address\(es\)/, 'eight forging addresses');
	like($stdout, qr/DigitalOcean: abuse\@digitalocean\.com/, 'the group names the abuse desk');
	like($stdout, qr/6 address\(es\), \d+ message\(s\)/, 'six addresses in one group');
	like($stdout, qr/Mobinet LLC: no abuse contact found/, 'a group with no contact says so');
	like($stdout, qr/Wrote 8 X-ARF v3 file\(s\)/, 'the files are named in the summary');
	is($stderr, '', 'nothing on stderr');

	my $v3 = File::Spec->catdir($out, 'v3');
	ok(-d $v3, 'the v3 directory is made');
	my @files = glob(File::Spec->catfile($v3, '*.json'));
	is(scalar(@files), 8, 'eight JSON files');

	my ($path) = grep { m{-64\.227\.112\.18\.xarf\.json\z} } @files;
	ok($path, 'the DigitalOcean address has a file');
	like(slurp($path), qr/"SourceIp"\s*:\s*"64\.227\.112\.18"/, 'with its own address');

	ok(-f File::Spec->catfile($out, 'report.txt'), 'the text is kept beside the files');
	is(slurp(File::Spec->catfile($out, 'report.txt')), $stdout,
		'and it is the same text the run printed');
};

subtest '--xarf v4 writes the newer version' => sub {
	my $dir = report_dir('forged-v4', $FORGED);
	my $out = File::Spec->catdir($TMP, 'forged-v4-out');

	my ($status, $stdout) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--out' => $out,
		'--contact' => $CONTACT, '--xarf' => 'v4',
	);

	is($status, 1, 'exit status 1');
	like($stdout, qr/Wrote 8 X-ARF v4 file\(s\)/, 'the summary says v4');
	my @v4 = glob(File::Spec->catfile($out, 'v4', '*.json'));
	is(scalar(@v4), 8, 'eight files in v4/');
	ok(!-d File::Spec->catdir($out, 'v3'), 'and no v3 directory');
};

subtest '--xarf none still finds the forgeries and writes nothing' => sub {
	my $dir = report_dir('forged-none', $FORGED);
	my $out = File::Spec->catdir($TMP, 'forged-none-out');

	my ($status, $stdout) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--out' => $out, '--xarf' => 'none',
	);

	is($status, 1, 'exit status 1');
	like($stdout, qr/DigitalOcean: abuse\@digitalocean\.com/, 'the groups are still listed');
	unlike($stdout, qr/X-ARF/, 'and no X-ARF line is printed');
	ok(!-d File::Spec->catdir($out, 'v3'), 'no JSON files');
	ok(-f File::Spec->catfile($out, 'report.txt'), 'but the text is written');
};

subtest '--dry-run writes nothing' => sub {
	my $dir = report_dir('forged-dry', $FORGED);
	my $out = File::Spec->catdir($TMP, 'forged-dry-out');

	my ($status, $stdout) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--out' => $out,
		'--contact' => $CONTACT, '--dry-run',
	);

	is($status, 1, 'the forgery still sets the exit status');
	like($stdout, qr/Would write 8 X-ARF v3 file\(s\)/, 'and the summary says what it would write');
	ok(!-e $out, 'the output directory is not made');
};

subtest 'a file that is not a report is passed over' => sub {
	my $dir = report_dir('mixed', $FORGED);
	write_file(File::Spec->catfile($dir, 'not-a-report.xml'), "Country,City\nGB,London\n");

	my ($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--xarf' => 'none',
	);

	is($status, 1, 'the real report still sets the exit status');
	like($stderr, qr/Skipping not-a-report\.xml/, 'the other file is named');
	like($stdout, qr/1 report\(s\) read/, 'and only the report was read');
};

subtest 'a gzipped or a zipped report is read' => sub {
	# The error variables below are each named once, which is enough.
	no warnings 'once';

	my $dir = File::Spec->catdir($TMP, 'compressed');
	mkdir($dir) or die "Cannot mkdir $dir: $!";

	# The same report three ways.  A reporter may compress a report, and the
	# compression must change nothing in what is found.
	my $xml = slurp($FORGED);
	write_file(File::Spec->catfile($dir, 'bandsman-forgeries.xml'), $xml);

	require IO::Compress::Gzip;
	IO::Compress::Gzip::gzip(\$xml => File::Spec->catfile($dir, 'bandsman-forgeries.xml.gz'))
		or die "Cannot write the gzip report: $IO::Compress::Gzip::GzipError";

	require IO::Compress::Zip;
	IO::Compress::Zip::zip(
		\$xml => File::Spec->catfile($dir, 'bandsman-forgeries.xml.zip'),
		'Name' => 'bandsman-forgeries.xml',
	) or die "Cannot write the zip report: $IO::Compress::Zip::ZipError";

	my $list = File::Spec->catfile($TMP, 'compressed-list.txt');
	my ($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--xarf' => 'none', '--file-list' => $list,
	);

	is($status, 1, 'exit status 1');
	like($stdout, qr/3 report\(s\) read/, 'all three files are read');
	like($stdout, qr/8 forging address\(es\)/, 'and the forgeries are found in them');
	is($stderr, '', 'nothing on stderr');

	my @listed = grep { length } split(/\r?\n/, slurp($list));
	is(scalar(@listed), 3, 'the caller is told about all three');
	ok(scalar(grep { /\.xml\.gz\z/ } @listed), 'the gzipped report is named');
	ok(scalar(grep { /\.xml\.zip\z/ } @listed), 'the zipped report is named');
};

subtest 'the file list names the reports that were read' => sub {
	my $dir = report_dir('listed', $FORGED);
	my $list = File::Spec->catfile($TMP, 'read-files.txt');

	my ($status) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--xarf' => 'none', '--file-list' => $list,
	);

	is($status, 1, 'exit status 1');
	my @listed = grep { length } split(/\r?\n/, slurp($list));
	is(scalar(@listed), 1, 'one report is listed');
	ok(File::Spec->file_name_is_absolute($listed[0]), 'the path is absolute');
	like($listed[0], qr/bandsman-forgeries\.xml\z/, 'and it names the report');
};

subtest 'the file list is never written over something else' => sub {
	my $dir = report_dir('guard', $FORGED);
	my $report = File::Spec->catfile($dir, 'bandsman-forgeries.xml');
	my $before = slurp($report);

	# The accident this guards against: --file-list naming a report, which
	# opened it for writing and left the report empty.
	my ($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--xarf' => 'none', '--file-list' => $report,
	);
	is($status, 2, 'a report named as the list: a usage error');
	like($stderr, qr/name of a report/, 'and it says why');
	is($stdout, '', 'nothing was read before the refusal');
	is(slurp($report), $before, 'the report still holds every byte it had');

	my $notes = write_file(File::Spec->catfile($TMP, 'notes.txt'), "shopping\n");
	($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--xarf' => 'none', '--file-list' => $notes,
	);
	is($status, 2, 'a file that already holds something: a usage error');
	like($stderr, qr/did not write/, 'and it says so');
	is(slurp($notes), "shopping\n", 'what was in it is left alone');

	($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--xarf' => 'none', '--file-list' => $dir,
	);
	is($status, 2, 'a directory: a usage error');
	like($stderr, qr/directory/, 'and it says so');

	my $empty = write_file(File::Spec->catfile($TMP, 'empty-list.txt'), '');
	($status) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--xarf' => 'none', '--file-list' => $empty,
	);
	is($status, 1, 'an empty file is still usable as the list');
	like(slurp($empty), qr/bandsman-forgeries\.xml/, 'and the report is written into it');
};

subtest 'the arguments are checked before any work is done' => sub {
	my $dir = report_dir('usage', $FORGED);

	my ($status, $stdout, $stderr) = run_script('--dir' => $dir, '--xarf' => 'none');
	is($status, 2, 'no sending addresses: exit status 2');
	like($stderr, qr/No sending addresses/, 'and it says why');
	is($stdout, '', 'nothing is printed');

	($status, $stdout, $stderr) = run_script('--dir' => $dir, '--ours' => $OURS, '--xarf' => 'v5');
	is($status, 2, 'an unknown X-ARF version: exit status 2');
	like($stderr, qr/Unknown X-ARF format 'v5'/, 'and it says which one');

	($status, $stdout, $stderr) = run_script('--dir' => File::Spec->catdir($TMP, 'no-such-dir'), '--ours' => $OURS);
	is($status, 2, 'a missing directory: exit status 2');
	like($stderr, qr/Not a directory/, 'and it says so');

	($status, $stdout, $stderr) = run_script('--dir' => $dir, '--ours' => $OURS, '--contact' => $CONTACT);
	is($status, 2, 'no output directory while X-ARF files are wanted: exit status 2');
	like($stderr, qr/No --out directory/, 'and it says so');

	($status, $stdout, $stderr) = run_script(
		'--dir' => $dir, '--ours' => $OURS, '--out' => File::Spec->catdir($TMP, 'no-contact'),
	);
	is($status, 2, 'no address to report from: exit status 2');
	like($stderr, qr/No address to report from/, 'and it says so');

	my $empty = File::Spec->catdir($TMP, 'empty-dir');
	mkdir($empty) or die "Cannot mkdir $empty: $!";
	($status, $stdout, $stderr) = run_script('--dir' => $empty, '--ours' => $OURS, '--xarf' => 'none');
	is($status, 2, 'no report to read: exit status 2');
	like($stderr, qr/No reports found/, 'and it says so');
};

subtest 'the sending addresses can come from the environment' => sub {
	my $dir = report_dir('from-env', $FORGED);

	# run_script clears DMARC_EXPECTED, so the child is given it again here.
	my ($status, $stdout) = run_script(
		{ 'DMARC_EXPECTED' => $OURS },
		'--dir' => $dir, '--xarf' => 'none',
	);

	is($status, 1, 'DMARC_EXPECTED is used when --ours is not given');
	like($stdout, qr/8 forging address\(es\)/, 'and the forgeries are found');
};

subtest 'help is printed and exits 0' => sub {
	my ($status, $stdout) = run_script('--help');

	is($status, 0, 'exit status 0');
	like($stdout, qr/--file-list/, 'and lists the options');
};

done_testing();
