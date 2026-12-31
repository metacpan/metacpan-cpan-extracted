package Mail::DMARC::Reporter;

# Receiver-side DMARC reporting without a database server.
#
# OpenDMARC can check incoming mail and write one text record per message to
# its HistoryFile.  With its default RecordAllMessages setting, those records
# cover exactly the messages whose From: domain published a DMARC record.  This
# module imports those records into SQLite, turns them into RFC 7489 aggregate
# reports, and hands each report to sendmail.  It does not check DMARC itself
# and it does not change how OpenDMARC handles mail.

use strict;
use warnings;

use Carp qw(croak);
use DBI;
use DBD::SQLite;
use Digest::MD5 qw(md5_hex);
use Encode qw(encode);
use Errno qw(EISDIR);
use Fcntl qw(:flock SEEK_SET);
use File::Spec;
use IO::Compress::Gzip qw(gzip $GzipError);
use MIME::Base64 qw(decode_base64 encode_base64);
use Net::DNS;
use Object::Configure;
use overload ();
use Params::Get;
use Scalar::Util qw(blessed);
use Socket qw(AF_INET AF_INET6 inet_pton);
use Time::Local qw(timegm);

use version; our $VERSION = version->declare('0.001.1');

# Every fixed number and repeated string
my %config = (
	# A history line longer than this is ignored, so that a damaged or
	# hostile file cannot use up memory.  A DNS record, the longest thing in
	# one, is shorter.
	'max_line' => 65536,
	# The most dkim or rua lines kept for one message
	'max_entries' => 100,
	# The most addresses one domain may have its report sent to
	'max_recipients' => 10,
	# The longest name DNS allows
	'max_name' => 253,
	# How much of the end of the imported history is hashed
	'tail' => 256,
	'busy_timeout_ms' => 5000,
	'seconds_per_day' => 86400,
	'sendmail' => '/usr/sbin/sendmail',
	# The search path used under taint mode
	'safe_path' => '/usr/bin:/bin',
	'unauthorized' => 'external rua address not authorized',
);

# One label of a domain name: 1 to 63 characters, no hyphen at either end.
# The bounded repeat and the fixed last character limit backtracking to 61.
my $LABEL = qr{ [a-z0-9] (?: [a-z0-9-]{0,61} [a-z0-9] )? }x;

# Labels separated by dots.  A dot cannot be part of a label, so there is only
# one way to divide a string, and no way to backtrack between labels.
my $DOMAIN = qr{ \A $LABEL (?: \. $LABEL )* \z }x;

# The local part is limited to the RFC 5322 "atext" characters and dots.
# Others, such as ":" and ";", have a meaning in a To: header, where one
# address could then be read as two
my $ADDRESS = qr{
	\A
	[A-Za-z0-9!\#\$%&'*+/=?^_`{|}~.-]+   # the local part
	\@                                  # the only at sign allowed
	[A-Za-z0-9]                         # the host starts with a letter or digit
	(?: [A-Za-z0-9.-]* [A-Za-z0-9] )?   # and ends with one
	\z
}x;

# A number from 0 to 255 without a leading zero
my $OCTET = qr{ 25[0-5] | 2[0-4][0-9] | 1[0-9][0-9] | [1-9]?[0-9] }x;

# Four of them, alone or after the last colon of an IPv6 address
my $ENDS_IN_IPV4 = qr{
	(?: \A | : )
	(?: $OCTET ) (?: \. (?: $OCTET ) ){3}
	\z
}x;

my %POLICY_NAMES = (
	'n' => 'none',
	'q' => 'quarantine',
	'r' => 'reject',
);

my %HISTORY_KEYS = map { $_ => 1 } qw(
	action adkim align_dkim align_spf arc arc_policy aspf dkim from ipaddr job
	mfrom p pct pdomain policy received reporter rua sp spf
);

my %RUA_UNITS = (
	'' => 1,
	'k' => 1024,
	'm' => 1024**2,
	'g' => 1024**3,
	't' => 1024**4,
);

my %SPF_RESULT_NAMES = (
	0 => 'pass', 2 => 'softfail', 3 => 'neutral', 4 => 'temperror',
	5 => 'permerror', 6 => 'none', 7 => 'fail', 8 => 'fail',
	9 => 'permerror', 10 => 'pass', 12 => 'fail',
);

my %DKIM_RESULT_NAMES = (
	0 => 'pass', 2 => 'fail', 3 => 'neutral', 4 => 'temperror',
	5 => 'permerror', 6 => 'none', 7 => 'fail', 8 => 'policy',
	9 => 'permerror', 10 => 'pass', 12 => 'fail',
);

=encoding utf-8

=head1 NAME

Mail::DMARC::Reporter - create and send DMARC aggregate reports from OpenDMARC history

=head1 SYNOPSIS

The normal job: once a day, read the new history and send yesterday's reports.

	use strict;
	use warnings;
	use Mail::DMARC::Reporter;

	my $reporter = Mail::DMARC::Reporter->new(
		db => '/var/lib/dmarc-reporter/dmarc.sqlite',
	);

	my $imported = $reporter->import_history('/var/spool/opendmarc/history.dat');
	print "Imported $imported messages\n";

	my $result = $reporter->send_reports(
		org_name => 'Example Receiver',
		email => 'dmarc@receiver.example',
		from => 'dmarc-noreply@receiver.example',
	);
	warn "$_->{domain}: $_->{error}\n" foreach @{ $result->{failed} };

Look first, send nothing (a "dry run"):

	my $result = $reporter->send_reports(
		org_name => 'Example Receiver',
		email => 'dmarc@receiver.example',
		dry_run => 1,
	);

	binmode(STDOUT, ':encoding(UTF-8)');
	foreach my $report (@{ $result->{previews} }) {
		print "To: $report->{recipients}\n$report->{xml}\n";
	}

Report a day that was missed:

	$reporter->send_reports(
		org_name => 'Example Receiver',
		email => 'dmarc@receiver.example',
		date => '2026-12-28',    # a UTC day, as year-month-day
	);

See which reports have not arrived yet:

	foreach my $report ($reporter->pending_reports()) {
		print "$report->{domain}: $report->{status}: ", $report->{error} // '', "\n";
	}

Try the module without creating any files (the data is lost when the program
ends):

	my $reporter = Mail::DMARC::Reporter->new(':memory:');

Stop with a clear message if something is wrong:

	my $count = eval { $reporter->import_history($path) };
	die "Import failed: $@" unless(defined($count));

From the command line, without writing any Perl:

	dmarc-import-history --history history.dat --db dmarc.sqlite

	dmarc-send-reports --dry-run --db dmarc.sqlite \
		--org-name 'Example Receiver' --email dmarc@receiver.example

=head1 DESCRIPTION

B<In one sentence:> this module tells other mail systems what your mail server
saw when they, or people pretending to be them, sent you mail.

=head2 Words used in this document

=over 4

=item DMARC

A standard (RFC 7489) that lets the owner of a domain say what a receiver
should do with mail that pretends to come from that domain, and ask for
reports about it.  The domain owner publishes this as a text record in DNS,
called the I<DMARC record>.

=item DNS

The Internet's public directory of domain names.

=item SPF and DKIM

Two ways to check that mail really comes from a domain.  SPF checks the
sending computer's address.  DKIM checks a digital signature in the mail.

=item Receiver

The system that accepts the mail: you.

=item Aggregate report

A summary, in XML, of one day of mail that used one domain name.  It counts
messages; it does not contain them.

=item rua

The part of a DMARC record that lists the addresses, such as
C<mailto:dmarc@example.org>, that want aggregate reports.

=item Policy domain

The domain whose DMARC record applied to a message.  For mail from
C<news.example.org> it is often C<example.org>.

=item OpenDMARC and the history file

OpenDMARC is a program that checks DMARC on your mail server.  It can write
what it saw to a plain text file, the I<history file>.

=item SQLite

A database kept in one ordinary file.  No database server is needed.

=item sendmail

The program on your server that accepts a finished email and delivers it.
Other mail systems, such as Postfix, provide a program of the same name.

=item UTC

The world time standard.  It may differ from the time on your clock.

=item cron

The Unix service that runs programs at set times.

=back

=head2 What you need first

=over 4

=item * Perl 5.16 or later.  CPAN clients install the other modules for you.

=item * OpenDMARC, set up to write a history file.

=item * A working C<sendmail> program.

=item * Working DNS on the server.

=item * An email address that can receive questions about your reports.

=back

=head2 How it works

=over 4

=item 1.

C<import_history> copies new lines of the history file into the database.

=item 2.

C<send_reports> groups one day of messages by policy domain, makes one report
for each, and mails it to the addresses in that domain's C<rua>.

=item 3.

A report that could not be sent is kept, and sent on a later run.

=back

This module is the receiving side of DMARC reporting.  It reads the flat
history file written by L<OpenDMARC|https://github.com/trusteddomainproject/OpenDMARC>,
stores the messages in SQLite, builds RFC 7489 aggregate reports, and sends
them to the reporting addresses in the sending domain's DMARC record.

It does not check DMARC itself and it does not reject or quarantine mail.
OpenDMARC does that.  It needs SPF and DKIM results, from its own SPF support
and from an upstream DKIM check such as OpenDKIM.  Configure OpenDMARC with a
C<HistoryFile>.  The default C<RecordAllMessages> setting records only messages
whose C<From:> domain published a DMARC record, which is what this module
needs.  Then add the
OpenDMARC milter to Sendmail and start it, and run the two programs in this
distribution from cron:

	dmarc-import-history --history /var/spool/opendmarc/history.dat \
		--db /var/lib/dmarc-reporter/dmarc.sqlite

	dmarc-send-reports --db /var/lib/dmarc-reporter/dmarc.sqlite \
		--org-name 'Example Receiver' --email dmarc@receiver.example \
		--from dmarc-noreply@receiver.example

The importer remembers the inode and byte offset of the history file in
SQLite, so each line is imported once.  If the file is truncated or replaced,
it starts again from the beginning.  A trailing line without a newline, and a
final record without its C<action> line, are left for the next run.  A message
record is imported only when it has a valid C<From:> domain, source address and
receipt time; messages for domains with no DMARC record are normally never
written by OpenDMARC.

Reports cover one UTC day.  The day starts at 00:00:00 UTC and ends at the next
00:00:00 UTC.  By default the day is yesterday in UTC.  Only messages that have
not been used in an earlier report are selected.  A report belongs to one policy
domain: the domain where the DMARC record was found.  The C<header_from> value
in each record keeps the From: domain of the message.  Messages are grouped into
records by source address, disposition, DKIM and SPF alignment, C<header_from>,
C<envelope_from>, SPF result and DKIM signature results.  Each record has a
C<count> of how many messages are in the group.

Only domains with a C<mailto:> address in the C<rua> tag of their DMARC record
get a report.

An address outside the policy domain and its subdomains is used only if its
domain agrees, by publishing a TXT record starting C<v=DMARC1> at
C<policy-domain._report._dmarc.address-domain> (RFC 7489 section 7.1).  That
record may give its own C<rua>, which replaces the address if it is at the same
domain; an C<rua> at any other domain is not used.  If DNS cannot answer, no
report is made for that policy domain and its messages are left unreported.

The size suffix that may follow a reporting address, such as
C<!10m>, sets the maximum size of the report email.  The units C<k>, C<m>,
C<g> and C<t> are powers of two; without a unit the number is bytes.  The
limit applies to the complete email message, including headers and base64
encoding.  Each recipient gets its own report email, so its limit is
checked against that message.  A recipient whose limit is smaller than its
report email is not used.  If no recipient can accept the report, the domain is
recorded as C<skipped> so its messages are not selected again.

The XML follows Appendix C of RFC 7489.  It includes C<version>, C<fo>,
C<envelope_from> and the SPF C<scope> element.  The attachment name uses the
RFC 7489 form C<receiver!policy-domain!begin!end.xml.gz>, and the Subject
C<Report-ID> is a message identifier.

Reports are sent as an email with a gzip-compressed XML attachment.  The
message is handed to sendmail with C<-t -f> and the configured C<from>
address.  The report is saved in SQLite before sending.  If sending fails, the
report has status C<failed> and is tried again on the next run with the same
XML, without making a new report for the same messages.  A report that was sent
has status C<sent>.

=head1 INSTALLATION

Install the module and the programs with a CPAN client, for the same Perl that
will run them:

	cpanm Mail::DMARC::Reporter

It needs Perl 5.16 or later.  Setting up OpenDMARC, OpenDKIM and Sendmail to
feed it is described, step by step, in
L<Mail::DMARC::Reporter::Installation>.

=head1 COMMON PITFALLS

=head2 Outside settings replace your arguments

C<new> also reads settings from environment variables and configuration files
(see L<Object::Configure>).  They B<replace> what your program passes:

=over 4

=item 1.

An environment variable, such as C<Mail__DMARC__Reporter__db>, wins over
everything.

=item 2.

Next comes a configuration file: one named with C<config_file>, or files that
L<Object::Configure> finds by itself, for example under F<~/.conf>.  A C<db>
entry in a general section (C<global> or C<UNIVERSAL>) counts too.

=item 3.

The argument you pass is used only if nothing above sets it.

=back

This is also true for C<--db> on the command line.  If the wrong database is
being used, look at the environment and these files first.

Some configuration files are looked for in the directories F<conf> and
F<config> below the current directory.  Run the programs from a directory
that other users cannot write to.

Settings for this module are single values.  Sources are not combined: a
later source replaces the whole value of an earlier one.

=head2 What C<undef> means

C<undef> is Perl's "no value".

=over 4

=item * For C<db>, C<org_name>, C<email> and the history path, C<undef> is an
error.

=item * For C<resolver>, C<from>, C<date> and C<sendmail>, C<undef> is the same
as leaving the argument out, so the default is used.

=item * For C<dry_run>, C<undef> means "no": B<the reports are really sent>.

=back

An empty string is not the same as C<undef>: C<< date => '' >> is an error.

=head2 Other surprises

=over 4

=item * C<send_reports> takes a list of names and values, not a hash reference.
C<new> accepts either.

=item * C<send_reports> does not die when a report cannot be delivered.  You
must look at C<failed> in the result.

=item * C<date> is a UTC day, not your local day.

=item * A dry run still asks DNS questions, and does not show reports that are
waiting to be sent again.

=item * A skipped domain stays skipped: its messages are not looked at again.

=item * A message imported after its day was reported is sent only if you run
that date again.

=item * Use full path names in cron jobs.  A relative name such as
C<dmarc.sqlite> depends on the current directory, and may silently create a new,
empty database.

=item * Always give the history file by the same name.  Two names for one file
make every message count twice.

=back

=head1 ENCODING

A I<character string> is text as Perl understands it, one item per character.
A I<byte string> is the raw data in a file or on a command line.  UTF-8 is the
usual way to write characters as bytes.

=over 4

=item C<org_name>

B<Any language and emoji are safe>, as a character string.  In a Perl program,
C<use utf8;> or C<Encode::decode> gives you one.  Passing UTF-8 bytes encodes
the text twice and garbles it.  C<dmarc-send-reports> does this conversion for
you: give C<--org-name> as UTF-8.  Control characters are refused.

=item C<email>, C<from> and C<rua> addresses

B<Printable ASCII only.>  Other characters and emoji are refused, or, in a
C<rua>, the address is ignored.  The part before the C<@> may contain only
letters, digits, dots and C<! # $ % & ' * + - / = ? ^ _ ` { | } ~>, and must
not start with C<->.

=item Domain names

ASCII letters, digits and hyphens.  A domain in another alphabet must be in its
C<xn--> form (called Punycode), which is how mail servers normally write it.

=item The history file

Read as bytes.  Domain names must be ASCII.  A DKIM selector (the name of a
signing key) with non-ASCII bytes appears garbled in the report; real
selectors are ASCII.

=item File names (C<db> and the history path)

Give UTF-8 byte strings, as they arrive from the command line or the
environment.  A Perl character string with accented letters may name a
different file from the one you expect.

=item Text you get back

The C<xml> of a preview is a character string: set an encoding before printing
it, as shown in SYNOPSIS.  Text read back by C<pending_reports>, such as
C<org_name>, is UTF-8 bytes: use C<Encode::decode('UTF-8', ...)>.

=back

=head1 METHODS

A I<method> is a function called on an object, written
C<< $reporter->name(...) >>.  When something is wrong, a method I<dies>: the
program stops with a message unless you catch it with C<eval>.

No method changes Perl's global variables C<$_>, C<$!> and C<$?>, or a running
C<alarm> timer.  C<$@> changes only when a method dies.

The I<API SPECIFICATION> parts describe inputs and outputs in the form used by
L<Params::Validate::Strict> and L<Return::Set>.  You can skip them.

=head2 new

Opens or creates the database.

=head3 PURPOSE

Make an object that imports history and sends reports.

=head3 ARGUMENTS

C<db> is the SQLite database file.  It is required, must be a string or an
object that stringifies to one, and must not contain a semicolon or a NUL byte.  C<:memory:> gives a temporary database.

The arguments may be given as a list of names and values or as a hash
reference, and C<db> may also be given by itself.

C<resolver> is optional.  It is the object used for DNS queries, by default a
new L<Net::DNS::Resolver>.  It must have the C<send> and C<errorstring> methods.
It can only be given as an argument, not by a configuration file or the
environment.

C<max_recipients> is optional.  It is the most addresses that one domain's
report is sent to, 10 by default.  Later addresses in its C<rua> are ignored.

Settings are also read through L<Object::Configure>, from configuration files
(one may be named with C<config_file>) and from environment variables such as
C<Mail__DMARC__Reporter__db>.  B<A setting found there replaces the argument
given to C<new>.>  They are read only when at least one argument is given, if
only an empty hash reference.

=head3 RETURNS

A C<Mail::DMARC::Reporter> object.

=head3 SIDE EFFECTS

Creates the database file and any missing tables and columns.  New database and
lock files can be read by their owner only.  The permissions of files that
already exist are not changed.

=head3 EXAMPLE

	my $reporter = Mail::DMARC::Reporter->new(db => '/var/lib/dmarc-reporter/dmarc.sqlite');
	my $temporary = Mail::DMARC::Reporter->new(':memory:');

=head3 API SPECIFICATION

=head4 Input

	{
		db => { type => 'string', min => 1 },
		config_file => { type => 'string', min => 1, optional => 1 },
		resolver => { type => 'object', can => [ 'send', 'errorstring' ], optional => 1 },
		max_recipients => { type => 'integer', min => 1, optional => 1 },
	}

=head4 Output

	{ type => 'object', isa => 'Mail::DMARC::Reporter' }

=head3 MESSAGES

	Message                          Meaning                  Resolution
	Usage: ...::new(db => $val)      No arguments at all      Pass db
	db is required                   db is empty              Pass db
	db must be a file name           Reference, glob or NUL   Pass a string
	db must not contain a semicolon  DBI would split it       Rename the file
	max_recipients must be a positive whole number
	                                 Not a number above 0     Correct it

Errors from L<DBI> are passed on, as are those from L<Object::Configure>,
such as for a C<config_file> that does not exist.

=cut

sub new
{
	my $class = shift;

	# Success must not disturb the caller's error variables
	local ($@, $!, $?);

	my $params = Params::Get::get_params('db', @_);
	# An object to make DNS queries with can only come from the program:
	# a setting from outside would be no more than a string
	my $resolver = $params->{'resolver'};
	$params = Object::Configure::configure($class, $params);

	my $db = $params->{'db'};
	# length(undef) is false, so one test covers both a missing and an empty db
	croak 'db is required' unless(length($db // ''));
	# Only a string, or an object that says what its name is, will do: a
	# reference or glob would name a file after itself, and SQLite stops
	# reading a name at a NUL, so each would silently make the wrong file
	croak 'db must be a file name' if(!_is_text($db) || $db =~ /\0/);
	# DBI splits the data source at semicolons, so another file would be opened
	croak 'db must not contain a semicolon' if($db =~ /;/);
	# Both checks have passed: the capture tells taint mode so
	($db) = "$db" =~ /\A([^\0;]+)\z/;

	my $max_recipients = $params->{'max_recipients'} // $config{'max_recipients'};
	croak 'max_recipients must be a positive whole number'
		unless($max_recipients =~ /\A[1-9][0-9]*\z/);

	my $self = bless {
		'db' => $db,
		'resolver' => $resolver || Net::DNS::Resolver->new(),
		'max_recipients' => $max_recipients,
	}, $class;

	# The database holds details of other people's mail, so a new one is
	# for its owner alone
	my $mask = umask();
	umask($mask | oct(77));
	my $ok = eval {
		$self->{'_dbh'} = DBI->connect("dbi:SQLite:dbname=$db", '', '', {
			'AutoCommit' => 1,
			'PrintError' => 0,
			'RaiseError' => 1,
		});
		$self->{'_dbh'}->do('PRAGMA foreign_keys = ON');
		$self->{'_dbh'}->do("PRAGMA busy_timeout = $config{'busy_timeout_ms'}");
		$self->_create_schema();
		1;
	};
	umask($mask);
	die $@ unless($ok);

	return $self;
}

sub _create_schema
{
	my $self = shift;
	my $dbh = $self->{'_dbh'};

	$dbh->do(q{
		CREATE TABLE IF NOT EXISTS import_state (
			path TEXT PRIMARY KEY,
			inode INTEGER NOT NULL,
			offset INTEGER NOT NULL,
			tail_hash TEXT
		)
	});
	$self->_ensure_column('import_state', 'tail_hash', 'TEXT');

	$dbh->do(q{
		CREATE TABLE IF NOT EXISTS messages (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			job TEXT NOT NULL,
			reporter TEXT NOT NULL,
			received INTEGER NOT NULL,
			ip TEXT NOT NULL,
			header_from TEXT NOT NULL,
			envelope_from TEXT,
			policy_domain TEXT,
			policy INTEGER,
			p INTEGER,
			sp INTEGER,
			pct INTEGER,
			adkim INTEGER,
			aspf INTEGER,
			rua TEXT,
			spf INTEGER,
			align_dkim INTEGER,
			align_spf INTEGER,
			action INTEGER,
			arc INTEGER,
			arc_policy TEXT,
			imported_at INTEGER NOT NULL
		)
	});
	# Messages are never deleted, so a day's run must not read the others.
	# The expression must match the one in the queries exactly.  SQLite
	# before 3.9 cannot index an expression; it still gets the date index.
	$dbh->do('CREATE INDEX IF NOT EXISTS idx_messages_received ON messages(received)');
	if(version->parse($dbh->{'sqlite_version'}) >= version->parse('3.9.0')) {
		$dbh->do(q{
			CREATE INDEX IF NOT EXISTS idx_messages_policy_received
			ON messages(COALESCE(NULLIF(policy_domain, ''), header_from), received)
		});
	}
	# No query has ever used this one
	$dbh->do('DROP INDEX IF EXISTS idx_messages_domain_received');

	$dbh->do(q{
		CREATE TABLE IF NOT EXISTS signatures (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			message_id INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
			domain TEXT NOT NULL,
			selector TEXT,
			result INTEGER
		)
	});
	$dbh->do('CREATE INDEX IF NOT EXISTS idx_signatures_message ON signatures(message_id)');

	$dbh->do(q{
		CREATE TABLE IF NOT EXISTS reports (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			domain TEXT NOT NULL,
			report_id TEXT NOT NULL UNIQUE,
			period_begin INTEGER NOT NULL,
			period_end INTEGER NOT NULL,
			org_name TEXT NOT NULL,
			email TEXT NOT NULL,
			from_addr TEXT NOT NULL,
			recipients TEXT NOT NULL,
			sent_recipients TEXT NOT NULL DEFAULT '',
			filename TEXT NOT NULL,
			content TEXT NOT NULL,
			status TEXT NOT NULL,
			created_at INTEGER NOT NULL,
			sent_at INTEGER,
			error TEXT
		)
	});

	$dbh->do(q{
		CREATE TABLE IF NOT EXISTS report_messages (
			report_id INTEGER NOT NULL REFERENCES reports(id) ON DELETE CASCADE,
			message_id INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
			PRIMARY KEY(report_id, message_id)
		)
	});
	$dbh->do('CREATE INDEX IF NOT EXISTS idx_report_messages_message ON report_messages(message_id)');

	$self->_ensure_column('reports', 'sent_recipients', "TEXT NOT NULL DEFAULT ''");

	# Only the few waiting reports, so that they are found without reading
	# every report ever made.  SQLite before 3.8 cannot do this.
	if(version->parse($dbh->{'sqlite_version'}) >= version->parse('3.8.0')) {
		$dbh->do(q{
			CREATE INDEX IF NOT EXISTS idx_reports_waiting ON reports(id)
			WHERE status IN ('pending', 'failed')
		});
	}

	return;
}

sub _ensure_column
{
	my ($self, $table, $column, $definition) = @_;

	my $rows = $self->{'_dbh'}->selectall_arrayref("PRAGMA table_info($table)");
	return if(grep { $_->[1] eq $column } @$rows);

	$self->{'_dbh'}->do("ALTER TABLE $table ADD COLUMN $column $definition");
	return;
}

sub _lock_file
{
	my ($self, $kind) = @_;

	return undef if($self->{'db'} eq ':memory:');
	my $path = $self->{'db'} . ".$kind.lock";
	my $mask = umask();
	umask($mask | oct(77));
	my $opened = open(my $fh, '>>', $path);
	umask($mask);
	croak "Cannot open lock file $path: $!" unless($opened);
	flock($fh, LOCK_EX) or croak "Cannot lock $path: $!";

	return $fh;
}

=head2 import_history

Reads new records from an OpenDMARC history file.

=head3 PURPOSE

Store each message once.

=head3 ARGUMENTS

The path of the history file, as the only argument.  It must be a regular file
or the null device.

=head3 RETURNS

The number of message records imported, which may be 0.  Unknown history keys
are ignored.  Records without a valid C<From:> domain, source address, receipt
time or job identifier are ignored.  An IPv4 source address must have all four
parts.  A number longer than 18 digits is ignored, and a record whose receipt
time is such a number is not imported.  A line longer than 65536 bytes is
ignored, as are C<dkim> or C<rua> lines after the first 100 of a message.  A
record still being written is left for the next call.  The null device, such
as F</dev/null>, is treated as an empty file.

=head3 SIDE EFFECTS

Takes a shared lock on the history file and, unless the database is in memory,
an exclusive lock on C<db.import.lock>.  Stores the messages and the position
reached.  On any error nothing is stored.

=head3 EXAMPLE

	my $count = $reporter->import_history('/var/spool/opendmarc/history.dat');
	print "Imported $count\n";

=head3 API SPECIFICATION

=head4 Input

	{ path => { type => 'string', min => 1 } }

=head4 Output

	{ type => 'integer', min => 0 }

=head3 MESSAGES

	Message                     Meaning                        Resolution
	history path is required    No path was given              Pass the path
	Cannot open PATH: REASON    Unreadable, or a directory     Check the path
	Cannot open PATH: not a regular file
	                            A device or pipe               Use a regular file
	Cannot lock PATH: REASON    A lock was refused             Check the filesystem
	Cannot open lock file PATH: REASON
	                            db.import.lock is unusable     Check permissions
	Cannot seek PATH: REASON    Not a seekable file            Use a regular file
	Cannot read PATH: REASON    Reading back failed            Check the file
	Cannot import history       A failure with no description  Check the database
	database is locked          Another run held the database  Run again
	                            for more than 5 seconds

Errors from L<DBI> are passed on, including C<database is locked>.

=cut

# Major premises: a saved position is used only for the same file, within its
#   length, with the same bytes before it (or none were saved).  Only whole
#   records are imported, and the position never passes an unfinished one.
# Minor premises: a path; the saved state, if any; the lines from the position.
# Impossible: a record that starts before the position being read from.
sub import_history
{
	my ($self, $path) = @_;
	# Success must not disturb the caller's error variables
	local ($@, $!, $?);

	croak 'history path is required' unless(length($path // ''));

	# The null device holds nothing, and Windows cannot seek on it
	return 0 if($path eq File::Spec->devnull());

	# A directory reads as empty on Unix, hiding the mistake, and cannot be
	# opened on Windows, so report it the same way everywhere
	if(-d $path) {
		local $! = EISDIR;
		croak "Cannot open $path: $!";
	}
	# Reading a device such as /dev/urandom, or opening a pipe that nothing
	# writes to, would never return
	croak "Cannot open $path: not a regular file" if(-e $path && !-f _);
	# Offsets are saved in bytes, so lines must not be translated: with
	# CRLF conversion, as on Windows, tell() and read() would disagree
	open(my $fh, '<:raw', $path) or croak "Cannot open $path: $!";
	flock($fh, LOCK_SH) or croak "Cannot lock $path: $!";
	my $lock = $self->_lock_file('import');

	my @stat = stat($fh);
	my ($ino, $size) = @stat[1, 7];
	my $state = $self->{'_dbh'}->selectrow_hashref(
		'SELECT inode, offset, tail_hash FROM import_state WHERE path = ?',
		undef, $path,
	);

	# The hash is only computed once the cheaper premises hold
	my $same = $state && $state->{'inode'} == $ino
		&& $state->{'offset'} >= 0 && $state->{'offset'} <= $size
		&& (!defined($state->{'tail_hash'})
			|| (_history_tail_hash($fh, $state->{'offset'}) // '') eq $state->{'tail_hash'});
	my $start = $same ? $state->{'offset'} : 0;
	seek($fh, $start, SEEK_SET) or croak "Cannot seek $path: $!";

	my $dbh = $self->{'_dbh'};
	my $record;
	my $count = 0;
	my $last_complete = $start;
	my $record_start;
	my $incomplete = 0;

	$dbh->begin_work();
	my $ok = eval {
		my $buffer = '';
		my $next = $start;
		while(my ($line, $length) = _read_line($fh, \$buffer, $path)) {
			my $line_start = $next;
			$next += $length;
			unless($line =~ /\n\z/) {
				# A writer died part-way through a record.  Leave the
				# whole record to be read next time.
				$incomplete = 1;
				last;
			}
			$line =~ s/\r?\n\z//;
			# A key starts in the first column, so one match also rejects
			# empty and indented lines
			# The space and the non-space classes cannot overlap, so
			# there is one way to match
			next unless($line =~ m{
				\A
				(\S+)                  # the key
				(?: \s+ (.*) )?        # and, perhaps, its value
				\z
			}x);
			my ($key, $rest) = ($1, $2);

			if($key eq 'job') {
				if($record && defined($record->{'job'})) {
					$count++ if($self->_insert_record($record));
				}
				# Also drops lines seen before the first job, which
				# must not leak into the next message.
				undef $record;
				$record_start = $line_start;
			}

			$record ||= {};
			if($key eq 'dkim') {
				my ($domain, $selector, $result) = split(/\s+/, $rest // '');
				# rest does not start with a space, so a first word
				# that exists is not empty
				if(defined($domain)
					&& @{$record->{'dkim'} // []} < $config{'max_entries'}) {
					push @{$record->{'dkim'}}, {
						'domain' => $domain,
						'selector' => $selector,
						'result' => $result,
					};
				}
			} elsif($key eq 'rua') {
				push @{$record->{'rua'}}, $rest
					if(length($rest // '') && $rest ne '-'
						&& @{$record->{'rua'} // []} < $config{'max_entries'});
			} elsif($key eq 'arc_policy') {
				$record->{'arc_policy'} = $rest // '';
			} elsif($HISTORY_KEYS{$key}) {
				$record->{$key} = $rest // '';
			}

			$last_complete = $next;
		}

		# OpenDMARC writes the action line last, so a final record
		# without one is still being written.
		$incomplete = 1
			if($record && defined($record->{'job'}) && !defined($record->{'action'}));

		if($incomplete) {
			# Do not import a record whose last line has not arrived.
			# Every line read starts at or after $start, so a record
			# start that exists needs no comparison with it
			$last_complete = $record_start // $last_complete;
		} elsif($record && defined($record->{'job'})) {
			$count++ if($self->_insert_record($record));
		}

		# A short read is not a system error, so leave nothing stale in $!
		$! = 0;
		my $tail_hash = _history_tail_hash($fh, $last_complete);
		croak "Cannot read $path: " . ($! || 'unexpected end of file')
			unless(defined($tail_hash));
		$dbh->do(q{
			INSERT OR REPLACE INTO import_state (path, inode, offset, tail_hash) VALUES (?, ?, ?, ?)
		}, undef, $path, $ino, $last_complete, $tail_hash);
		$dbh->commit();
		1;
	};
	if(!$ok) {
		my $error = $@ || 'Cannot import history';
		eval { $dbh->rollback(); };
		close($fh);
		die $error;
	}

	close($fh);
	return $count;
}

# Purpose:  read the next line, however long, using a bounded amount of memory.
# Entry:    the handle, a buffer kept between calls and the path for messages.
# Exit:     (line, bytes it used).  A line without its newline is the unfinished
#           end of the file.  A line over $config{'max_line'} is returned empty.  Returns
#           an empty list at the end of the file.
# Effects:  reads from the handle.  Croaks if it cannot be read.
sub _read_line
{
	my ($fh, $buffer, $path) = @_;

	my $dropped = 0;
	while(1) {
		my $end = index($$buffer, "\n");
		if($end >= 0) {
			my $line = substr($$buffer, 0, $end + 1, '');
			my $length = $dropped + length($line);
			return ($length > $config{'max_line'} ? "\n" : $line, $length);
		}
		# Too long already: count it, but do not keep it
		if(length($$buffer) > $config{'max_line'}) {
			$dropped += length($$buffer);
			$$buffer = '';
		}
		my $got = read($fh, $$buffer, $config{'max_line'}, length($$buffer));
		croak "Cannot read $path: $!" unless(defined($got));
		last unless($got);
	}

	my $length = $dropped + length($$buffer);
	return unless($length);

	my $line = $dropped ? '' : $$buffer;
	$$buffer = '';
	return ($line, $length);
}

sub _insert_record
{
	my ($self, $record) = @_;

	my $job = _clean_text($record->{'job'});
	my $domain = _clean_domain($record->{'from'});
	my $ip = _clean_text($record->{'ipaddr'});
	my $received = _int_value($record->{'received'});

	# A message is stored only with all four; _valid_ip rejects undef itself
	return 0 unless(length($job // '') && defined($domain)
		&& _valid_ip($ip) && defined($received));

	my $reporter = _clean_text($record->{'reporter'}) // '';
	my $envelope_from = _clean_domain($record->{'mfrom'});
	my $policy_domain = _clean_domain($record->{'pdomain'});
	my $rua = join("\n", @{$record->{'rua'} || []});
	my $now = time();

	my $dbh = $self->{'_dbh'};
	# Run once per message, so compiled once
	my $insert = $dbh->prepare_cached(q{
		INSERT INTO messages (
			job, reporter, received, ip, header_from, envelope_from,
			policy_domain, policy, p, sp, pct, adkim, aspf, rua, spf,
			align_dkim, align_spf, action, arc, arc_policy, imported_at
		) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
	});
	$insert->execute(
		$job, $reporter, $received, $ip, $domain, $envelope_from,
		$policy_domain, _int_value($record->{'policy'}),
		_int_value($record->{'p'}), _int_value($record->{'sp'}),
		_int_value($record->{'pct'}), _int_value($record->{'adkim'}),
		_int_value($record->{'aspf'}), $rua, _int_value($record->{'spf'}),
		_int_value($record->{'align_dkim'}), _int_value($record->{'align_spf'}),
		_int_value($record->{'action'}), _int_value($record->{'arc'}),
		$record->{'arc_policy'} // '', $now,
	);

	my $id = $dbh->sqlite_last_insert_rowid();
	my $sth = $dbh->prepare_cached('INSERT INTO signatures (message_id, domain, selector, result) VALUES (?, ?, ?, ?)');
	foreach my $signature (@{$record->{'dkim'} || []}) {
		my $signature_domain = _clean_domain($signature->{'domain'});
		next unless(defined($signature_domain));
		my $selector = _clean_text($signature->{'selector'});
		$selector = '' if(!defined($selector) || $selector eq '-');
		$sth->execute($id, $signature_domain, $selector, _int_value($signature->{'result'}));
	}

	return 1;
}

=head2 pending_reports

Lists reports that have not been delivered.

=head3 PURPOSE

Show what the next run will retry.

=head3 ARGUMENTS

None.

=head3 RETURNS

A list of hash references, one for each report with status C<pending> or
C<failed>, oldest first.  Each has the columns of the C<reports> table.  In
scalar context it returns the number of them.

=head3 SIDE EFFECTS

None.

=head3 EXAMPLE

	foreach my $report ($reporter->pending_reports()) {
		print "$report->{domain}: $report->{status}\n";
	}

=head3 API SPECIFICATION

=head4 Input

	{}

=head4 Output

	{ type => 'arrayref', element_type => 'hashref' }

The schema describes the returned list collected into an array.

=head3 MESSAGES

None of its own.  Errors from L<DBI> are passed on.

=cut

sub pending_reports
{
	my $self = shift;
	# Success must not disturb the caller's error variables
	local ($@, $!, $?);

	my $rows = $self->{'_dbh'}->selectall_arrayref(q{
		SELECT * FROM reports WHERE status IN ('pending', 'failed') ORDER BY id
	}, { 'Slice' => {} });

	return @$rows;
}

=head2 send_reports

Retries undelivered reports, then builds and sends reports for one UTC day.

=head3 PURPOSE

Deliver each message's result to its domain owner once.

=head3 ARGUMENTS

A list of name and value pairs.  The text values must be strings, or objects
that stringify.  An email address must be printable ASCII, with only the
characters listed under L</ENCODING> before the C<@>.

=over 4

=item C<org_name>

The organization name put in C<report_metadata>.  Required.

=item C<email>

The reporting contact put in C<report_metadata>.  Required, and must be a
valid email address.

=item C<from>

The envelope sender and C<From:> address of the report email.  Defaults to
C<email>.  Must be a valid email address.

=item C<date>

The UTC day to report, as C<YYYY-MM-DD>.  The default is yesterday in UTC.

=item C<sendmail>

The sendmail program.  Default C</usr/sbin/sendmail>.  A path to something
that is not an executable file is not run, and the report is listed in
C<failed>.

=item C<dry_run>

If true, build the reports and return them in C<previews> without sending or
changing the database.  Pending and failed reports are not retried in a dry
run.

=back

=head3 RETURNS

A hash reference of four array references:

=over 4

=item C<sent>

Each item has C<domain>, C<report_id> and C<recipients>.  A new report also
has C<message_count>.  A retried report has C<retried> set to 1.

=item C<failed>

Each item has C<domain> and C<error>, and C<report_id> if a report was built.
A domain whose external address could not be checked has none; run its date
again once DNS works.
A retry that could not be checked has a C<report_id>, and stays waiting.

=item C<skipped>

Each item has C<domain> and C<reason>.  The reason is one of
C<no mailto rua in DMARC record>, C<external rua address not authorized> or
C<report size exceeds all rua size limits>.

=item C<previews>

The reports of a dry run.  Each has C<domain>, C<report_id>, C<recipients>,
C<filename>, C<message_count> and the XML text in C<xml>.

=back

=head3 SIDE EFFECTS

Unless C<dry_run> is set: takes an exclusive lock on C<db.send.lock> (not for
C<:memory:>), runs C<sendmail> once for each recipient, and records reports and
their status.  A retry is sent only to recipients not already reached.  Makes
DNS queries for external reporting addresses, also in a dry run.  Before a
retry, outside addresses not yet reached are checked again.  Those that no
longer agree are dropped; if none is left, the report becomes C<skipped>.

=head3 EXAMPLE

	my $result = $reporter->send_reports(
		org_name => 'Example Receiver',
		email => 'dmarc@receiver.example',
		date => '2026-12-28',
	);
	warn "$_->{domain}: $_->{error}\n" foreach @{$result->{failed}};

=head3 API SPECIFICATION

=head4 Input

	{
		org_name => { type => 'string', min => 1 },
		email => { type => 'string', min => 3 },
		from => { type => 'string', min => 3, optional => 1 },
		date => { type => 'string', matches => qr/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/, optional => 1 },
		sendmail => { type => 'string', min => 1, optional => 1 },
		dry_run => { type => 'boolean', optional => 1 },
	}

=head4 Output

	{ type => 'hashref' }

=head3 MESSAGES

These are thrown:

	Message                             Meaning                 Resolution
	NAME is required                    org_name, email, from   Pass a value
	                                    or sendmail is empty
	NAME must be a string               The same four are a     Pass a string
	                                    reference or glob
	NAME contains a control character   The same four           Remove it
	email is not a valid address: X     Bad contact address     Correct it
	from is not a valid address: X      Bad sender address      Correct it
	date must be YYYY-MM-DD: X          Wrong format            Correct it
	Invalid date: X                     No such day             Correct it
	Cannot open lock file PATH: REASON  db.send.lock unusable   Check permissions
	Cannot lock PATH: REASON            Lock refused            Check the filesystem
	Cannot compress report: REASON      gzip failed             Check memory
	Cannot store report                 A failure with no       Check the database
	                                    description

These are returned as the C<error> of a C<failed> item:

	Error                                   Meaning               Resolution
	Report has no ID                        Damaged report row    Remove the row
	Report has no content                   Damaged report row    Remove the row
	Report has no recipients                Damaged report row    Remove the row
	Invalid recipient: X                    Damaged report row    Remove the row
	Report has an invalid header value      Damaged report row    Remove the row
	Cannot run PATH: REASON                 sendmail not started  Check sendmail
	sendmail failed                         sendmail was killed   Check mail logs
	sendmail failed with status N           sendmail refused it   Check mail logs
	DNS lookup of NAME failed: REASON; run again with date D
	                                        Temporary DNS error   Run that date again
	DNS lookup of NAME failed: REASON
	                                        The same, on a retry  Run again later
	database is locked                      Another run held it   Run again
	                                        for over 5 seconds

In the DNS messages, REASON is C<no reason given> when the resolver gives none.

Errors from L<DBI> are passed on, including C<database is locked>.

=head3 PSEUDOCODE

	check the arguments
	unless dry run: lock, then retry each pending or failed report
	for each policy domain with unreported messages that day
		keep the rua addresses that may receive its reports
		if DNS could not say, list it as failed and record nothing
		else if no address is left, skip it
		else build the report and drop addresses whose limit is too small
		if none is left, skip it
		else if dry run, preview it, else store it and send it

=cut

# Major premises: a message is in at most one report.  A dry run changes and
#   sends nothing.  A report that cannot be decided records nothing.
# Minor premises: checked arguments; the waiting reports; the unreported
#   messages of one day.
# Each domain ends in exactly one state: failed (DNS), skipped, previewed,
#   sent or failed (delivery).
sub send_reports
{
	my ($self, %args) = @_;
	# Success must not disturb the caller's error variables
	local ($@, $!, $?);

	my $date = $args{'date'} // _yesterday_utc();
	my ($begin, $end) = _day_bounds($date);

	my $org_name = $args{'org_name'};
	my $email = $args{'email'};
	my $from = $args{'from'} // $email;
	my $sendmail = $args{'sendmail'} // $config{'sendmail'};
	my $dry_run = $args{'dry_run'} ? 1 : 0;

	_check_header_text('org_name', $org_name);
	_check_header_text('email', $email);
	croak "email is not a valid address: $email" unless(_valid_address($email));
	_check_header_text('from', $from);
	croak "from is not a valid address: $from" unless(_valid_address($from));
	_check_header_text('sendmail', $sendmail);

	# Checked above; the captures tell taint mode so
	($sendmail) = "$sendmail" =~ /\A([^\x00-\x1f\x7f]+)\z/;
	($from) = "$from" =~ /\A([^\x00-\x20\x7f]+)\z/;

	my %result = (
		'sent' => [],
		'failed' => [],
		'skipped' => [],
		'previews' => [],
	);

	my $lock;
	if(!$dry_run) {
		$lock = $self->_lock_file('send');
		$self->_retry_pending(\%result, $sendmail);
	}

	foreach my $domain ($self->_domains_with_unreported($begin, $end)) {
		my @messages = $self->_messages_for_domain($domain, $begin, $end);
		# Not guaranteed by the query above: a dry run holds no lock, so a
		# sender may have reported these messages since
		next unless(@messages);

		my $latest = (sort {
			$a->{'received'} <=> $b->{'received'} || $a->{'id'} <=> $b->{'id'}
		} @messages)[-1];

		my @wanted = _rua_recipients($latest->{'rua'});
		# A domain must not be able to make this server send unlimited mail,
		# or ask unlimited DNS questions
		splice(@wanted, $self->{'max_recipients'}) if(@wanted > $self->{'max_recipients'});
		my ($authorized, $dns_error) = $self->_authorized_recipients($domain, \@wanted);
		# Record nothing, so that the messages can still be reported
		if(defined($dns_error)) {
			push @{$result{'failed'}}, {
				'domain' => $domain,
				'error' => "$dns_error; run again with date $date",
			};
			next;
		}
		my @targets = @$authorized;
		# A receiver's override can turn one address into several
		splice(@targets, $self->{'max_recipients'}) if(@targets > $self->{'max_recipients'});
		my $message_ids = [ map { $_->{'id'} } @messages ];

		if(!@targets) {
			my $report = {
				'domain' => $domain,
				'report_id' => _new_report_id($domain, $begin, $end),
				'period_begin' => $begin,
				'period_end' => $end,
				'org_name' => $org_name,
				'email' => $email,
				'from_addr' => $from,
			};
			my $reason = @wanted ? $config{'unauthorized'} : 'no mailto rua in DMARC record';
			$self->_skip(\%result, $report, $message_ids, $reason, $dry_run);
			next;
		}

		my $report = $self->_build_report(
			$domain, $begin, $end, $org_name, $email, $from, $latest, \@messages,
		);
		my @recipients = _fit_rua_recipients($report, \@targets);
		if(!@recipients) {
			$self->_skip(\%result, $report, $message_ids, 'report size exceeds all rua size limits', $dry_run);
			next;
		}
		$report->{'recipients'} = join(', ', map { $_->{'address'} } @recipients);

		if($dry_run) {
			push @{$result{'previews'}}, $report;
			next;
		}

		$self->_store_report($report, $message_ids, 'pending', undef);
		my ($ok, $error) = $self->_deliver_report($report, $sendmail);
		_file_outcome(\%result, $report, $ok, $error, 'message_count' => $report->{'message_count'});
	}

	return \%result;
}

# Purpose:  try again the reports that have not been delivered.
# Entry:    the result of send_reports() and the program; the send lock is held.
# Exit:     nothing; each report is filed in the result.
# Effects:  DNS queries, mail and database updates.
sub _retry_pending
{
	my ($self, $result, $sendmail) = @_;

	foreach my $report ($self->pending_reports()) {
		# An outside address may have withdrawn since the report was built
		my ($wanted, $dns_error) = $self->_recheck_recipients($report);
		if(defined($dns_error)) {
			_file_outcome($result, $report, 0, $dns_error);
		} elsif(!$wanted) {
			push @{$result->{'skipped'}}, {
				'domain' => $report->{'domain'},
				'reason' => $config{'unauthorized'},
			};
		} else {
			my ($ok, $error) = $self->_deliver_report($report, $sendmail);
			_file_outcome($result, $report, $ok, $error, 'retried' => 1);
		}
	}
	return;
}

# Purpose:  list a report as sent or failed.
# Entry:    the result, the report, whether it went, the error if not, and any
#           more fields for a sent one.
# Exit:     nothing.
# Effects:  adds one entry to the result.
sub _file_outcome
{
	my ($result, $report, $ok, $error, %sent) = @_;

	my %entry = ('domain' => $report->{'domain'}, 'report_id' => $report->{'report_id'});
	if($ok) {
		push @{$result->{'sent'}}, { %entry, 'recipients' => $report->{'recipients'}, %sent };
	} else {
		push @{$result->{'failed'}}, { %entry, 'error' => $error };
	}
	return;
}

# Purpose:  note a domain that gets no report.
# Entry:    the result, the report, its message ids, the reason and dry_run.
# Exit:     nothing.
# Effects:  adds to the result; unless a dry run, stores an empty report so
#           that the messages are not looked at again.
sub _skip
{
	my ($self, $result, $report, $message_ids, $reason, $dry_run) = @_;

	push @{$result->{'skipped'}}, { 'domain' => $report->{'domain'}, 'reason' => $reason };
	return if($dry_run);

	@{$report}{'recipients', 'filename', 'content'} = ('', '', '');
	$self->_store_report($report, $message_ids, 'skipped', $reason);
	return;
}

sub _domains_with_unreported
{
	my ($self, $begin, $end) = @_;

	my $rows = $self->{'_dbh'}->selectcol_arrayref(q{
		SELECT DISTINCT COALESCE(NULLIF(m.policy_domain, ''), m.header_from) AS domain
		FROM messages m
		WHERE m.received >= ? AND m.received < ?
			AND NOT EXISTS (
				SELECT 1 FROM report_messages rm WHERE rm.message_id = m.id
			)
		ORDER BY domain
	}, undef, $begin, $end);

	return @$rows;
}

sub _messages_for_domain
{
	my ($self, $domain, $begin, $end) = @_;

	my $rows = $self->{'_dbh'}->selectall_arrayref(q{
		SELECT m.id, m.job, m.received, m.ip, m.header_from, m.envelope_from, m.p, m.sp,
			m.pct, m.adkim, m.aspf, m.rua, m.spf, m.align_dkim, m.align_spf, m.action
		FROM messages m
		WHERE COALESCE(NULLIF(m.policy_domain, ''), m.header_from) = ?
			AND m.received >= ? AND m.received < ?
			AND NOT EXISTS (
				SELECT 1 FROM report_messages rm WHERE rm.message_id = m.id
			)
		ORDER BY m.id
	}, { 'Slice' => {} }, $domain, $begin, $end);

	return @$rows;
}

sub _signatures_for
{
	my ($self, $message_id) = @_;

	# Run once per message, so compiled once
	my $sth = $self->{'_dbh'}->prepare_cached(q{
		SELECT domain, selector, result
		FROM signatures
		WHERE message_id = ?
		ORDER BY domain, selector, result, id
	});
	my $rows = $self->{'_dbh'}->selectall_arrayref($sth, { 'Slice' => {} }, $message_id);

	return @$rows;
}

sub _build_report
{
	my ($self, $domain, $begin, $end, $org_name, $email, $from, $latest, $messages) = @_;

	my $report_id = _new_report_id($domain, $begin, $end);
	my $xml = $self->_build_xml($domain, $begin, $end, $org_name, $email, $report_id, $latest, $messages);
	my $receiver = _address_domain($email) // _address_domain($from) // 'localhost';

	my $bytes = encode('UTF-8', $xml);
	my $gz;
	gzip \$bytes => \$gz or croak "Cannot compress report: $GzipError";

	return {
		'domain' => $domain,
		'report_id' => $report_id,
		'period_begin' => $begin,
		'period_end' => $end,
		'org_name' => $org_name,
		'email' => $email,
		'from_addr' => $from,
		'recipients' => '',
		'filename' => "$receiver!$domain!$begin!$end.xml.gz",
		'content' => encode_base64($gz, ''),
		'xml' => $xml,
		'message_count' => scalar(@$messages),
	};
}

sub _build_xml
{
	my ($self, $domain, $begin, $end, $org_name, $email, $report_id, $latest, $messages) = @_;

	my $p = _policy_name($latest->{'p'});
	# An unset sp is 0, whose letter names no policy, so it falls back to p
	my $sp = _policy_name($latest->{'sp'}, $p);
	my $adkim = _alignment_name($latest->{'adkim'});
	my $aspf = _alignment_name($latest->{'aspf'});
	my $pct = (defined($latest->{'pct'}) && $latest->{'pct'} =~ /\A\d+\z/ && $latest->{'pct'} <= 100)
		? $latest->{'pct'} : 100;

	my @records = $self->_group_messages($messages);

	my $xml = qq{<?xml version="1.0" encoding="UTF-8"?>\n};
	$xml .= qq{<feedback>\n};
	$xml .= _element(1, 'version', '1.0');
	$xml .= qq{  <report_metadata>\n};
	$xml .= _element(2, 'org_name', $org_name);
	$xml .= _element(2, 'email', $email);
	$xml .= _element(2, 'report_id', $report_id);
	$xml .= qq{    <date_range>\n};
	$xml .= _element(3, 'begin', $begin);
	$xml .= _element(3, 'end', $end);
	$xml .= qq{    </date_range>\n};
	$xml .= qq{  </report_metadata>\n};
	$xml .= qq{  <policy_published>\n};
	$xml .= _element(2, 'domain', $domain);
	$xml .= _element(2, 'adkim', $adkim);
	$xml .= _element(2, 'aspf', $aspf);
	$xml .= _element(2, 'p', $p);
	$xml .= _element(2, 'sp', $sp);
	$xml .= _element(2, 'pct', $pct);
	$xml .= _element(2, 'fo', '0');
	$xml .= qq{  </policy_published>\n};

	foreach my $record (@records) {
		my $spf_domain = length($record->{'envelope_from'})
			? $record->{'envelope_from'} : $record->{'header_from'};

		$xml .= qq{  <record>\n};
		$xml .= qq{    <row>\n};
		$xml .= _element(3, 'source_ip', $record->{'source_ip'});
		$xml .= _element(3, 'count', $record->{'count'});
		$xml .= qq{      <policy_evaluated>\n};
		$xml .= _element(4, 'disposition', $record->{'disposition'});
		$xml .= _element(4, 'dkim', $record->{'dkim'});
		$xml .= _element(4, 'spf', $record->{'spf'});
		$xml .= qq{      </policy_evaluated>\n};
		$xml .= qq{    </row>\n};
		$xml .= qq{    <identifiers>\n};
		$xml .= _element(3, 'envelope_from', $record->{'envelope_from'});
		$xml .= _element(3, 'header_from', $record->{'header_from'});
		$xml .= qq{    </identifiers>\n};
		$xml .= qq{    <auth_results>\n};

		foreach my $signature (@{$record->{'signatures'}}) {
			$xml .= qq{      <dkim>\n};
			$xml .= _element(4, 'domain', $signature->{'domain'});
			$xml .= _element(4, 'selector', $signature->{'selector'})
				if(length($signature->{'selector'}));
			$xml .= _element(4, 'result', $signature->{'result'});
			$xml .= qq{      </dkim>\n};
		}

		$xml .= qq{      <spf>\n};
		$xml .= _element(4, 'domain', $spf_domain);
		$xml .= _element(4, 'scope', 'mfrom');
		$xml .= _element(4, 'result', $record->{'spf_result'});
		$xml .= qq{      </spf>\n};
		$xml .= qq{    </auth_results>\n};
		$xml .= qq{  </record>\n};
	}

	$xml .= qq{</feedback>\n};

	return $xml;
}

sub _group_messages
{
	my ($self, $messages) = @_;

	my %groups;

	foreach my $message (@$messages) {
		# _signatures_for returns them in order, so equal sets already look
		# equal: there is nothing to sort again
		my @signatures = map {
			{
				'domain' => $_->{'domain'},
				'selector' => $_->{'selector'} // '',
				'result' => _dkim_result($_->{'result'}),
			}
		} $self->_signatures_for($message->{'id'});

		my $disposition = _disposition($message->{'action'});
		my $dkim = _pass_fail($message->{'align_dkim'});
		my $spf = _pass_fail($message->{'align_spf'});
		my $header_from = $message->{'header_from'} // '';
		my $envelope_from = $message->{'envelope_from'} // '';
		my $spf_result = _spf_result($message->{'spf'});
		my $source_ip = _normalize_ip($message->{'ip'});

		my $key = join("\x1f",
			$source_ip, $disposition, $dkim, $spf,
			$header_from, $envelope_from, $spf_result,
			map { join("\x1e", $_->{'domain'}, $_->{'selector'}, $_->{'result'}) } @signatures,
		);

		my $group = $groups{$key} ||= {
			'key' => $key,
			'count' => 0,
			'source_ip' => $source_ip,
			'disposition' => $disposition,
			'dkim' => $dkim,
			'spf' => $spf,
			'header_from' => $header_from,
			'envelope_from' => $envelope_from,
			'spf_result' => $spf_result,
			'signatures' => \@signatures,
		};
		$group->{'count'}++;
	}

	return sort {
		$a->{'source_ip'} cmp $b->{'source_ip'} || $a->{'key'} cmp $b->{'key'}
	} values %groups;
}

sub _store_report
{
	my ($self, $report, $message_ids, $status, $error) = @_;

	my $dbh = $self->{'_dbh'};
	$dbh->begin_work();
	my $ok = eval {
		$dbh->do(q{
			INSERT INTO reports (
				domain, report_id, period_begin, period_end, org_name, email,
				from_addr, recipients, filename, content, status, created_at,
				sent_at, error
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		}, undef,
			$report->{'domain'}, $report->{'report_id'},
			$report->{'period_begin'}, $report->{'period_end'},
			$report->{'org_name'}, $report->{'email'}, $report->{'from_addr'},
			$report->{'recipients'} // '', $report->{'filename'} // '',
			$report->{'content'} // '', $status, time(), undef, $error,
		);
		my ($id) = $dbh->selectrow_array('SELECT last_insert_rowid()');
		my $sth = $dbh->prepare('INSERT INTO report_messages (report_id, message_id) VALUES (?, ?)');
		foreach my $message_id (@$message_ids) {
			$sth->execute($id, $message_id);
		}
		$sth->finish();

		$report->{'id'} = $id;
		$report->{'status'} = $status;
		$dbh->commit();
		1;
	};
	if(!$ok) {
		my $store_error = $@ || 'Cannot store report';
		eval { $dbh->rollback(); };
		die $store_error;
	}

	return $report->{'id'};
}

sub _deliver_report
{
	my ($self, $report, $sendmail) = @_;

	return (0, 'Report has no ID') unless(defined($report->{'id'}));
	return (0, 'Report has no content') unless(length($report->{'content'} // ''));

	my @to;
	foreach my $recipient (split(/,\s*/, $report->{'recipients'} // '')) {
		return (0, "Invalid recipient: $recipient") unless(_valid_address($recipient));
		push @to, $recipient;
	}
	return (0, 'Report has no recipients') unless(@to);

	my $from = $report->{'from_addr'};
	my $filename = $report->{'filename'};
	my $domain = $report->{'domain'};
	my $report_id = $report->{'report_id'};
	# Good means: not empty, no leading "-" and no control character.  One
	# positive pattern says all three, and undef fails it as '' does.
	return (0, 'Report has an invalid header value')
		if(grep { ($_ // '') !~ /\A[^\x00-\x1f\x7f-][^\x00-\x1f\x7f]*\z/ }
			$from, $filename, $domain, $report_id);

	my %sent = map { $_ => 1 } grep { length } split(/,\s*/, $report->{'sent_recipients'} // '');
	my @pending = grep { !$sent{$_} } @to;
	if(!@pending) {
		$self->{'_dbh'}->do(
			"UPDATE reports SET status = 'sent', sent_at = COALESCE(sent_at, ?), error = NULL WHERE id = ?",
			undef, time(), $report->{'id'},
		);
		return (1, undef);
	}

	# Some systems hand a file that they cannot execute to the shell, which
	# can "succeed" without sending anything: Haiku does so for /dev/null.
	# Only a path is checked; a bare name is found on the search path.
	if($sendmail =~ m{[/\\]} && -e $sendmail && !(-f _ && -x _)) {
		return $self->_delivery_failed($report, "Cannot run $sendmail: not an executable file");
	}

	local $SIG{'PIPE'} = sub { };
	# Taint mode will not run a program with the caller's search path
	local @ENV{qw(PATH IFS CDPATH ENV BASH_ENV)} = @ENV{qw(PATH IFS CDPATH ENV BASH_ENV)};
	if(${^TAINT}) {
		delete @ENV{qw(IFS CDPATH ENV BASH_ENV)};
		$ENV{'PATH'} = $config{'safe_path'};
	}
	# Keep the caller's output record separator out of the email
	local $\;
	foreach my $recipient (@pending) {
		my $message = _build_message($report, [$recipient]);
		my $handle;
		if(!open($handle, '|-', $sendmail, '-t', '-f', $from)) {
			return $self->_delivery_failed($report, "Cannot run $sendmail: $!");
		}
		my $written = print {$handle} $message;
		my $closed = close($handle);
		if(!$written || !$closed) {
			my $status = $? >> 8;
			my $error = 'sendmail failed' . ($status ? " with status $status" : '');
			return $self->_delivery_failed($report, $error);
		}
		$sent{$recipient} = 1;
		my $sent_list = join(',', grep { $sent{$_} } @to);
		$self->{'_dbh'}->do(
			'UPDATE reports SET sent_recipients = ? WHERE id = ?',
			undef, $sent_list, $report->{'id'},
		);
	}

	$self->{'_dbh'}->do(
		"UPDATE reports SET status = 'sent', sent_at = ?, error = NULL, sent_recipients = ? WHERE id = ?",
		undef, time(), join(',', @to), $report->{'id'},
	);
	return (1, undef);
}

sub _build_message
{
	my ($report, $recipients) = @_;

	my $from = $report->{'from_addr'};
	my $filename = $report->{'filename'};
	my $domain = $report->{'domain'};
	my $report_id = $report->{'report_id'};
	my $from_domain = _address_domain($from) // 'localhost';
	my $submitter = _address_domain($report->{'email'}) // $from_domain;
	my $attachment = encode_base64(decode_base64($report->{'content'}), "\n");
	my $date = _rfc5322_date(time());
	my $boundary = sprintf('=_dmarc_%d_%d_%06d', time(), $$, int(rand(1_000_000)));
	my $to_header = join(', ', @$recipients);

	return join('',
		"From: $from\n",
		"To: $to_header\n",
		"Subject: Report Domain: $domain Submitter: $submitter Report-ID: <$report_id\@$from_domain>\n",
		"Date: $date\n",
		"Message-ID: <$report_id\@$from_domain>\n",
		"Auto-Submitted: auto-generated\n",
		"MIME-Version: 1.0\n",
		"Content-Type: multipart/mixed; boundary=\"$boundary\"\n",
		"\n",
		"This is a MIME-encapsulated message.\n",
		"\n",
		"--$boundary\n",
		"Content-Type: text/plain; charset=utf-8\n",
		"Content-Transfer-Encoding: 8bit\n",
		"\n",
		"This is a DMARC aggregate report for $domain\n",
		"generated at $date\n",
		"\n",
		"--$boundary\n",
		"Content-Type: application/gzip; name=\"$filename\"\n",
		"Content-Disposition: attachment; filename=\"$filename\"\n",
		"Content-Transfer-Encoding: base64\n",
		"\n",
		$attachment,
		"\n",
		"--$boundary--\n",
	);
}

sub _delivery_failed
{
	my ($self, $report, $error) = @_;

	$self->{'_dbh'}->do(
		"UPDATE reports SET status = 'failed', error = ? WHERE id = ?",
		undef, $error, $report->{'id'},
	);

	return (0, $error);
}

sub _day_bounds
{
	my $date = shift;

	my ($year, $month, $day) = $date =~ /\A([0-9]{4})-([0-9]{2})-([0-9]{2})\z/
		or croak "date must be YYYY-MM-DD: $date";

	my $begin = eval { timegm(0, 0, 0, $day, $month - 1, $year) };
	# eval returns undef if timegm died
	croak "Invalid date: $date" unless(defined($begin));
	# Still needed: timegm reads a year below 1000 as some other year
	my @check = gmtime($begin);
	croak "Invalid date: $date"
		unless($check[5] + 1900 == $year && $check[4] + 1 == $month && $check[3] == $day);

	return ($begin, $begin + $config{'seconds_per_day'});
}

sub _yesterday_utc
{
	my @then = gmtime(time() - $config{'seconds_per_day'});

	return sprintf('%04d-%02d-%02d', $then[5] + 1900, $then[4] + 1, $then[3]);
}

sub _new_report_id
{
	my ($domain, $begin, $end) = @_;

	return sprintf('%d-%d-%s', $begin, $end, substr(md5_hex(join(':', $domain, $begin, $end, time(), $$, rand())), 0, 16));
}

sub _rua_recipients
{
	my $rua = shift;

	my @recipients;
	my %seen;
	foreach my $line (split(/\n/, $rua // '')) {
		# RFC 7489 requires a comma inside a URI to be encoded, so
		# every bare comma separates two URIs.
		# The spaces are trimmed afterwards: a separator of /\s*,\s*/ is
		# retried at every space of a long run, which takes quadratic time
		foreach my $uri (split(/,/, $line)) {
			$uri =~ s/\A\s+//;
			$uri =~ s/\s+\z//;
			next unless($uri =~ /\Amailto:(.+)\z/i);
			my $address = $1;
			$address =~ s/\?.*\z//;
			# Removing the size limit and reading it are one operation
			my $limit;
			$limit = $1 * $RUA_UNITS{lc($2)} if($address =~ s/!([0-9]+)([kmgt]?)\z//i);
			next unless(_valid_address($address));
			next if($seen{$address}++);
			push @recipients, {
				'address' => $address,
				'limit' => $limit,
			};
		}
	}

	return @recipients;
}

# Purpose:  say whether an address domain needs no permission.
# Entry:    the address domain and the policy domain, in lower case.
# Exit:     true for the policy domain and its subdomains.
# Effects:  none.
sub _same_organization
{
	my ($host, $domain) = @_;

	return $host eq $domain || $host =~ /\.\Q$domain\E\z/;
}

# Purpose:  drop the unreached outside addresses of a waiting report that no
#           longer agree to receive it.
# Entry:    a row from pending_reports().
# Exit:     (true) to deliver it, (false) if no address is left and it is now
#           skipped, or (undef, error text) on a temporary DNS failure.
# Effects:  DNS queries.  May update the report row and $report.
sub _recheck_recipients
{
	my ($self, $report) = @_;

	my @all = split(/,\s*/, $report->{'recipients'} // '');
	my %sent = map { $_ => 1 } split(/,\s*/, $report->{'sent_recipients'} // '');
	my @keep;
	foreach my $address (@all) {
		# A damaged address is left for _deliver_report to report
		if(!$sent{$address} && _valid_address($address)) {
			my $host = _address_domain($address);
			if(!_same_organization($host, $report->{'domain'})) {
				my ($records, $error) = $self->_report_records($report->{'domain'}, $host);
				return (undef, $error) if(defined($error));
				next unless(@$records);
			}
		}
		push @keep, $address;
	}
	return 1 if(@keep == @all);

	$report->{'recipients'} = join(', ', @keep);
	$self->{'_dbh'}->do('UPDATE reports SET recipients = ? WHERE id = ?',
		undef, $report->{'recipients'}, $report->{'id'});
	return 1 if(@keep);

	$self->{'_dbh'}->do("UPDATE reports SET status = 'skipped', error = ? WHERE id = ?",
		undef, $config{'unauthorized'}, $report->{'id'});
	return 0;
}

# Purpose:  apply RFC 7489 section 7.1, so that a DMARC record cannot direct
#           reports at a domain which has not asked for them.
# Entry:    the policy domain and the targets from _rua_recipients().
# Exit:     (arrayref of targets allowed, undef), or (undef, error text) when
#           DNS could not give an answer.
# Effects:  queries DNS for targets outside the policy domain.
sub _authorized_recipients
{
	my ($self, $domain, $targets) = @_;

	my @allowed;
	my %seen;
	my %answers;
	foreach my $target (@$targets) {
		my $host = _address_domain($target->{'address'});
		my @use = ($target);

		# There is no public suffix list here, so only the policy domain
		# and its subdomains are known to belong to the same organization
		if(!_same_organization($host, $domain)) {
			# Several addresses at one domain need one question
			my ($records, $error) = @{ $answers{$host} //= [ $self->_report_records($domain, $host) ] };
			return (undef, $error) if(defined($error));
			@use = _apply_override($target, $host, $records);
		}
		push @allowed, grep { !$seen{$_->{'address'}}++ } @use;
	}

	return (\@allowed, undef);
}

# Purpose:  fetch the records by which $host agrees to take reports on $domain.
# Entry:    two domain names.
# Exit:     (arrayref of DMARC1 record texts, undef), empty if there is no
#           agreement, or (undef, error text) on a temporary DNS failure.
# Effects:  one DNS query.
# Major premise: only NOERROR and NXDOMAIN are answers.
# Conclusion: every other outcome, including a resolver that dies or cannot say
#   why, is an error with a reason that is not empty.
sub _report_records
{
	my ($self, $domain, $host) = @_;

	my $name = "$domain._report._dmarc.$host";
	# A name that cannot exist in DNS cannot hold an agreement
	return ([], undef) unless(defined(_clean_domain($host)) && length($name) <= $config{'max_name'});

	# A resolver that dies, or hands back nonsense, has not answered: that
	# must not stop the reports for other domains
	my ($rcode, @records);
	my $answered = eval {
		my $reply = $self->{'resolver'}->send($name, 'TXT');
		$rcode = $reply ? $reply->header->rcode() : $self->{'resolver'}->errorstring();
		$rcode ||= 'no reason given';
		if($rcode eq 'NOERROR') {
			@records = grep { /\Av\s*=\s*DMARC1\s*(?:;|\z)/ }
				map { join('', $_->txtdata()) }
				grep { $_->type() eq 'TXT' } $reply->answer();
		}
		1;
	};
	if(!$answered) {
		# The first line only, without where it was thrown
		# An exception may stringify to nothing
		$rcode = (split(/\n/, "$@"))[0] // '';
		$rcode =~ s{
			[ ]at[ ]
			(?: (?![ ]at[ ]) . )+   # a file name, stopping at another "at",
			                        # so each character is read only once
			[ ]line[ ] [0-9]+ \.?
			\z
		}{}x;
		$rcode ||= 'no reason given';
	}
	return (undef, "DNS lookup of $name failed: $rcode")
		unless($answered && ($rcode eq 'NOERROR' || $rcode eq 'NXDOMAIN'));

	return (\@records, undef);
}

# Purpose:  apply a receiver's rua override to one target.
# Entry:    the target, its domain and the records from _report_records().
# Exit:     the list of targets to use, which may be empty.
# Effects:  none.
sub _apply_override
{
	my ($target, $host, $records) = @_;

	return () unless(@$records);
	my @overrides = map { /;\s*rua\s*=\s*([^;]*)/i ? $1 : () } @$records;
	return ($target) unless(@overrides);

	# RFC 7489 does not let an override move reports to another host
	return map {
		{ 'address' => $_->{'address'}, 'limit' => $_->{'limit'} // $target->{'limit'} }
	} grep {
		_address_domain($_->{'address'}) eq $host
	} _rua_recipients(join("\n", @overrides));
}

sub _fit_rua_recipients
{
	my ($report, $targets) = @_;

	# The message differs between recipients only by the address in it, so
	# one is built per address length, and none for addresses with no limit
	my %size;
	return grep {
		!defined($_->{'limit'})
			|| ($size{length($_->{'address'})}
				//= length(_build_message($report, [ $_->{'address'} ]))) <= $_->{'limit'}
	} @$targets;
}

# Major premise: an address is printable ASCII, holds no header punctuation,
#   does not start with "-" and is local@domain.
# Impossible after this: an empty address, or one with space or a line break.
sub _valid_address
{
	my $address = shift;

	return 0 unless(defined($address));

	# A leading "-" could be taken for an option
	return ($address !~ /\A-/ && $address =~ $ADDRESS) ? 1 : 0;
}

sub _address_domain
{
	my $address = shift;

	# [^@]+ cannot match nothing, so a domain that is captured is not empty
	my ($domain) = ($address // '') =~ /\A.+\@([^\@]+)\z/;

	return defined($domain) ? lc($domain) : undef;
}

# Purpose:  say whether a value can be used as text.
# Entry:    any defined value.
# Exit:     true for a string, or an object that stringifies.
# Effects:  none.
sub _is_text
{
	my $value = shift;

	return !!(blessed($value) && overload::Method($value, '""')) if(ref($value));
	return ref(\$value) ne 'GLOB';
}

sub _check_header_text
{
	my ($name, $value) = @_;

	croak "$name is required" unless(defined($value) && length($value));
	croak "$name must be a string" unless(_is_text($value));
	croak "$name contains a control character" if($value =~ /[\x00-\x1f\x7f]/);

	return;
}

sub _rfc5322_date
{
	my $epoch = shift;

	my @then = gmtime($epoch);
	my @days = qw(Sun Mon Tue Wed Thu Fri Sat);
	my @months = qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec);

	return sprintf('%s, %02d %s %04d %02d:%02d:%02d +0000',
		$days[$then[6]], $then[3], $months[$then[4]], $then[5] + 1900,
		$then[2], $then[1], $then[0]);
}

sub _disposition
{
	my $action = shift;

	return 'reject' if(defined($action) && ($action == 0 || $action == 1));
	return 'quarantine' if(defined($action) && $action == 4);

	return 'none';
}

sub _pass_fail
{
	my $alignment = shift;

	return (defined($alignment) && $alignment == 4) ? 'pass' : 'fail';
}

# Major premise: only the letters n, q and r name a policy.
# Conclusion: undef, '', 0 and anything else all fall back.
sub _policy_name
{
	my ($value, $fallback) = @_;

	return $POLICY_NAMES{_first_letter($value // '')} // $fallback // 'none';
}

sub _alignment_name
{
	my $value = shift;

	# '' has no letter, so undef needs no test of its own: all but s is relaxed
	return _first_letter($value // '') eq 's' ? 's' : 'r';
}

# Purpose:  read a policy or alignment value from the history file.
# Entry:    a defined value: a letter's ASCII code, or a word.
# Exit:     the first letter, or '' for a number that is not ASCII.
# Effects:  none.
sub _first_letter
{
	my $value = shift;

	my $letter = '';
	if($value !~ /\A-?\d+\z/) {
		$letter = substr(lc($value), 0, 1);
	} elsif($value >= 0 && $value <= 127) {
		# chr() dies on an absurdly large number
		$letter = chr($value);
	}

	return $letter;
}

# Every key is a whole number, so only a whole number can find one: the lookup
# is its own type check
sub _spf_result
{
	my $code = shift;

	return $SPF_RESULT_NAMES{$code // ''} // 'none';
}

# Every key is a whole number, so only a whole number can find one: the lookup
# is its own type check
sub _dkim_result
{
	my $code = shift;

	return $DKIM_RESULT_NAMES{$code // ''} // 'none';
}

sub _history_tail_hash
{
	my ($fh, $offset) = @_;

	my $length = $offset < $config{'tail'} ? $offset : $config{'tail'};
	return md5_hex('') if($length == 0);

	return undef unless(seek($fh, $offset - $length, SEEK_SET));
	my $tail = '';
	my $read = read($fh, $tail, $length);
	return undef unless(defined($read) && $read == $length);

	return md5_hex($tail);
}

# Major premise: an address either ends in four numbers (IPv4, or IPv4 within
#   IPv6), or has ":" and no "." (plain IPv6).
# Conclusion: anything else, including '' and 1.2.3, need not reach inet_pton.
sub _valid_ip
{
	my $ip = shift;

	return 0 unless(defined($ip) && $ip !~ /[^0-9A-Fa-f:.]/);
	# inet_pton on Windows also accepts short forms such as 1.2.3
	return 0 unless($ip =~ $ENDS_IN_IPV4 || ($ip =~ /:/ && $ip !~ /\./));

	return (defined(eval { inet_pton(AF_INET, $ip) })
		|| defined(eval { inet_pton(AF_INET6, $ip) })) ? 1 : 0;
}

sub _normalize_ip
{
	my $ip = shift;

	return '' unless(defined($ip));
	if($ip =~ /:/ && $ip !~ /%/) {
		my $packed = eval { inet_pton(AF_INET6, $ip) };
		# inet_pton gives all 16 bytes or nothing
		if(defined($packed)) {
			return join(':', map { sprintf('%04x', $_) } unpack('n8', $packed));
		}
	}

	return $ip;
}

sub _element
{
	my ($indent, $name, $value) = @_;

	return ('  ' x $indent) . "<$name>" . _xml_escape($value) . "</$name>\n";
}

sub _xml_escape
{
	my $text = shift // '';

	$text =~ s/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]//g;
	$text =~ s/&/&amp;/g;
	$text =~ s/</&lt;/g;
	$text =~ s/>/&gt;/g;
	$text =~ s/"/&quot;/g;
	$text =~ s/'/&apos;/g;

	return $text;
}

# Major premise: a domain is dot-separated labels, at most 253 bytes long.
# The pattern needs at least one character, so "not empty" follows from it.
sub _clean_domain
{
	my $domain = _clean_text(shift);

	return undef unless(defined($domain));
	$domain = lc($domain);
	$domain =~ s/\.\z//;

	return (length($domain) <= $config{'max_name'}
		&& $domain =~ $DOMAIN)
		? $domain : undef;
}

sub _clean_text
{
	my $text = shift;

	return undef unless(defined($text));
	$text =~ s/\A\s+//;
	$text =~ s/\s+\z//;
	$text =~ s/[\x00-\x1f\x7f]/ /g;

	return $text;
}

sub _int_value
{
	my $value = shift;

	return undef unless(defined($value));
	$value =~ s/\A\s+//;
	$value =~ s/\s+\z//;
	# A longer number would silently become floating point
	return undef unless($value =~ /\A-?\d{1,18}\z/);

	return 0 + $value;
}

1;

__END__

=head1 DATABASE

The SQLite database has these tables:

=over 4

=item C<import_state>

The path, inode and byte offset last read from each history file.

=item C<messages>

One row per imported message, with the fields from the OpenDMARC history file.

=item C<signatures>

One row per DKIM signature listed in the history file.

=item C<reports>

One row per generated report, including the gzip-compressed XML as base64 and
the delivery status.

=item C<report_messages>

The messages included in each report, so that a message is never reported
twice.

=back

Imported messages are never deleted.  Indexes keep the time to report one day
independent of how many older messages are stored, when SQLite is version 3.9
or later.  With an older SQLite, reports are the same but slower to build when
many domains send mail.  A large database takes a while to open the first time
a new index is made.

=head1 CODE MAPPINGS

OpenDMARC stores numeric result codes in its history file.  This module maps
them to the values that RFC 7489 allows in a report:

=over 4

=item DKIM and SPF alignment

C<4> is C<pass>; everything else is C<fail>.

=item Disposition

C<0> and C<1> are C<reject>, C<4> is C<quarantine>, and everything else is
C<none>.

=item SPF authentication result

C<0> pass, C<2> softfail, C<3> neutral, C<4> temperror, C<5> permerror,
C<6> none, C<7> fail, C<8> fail, C<9> permerror, C<10> pass, C<12> fail;
anything else is C<none>.

=item DKIM authentication result

C<0> pass, C<2> fail, C<3> neutral, C<4> temperror, C<5> permerror,
C<6> none, C<7> fail, C<8> policy, C<9> permerror, C<10> pass, C<12> fail;
anything else is C<none>.

=back

The C<p> value is mapped to C<none>, C<quarantine> or C<reject>.  An
unspecified C<sp> uses C<p>, and unspecified C<adkim> and C<aspf> use C<r>.
A missing or out-of-range C<pct> is reported as C<100>.

=head1 LIMITATIONS

=over 4

=item *

There is no public suffix list, so an address at a parent or sibling of the
policy domain is treated as external.  A report to it is sent only if it
publishes the RFC 7489 section 7.1 record.

=item *

Each run reports one UTC day.  Messages from a day that was missed, or imported
after its report was built, are reported only if that day is run again with
C<date>.

=item *

The published policy, the reporting addresses, and whether a domain is skipped
all come from the newest message of the day.

=item *

Lines that are still unread when the history file is rotated are lost.  A file
named by two different paths is imported twice.

=item *

Nothing is ever deleted from the database, and a failed report is retried on
every run with no limit.

=item *

An error while storing one domain's report stops the run, so later domains are
not processed.

=item *

There is no time limit on C<sendmail>.  If it never finishes, neither does the
run, and later runs wait for the send lock.

=item *

Percent-encoded characters in C<rua> addresses are not decoded.

=item *

C<org_name> must be a character string.  A string of UTF-8 bytes is encoded a
second time.

=back

=head1 COMPARISON WITH Mail::DMARC

L<Mail::DMARC|https://metacpan.org/pod/Mail::DMARC> is a larger DMARC
package.  It validates messages, stores and parses aggregate reports, and
sends reports.  Its report module is
L<Mail::DMARC::Report|https://metacpan.org/pod/Mail::DMARC::Report>.  It
stores data in SQLite, MySQL or PostgreSQL.  It needs Perl
5.36 or later and many CPAN modules for full reporting, such as
C<DBD::SQLite>, C<XML::LibXML> and C<Email::Sender::Simple>.  It does not
include a Sendmail milter.  You must call it from another filter or milter.

This module does only the reporting side.  It reads the history file from the
OpenDMARC milter and sends aggregate reports through the local Sendmail.  It
needs Perl 5.16 or later and a few CPAN modules.  It does not check DMARC or DKIM,
parse received reports or use a database server.  OpenDMARC needs a DKIM
filter such as OpenDKIM; L<Mail::DMARC::Reporter::Installation> shows how to install and
configure both filters.  It stores data in a local SQLite file.

Use C<Mail::DMARC> if you want validation and reporting in one package, or if
you do not use OpenDMARC.  Use this module if OpenDMARC already checks your
mail and you only need aggregate reports.

=head1 SEE ALSO

=over 4

=item * L<Configure an Object at Runtime|Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/Mail-DMARC-Reporter/coverage/>

=item * L<Mail::Send::DKIM>

=item * L<Log::Dispatch::Email::DKIM>

=back

L<Mail::DMARC|https://metacpan.org/pod/Mail::DMARC>,
L<Mail::DMARC::Report|https://metacpan.org/pod/Mail::DMARC::Report>,
L<OpenDMARC|https://github.com/trusteddomainproject/OpenDMARC>,
RFC 7489, C<dmarc-import-history>, C<dmarc-send-reports>.

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 STATE DIAGRAM

A I<state> is the situation something is in.  An arrow shows what moves it to
another state.

=head2 A message

	  line in the history file
	             |
	             | import_history
	             v
	    +-----------------+  no action line yet, or no newline
	    | complete?       |-------> WAITING: read again by the next
	    +-----------------+         import_history
	             | yes
	             v
	    +-----------------+  no valid From: domain, address,
	    | usable?         |-------> IGNORED: never stored
	    +-----------------+         time or job
	             | yes (stored in the messages table)
	             v
	    +-----------------+<------- DNS could not answer: the domain is
	    |   UNREPORTED    |         listed in "failed", nothing is stored
	    +-----------------+
	             | send_reports for the message's UTC day
	             | (dry_run: no change, only a preview)
	             |
	      +------+---------------------------+
	      |                                  |
	      | no address may receive it,       | a report is built
	      | or all are too small             | and stored
	      v                                  v
	  SKIPPED (final)                  report: PENDING

=head2 A report

	                  PENDING  (stored, not yet delivered)
	                     |
	                     | sendmail runs, once for each recipient
	          +----------+-----------+
	          |                      |
	          | every one accepted   | one fails
	          v                      v
	        SENT (final)          FAILED (error is saved)
	          ^                      |
	          |                      | next send_reports that is not a
	          +----------------------+ dry run, for any date: only the
	            all the rest accepted  recipients not yet reached
	                                   (still failing: stays FAILED)

Before a PENDING or FAILED report is tried again, outside addresses not yet
reached are asked for permission once more.  If none still agrees, and no
address is left, the report becomes SKIPPED (final).

If the program stops during sending, the report stays PENDING and the next run
sends it.  A damaged report row (see MESSAGES under send_reports) is listed in
C<failed> and keeps its state.

=head2 Transitions

	From        Trigger                      To          Effect
	----------  ---------------------------  ----------  -------------------------
	(none)      new                          (ready)     database and tables made
	history     import_history               UNREPORTED  message stored, position
	                                                     in the file saved
	history     import_history fails         (history)   nothing is stored
	UNREPORTED  send_reports, dry_run        UNREPORTED  preview returned
	UNREPORTED  send_reports, DNS failure    UNREPORTED  listed in failed
	UNREPORTED  send_reports, no recipient   SKIPPED     reason saved
	UNREPORTED  send_reports                 PENDING     report saved
	PENDING     sendmail accepts all         SENT        time of sending saved
	PENDING     sendmail fails               FAILED      error saved
	FAILED      later send_reports succeeds  SENT        listed with retried => 1
	PENDING or  send_reports, no address     SKIPPED     reason saved
	FAILED      still agrees to receive it
	any report  pending_reports              (same)      PENDING and FAILED listed

=head1 FORMAL SPECIFICATION

This part is for readers who know Z notation, a mathematical way to say what an
operation changes.  You do not need it to use the module.

=head2 new

	New ≙ [ db? : PATH; self! : Reporter |
		db? ≠ ⟨⟩ ∧ ';' ∉ ran db? ∧ self!.db = db? ∧ tables ⊆ schema(db?) ]

=head2 import_history

	Import ≙ [ ΔDatabase; path? : PATH; count! : ℕ |
		let new == complete(unread(path?)) •
			messages' = messages ⁀ valid(new) ∧ count! = #(valid(new)) ]

=head2 pending_reports

	Pending ≙ [ ΞDatabase; rows! : seq Report |
		ran rows! = { r : reports | r.status ∈ {pending, failed} } ∧
		∀ i, j : dom rows! | i < j • (rows! i).id < (rows! j).id ]

=head2 send_reports

	Send ≙ [ ΔDatabase; date? : DATE; dry? : 𝔹; result! : Result |
		let U == { m : messages | day(m) = date? ∧ m ∉ ⋃ ran covered } •
			(dry? ⇒ reports' = reports ∧ result!.sent = ⟨⟩) ∧
			(∀ d : policy⦇U⦈ • d ∈ domains(result!.sent ⁀ result!.failed
				⁀ result!.skipped ⁀ result!.previews)) ]

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
