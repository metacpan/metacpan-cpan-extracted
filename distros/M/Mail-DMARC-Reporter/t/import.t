use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use DBI;
use lib 'lib', 't/lib';
use CleanEnv;

use Mail::DMARC::Reporter;

sub history_record
{
	my %p = @_;

	my %default = (
		'job' => 'job1',
		'reporter' => 'mail.example.org',
		'received' => 1000,
		'ip' => '192.0.2.10',
		'from' => 'example.org',
		'mfrom' => 'example.org',
		'spf' => 0,
		'dkim' => [ ['example.org', 'sel1', 0] ],
		'pdomain' => 'example.org',
		'policy' => 16,
		'rua' => ['mailto:dmarc@example.org'],
		'pct' => 100,
		'adkim' => 114,	# 'r'
		'aspf' => 114,	# 'r'
		'p' => 113,	# 'q'
		'sp' => 113,	# 'q'
		'align_dkim' => 4,
		'align_spf' => 4,
		'arc' => 0,
		'arc_policy' => '0 json:[]',
		'action' => 2,
	);
	my %value = (%default, %p);

	my @lines = (
		"job $value{'job'}",
		"reporter $value{'reporter'}",
		"received $value{'received'}",
		"ipaddr $value{'ip'}",
		"from $value{'from'}",
		"mfrom $value{'mfrom'}",
		"spf $value{'spf'}",
	);
	foreach my $signature (@{$value{'dkim'}}) {
		push @lines, "dkim $signature->[0] $signature->[1] $signature->[2]";
	}
	push @lines, (
		"pdomain $value{'pdomain'}",
		"policy $value{'policy'}",
	);
	foreach my $rua (@{$value{'rua'}}) {
		push @lines, "rua $rua";
	}
	push @lines, (
		"pct $value{'pct'}",
		"adkim $value{'adkim'}",
		"aspf $value{'aspf'}",
		"p $value{'p'}",
		"sp $value{'sp'}",
		"align_dkim $value{'align_dkim'}",
		"align_spf $value{'align_spf'}",
		"arc $value{'arc'}",
		"arc_policy $value{'arc_policy'}",
		"action $value{'action'}",
	);

	return join('', map { "$_\n" } @lines);
}

my $dir = tempdir(CLEANUP => 1);
my $db = "$dir/dmarc.sqlite";
my $history = "$dir/history.dat";
my $reporter = Mail::DMARC::Reporter->new(db => $db);

open(my $fh, '>', $history) or die "Cannot write $history: $!";
print {$fh}
	history_record(job => 'one', received => 1000),
	history_record(job => 'two', received => 1001, ip => '198.51.100.5', spf => 7),
	history_record(
		job => 'three', received => 1002, from => 'example.net',
		mfrom => 'example.net', pdomain => 'example.net', rua => ['-'],
		p => 110, sp => 110, adkim => 115, aspf => 115,
		dkim => [ ['example.net', 's', 0] ],
	);
close($fh);

is($reporter->import_history($history), 3, 'first import reads all three messages');
is($reporter->import_history($history), 0, 'a second import reads nothing new');

my $dbh = DBI->connect("dbi:SQLite:dbname=$db", '', '', { 'RaiseError' => 1 });
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), 3, 'three messages stored');
is($dbh->selectrow_array('SELECT COUNT(*) FROM signatures'), 3, 'three signatures stored');

my ($header_from, $envelope_from, $spf, $p, $action) = $dbh->selectrow_array(
	'SELECT header_from, envelope_from, spf, p, action FROM messages WHERE job = ?',
	undef, 'two',
);
is($header_from, 'example.org', 'From domain stored lower case');
is($envelope_from, 'example.org', 'envelope From domain stored');
is($spf, 7, 'SPF result stored');
is($p, 113, 'published policy stored');
is($action, 2, 'action stored');

my $rua = $dbh->selectrow_array('SELECT rua FROM messages WHERE job = ?', undef, 'three');
is($rua, '', 'a dash rua is stored as empty');

open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} history_record(job => 'bad', received => 1999, ip => 'not-an-address');
close($fh);
is($reporter->import_history($history), 0, 'a record without a valid IP address is ignored');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), 3, 'the ignored record is not stored');

open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} history_record(job => 'badip', received => 1998, ip => '999.999.999.999');
close($fh);
is($reporter->import_history($history), 0, 'a record with an invalid IPv4 address is ignored');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), 3, 'the malformed IPv4 record is not stored');

open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} history_record(job => 'four', received => 2000, ip => '203.0.113.4');
close($fh);
is($reporter->import_history($history), 1, 'appended record is imported');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), 4, 'four messages stored');

# A truncated history file starts again from the beginning.
open($fh, '>', $history) or die "Cannot replace $history: $!";
print {$fh} history_record(job => 'five', received => 3000, ip => '203.0.113.5');
close($fh);
is($reporter->import_history($history), 1, 'a replaced, shorter file is read from the start');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), 5, 'five messages stored');

# A record whose last line has not arrived is left for the next run.
my $partial = history_record(job => 'six', received => 4000, ip => '203.0.113.6');
$partial =~ s/\n\z//;
open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} $partial;
close($fh);
is($reporter->import_history($history), 0, 'a partial final line is not imported');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), 5, 'still five messages stored');

open($fh, '>>', $history) or die "Cannot append newline: $!";
print {$fh} "\n";
close($fh);
is($reporter->import_history($history), 1, 'the record is imported once its last line ends');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), 6, 'six messages stored');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages WHERE job = ?', undef, 'six'), 1, 'the completed record is there once');

# A same-inode truncate and regrow past the old offset starts from the start.
my $old_size = -s $history;
my $regrown = '';
my $regrown_count = 0;
while(length($regrown) <= $old_size + 500) {
	$regrown_count++;
	$regrown .= history_record(
		job => "regrown$regrown_count", received => 5000 + $regrown_count,
		ip => '203.0.113.7',
	);
}
open($fh, '>', $history) or die "Cannot truncate $history: $!";
print {$fh} $regrown;
close($fh);
is(
	$reporter->import_history($history), $regrown_count,
	'a same-inode truncated and regrown file is read from the start',
);
is(
	$dbh->selectrow_array('SELECT COUNT(*) FROM messages WHERE job LIKE ?', undef, 'regrown%'),
	$regrown_count, 'all records in the regrown file are stored',
);
is(
	$dbh->selectrow_array('SELECT COUNT(*) FROM messages'),
	6 + $regrown_count, 'the regrown messages are added once',
);

# A writer may flush a record a few lines at a time.  The record is not
# complete until its action line, the last one OpenDMARC writes, has arrived.
my ($head, $tail) = history_record(
	job => 'split', received => 6000, rua => ['mailto:dmarc@split.example'],
) =~ /\A(.*?^mfrom [^\n]*\n)(.*)\z/ms;
my $stored = $dbh->selectrow_array('SELECT COUNT(*) FROM messages');
open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} $head;
close($fh);
is($reporter->import_history($history), 0, 'a record without its action line is left for later');
open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} $tail;
close($fh);
is($reporter->import_history($history), 1, 'the record is imported once it is complete');
is($dbh->selectrow_array('SELECT COUNT(*) FROM messages'), $stored + 1, 'it is stored once');
is(
	$dbh->selectrow_array('SELECT rua FROM messages WHERE job = ?', undef, 'split'),
	'mailto:dmarc@split.example', 'lines written later belong to the same record',
);

# Lines before the first job line must not leak into the next record.
my $orphan_history = "$dir/orphan.dat";
open($fh, '>', $orphan_history) or die "Cannot write $orphan_history: $!";
print {$fh}
	"rua mailto:dmarc\@orphan.example\n",
	"dkim orphan.example s 0\n",
	history_record(job => 'clean', received => 7000, rua => ['-'], dkim => []);
close($fh);
is($reporter->import_history($orphan_history), 1, 'the record after orphan lines is imported');
is(
	$dbh->selectrow_array('SELECT rua FROM messages WHERE job = ?', undef, 'clean'),
	'', 'an orphan rua line is not given to the next record',
);
is(
	$dbh->selectrow_array(
		'SELECT COUNT(*) FROM signatures s JOIN messages m ON m.id = s.message_id WHERE m.job = ?',
		undef, 'clean',
	),
	0, 'an orphan dkim line is not given to the next record',
);

done_testing();
