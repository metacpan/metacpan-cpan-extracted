package Email::Abuse::Investigator::DMARC;

use strict;
use warnings;
use autodie;

use Carp qw(croak);
use File::Basename qw(basename);
use File::Path qw(make_path);
use File::Spec;
use JSON::PP;
use Params::Get;
use Params::Validate::Strict 0.44;
use Readonly;
use XML::PP;

BEGIN { $Sub::Private::config{mode} = 'enforce' }
use Sub::Private;
use Sub::Protected;

=head1 NAME

Email::Abuse::Investigator::DMARC - Read DMARC aggregate reports and list the
addresses that sent mail for a domain

=head1 VERSION

Version 0.15

=cut

our $VERSION = '0.15';

=head1 SYNOPSIS

B<Pattern 1: list what a report says>

	use Email::Abuse::Investigator::DMARC;

	# The addresses that send mail for your own domains
	my $dmarc = Email::Abuse::Investigator::DMARC->new(
		ours => [ '192.0.2.10', '192.0.2.11' ],
	);

	$dmarc->parse_report('report.xml');

	foreach my $record ($dmarc->records()) {
		printf "%s sent %d message(s) for %s, dkim=%s spf=%s\n",
			$record->{source_ip}, $record->{count}, $record->{domain},
			$record->{dkim}, $record->{spf};
	}

B<Pattern 2: read many reports, and skip the bad ones>

	foreach my $file (glob('reports/*')) {    # .xml, .gz and .zip
		eval { $dmarc->parse_report($file); 1 }
			or warn "Skipped $file: $@";
	}

	foreach my $bad ($dmarc->forgeries()) {
		print "forged by $bad->{source_ip}\n";
	}

B<Pattern 3: find who to complain to>

	# One group for each abuse desk.  This needs the network.
	foreach my $group ($dmarc->abuse_groups()) {
		printf "%s: %d message(s) from %d address(es)\n",
			length($group->{contact}) ? $group->{contact} : '(no contact found)',
			$group->{total}, scalar(@{ $group->{ips} });
	}

B<Pattern 4: write X-ARF files>

	my @files = $dmarc->xarf(
		dir     => 'out',
		contact => 'alerts@example.org',    # who is complaining
	);

=head1 DESCRIPTION

DMARC is a way for the owner of a domain to say how mail that claims to come
from that domain should be checked.  Mail providers send the owner a daily
B<aggregate report>, an XML file that lists which IP addresses sent mail using
the domain, how many messages, and whether two checks (SPF and DKIM) passed.

This class reads those files and turns them into a simple list of B<records>,
one for each sending address in each report.  It then sorts the records:

=over 4

=item * your own mail that passed

=item * your own mail that failed, which means something in your setup is wrong

=item * mail from an unknown address that passed, which a person should check

=item * B<forgeries>: mail from an unknown address that failed both checks

=back

Last, it finds who owns each forging address and groups the forgeries by that
owner's B<abuse desk> (the email address for complaints), so that one company
gets one complaint.  It can write the complaints as B<X-ARF> files, a JSON
format that abuse desks understand.

Reading reports needs no network.  C<abuse_groups()> and C<xarf()> look up
addresses on the internet.  Nothing is ever sent by this class: the
C<submit_dmarc_report> script does that, and C<dmarc_abuse> writes files.

=head1 COMMON PITFALLS

=over 4

=item * B<List every address that sends your mail> in C<ours>.  A missing one
makes your own failing mail look like a forgery.  Each must be written exactly
as reports write it: ranges such as C<192.0.2.0/24> are not understood, and
two spellings of one IPv6 address do not match each other.

=item * B<A string is a file name or XML text.>  A string with no C<< < >> and
no new line is taken as a file name.

=item * B<Records pile up.>  Each C<parse_report()> adds to the object.  If you
read the same file twice, its message counts are counted twice.  Use a new
object to start again.

=item * B<Missing values are not undef.>  A missing tag gives an empty string,
and a missing number gives 0.  C<0> can therefore mean "not given".

=item * B<Some records have no address.>  They are never forgeries.

=item * B<An empty contact means nobody to send to.>  Test
C<length($group-E<gt>{contact})>, not C<defined>.

=item * B<abuse_groups() does the lookups again> on every call.  Keep the
result, and give it to C<xarf()> as C<groups>.

=item * B<xarf() replaces files> that have the same name.

=back

=head1 ENCODING

=over 4

=item * A report read from a B<file>, or given as UTF-8 B<bytes>, produces
values that are bytes.  A report given as decoded Perl B<text> produces
characters.  Non-ASCII letters and emoji survive in both.

=item * B<Known problem:> C<xarf()> encodes its JSON as UTF-8.  When the values
are bytes, which includes every report read from a file, non-ASCII text such as
a reporter's name is encoded twice and looks garbled in the JSON.  The evidence
(the report file itself) is not affected.

=item * Report files should be UTF-8 or ASCII.  Other character sets are not
converted.

=item * C<ours> and C<contact> should be ASCII.

=item * Control characters in report values are removed.

=back

=cut

# A report that is larger than this is not a report, it is a mistake.
Readonly::Scalar my $MAX_FILE_BYTES => 5 * 1024 * 1024;

# Largest XML text accepted, after it is unpacked from .gz or .zip.
Readonly::Scalar my $MAX_XML_BYTES => 5 * 1024 * 1024;

# The policy tags every record carries.  A missing tag is an empty string.
Readonly::Array my @POLICY_TAGS => qw(p sp pct adkim aspf);

# Seconds to wait on a network call
Readonly::Scalar my $DEFAULT_TIMEOUT => 10;

# Values the class passes through unchanged, as empty strings, when a report
# leaves them out.  Yahoo reports have no sp tag, for example.
Readonly::Scalar my $EMPTY => '';

# The one result that means a check passed
Readonly::Scalar my $PASS => 'pass';

# Domain endings tried when an owner name has to be turned into a hostname:
# "DigitalOcean, LLC" is asked about as digitalocean.com, digitalocean.net and
# so on.  The provider table answers the questions it knows.
Readonly::Array my @PROVIDER_HOST_SUFFIXES => qw(.com .net .org .co.uk);

=head1 METHODS

=head2 new

	my $dmarc = Email::Abuse::Investigator::DMARC->new(
		ours => [ '192.0.2.10' ],
	);

Makes a new, empty DMARC reader.  It holds no records until C<parse_report()>
is called.

=head3 Arguments

=over 4

=item C<ours> (arrayref of strings, required)

The addresses that send mail for your domains.  A later step uses this list to
tell your own mail from a forgery, and a wrong guess there would call your own
mail abuse, so the list is required.

An empty list is refused.

=item C<timeout> (integer, default 10)

Seconds to wait on one network call, used by the lookups that
C<abuse_groups()> makes.

=back

=head3 Returns

A blessed C<Email::Abuse::Investigator::DMARC> object.

=head3 Side Effects

None.  No file is opened and no network call is made.

=head3 API SPECIFICATION

=head4 Input

    {
        ours    => { type => 'arrayref', element_type => 'string' },
        timeout => { type => 'integer', optional => 1, min => 0 },
    }

=head4 Output

    { type => 'object', isa => 'Email::Abuse::Investigator::DMARC' }

=cut

sub new {
	my $class = shift;

	my $params = Params::Validate::Strict::validate_strict({
		'args' => Params::Get::get_params(undef, \@_) || {},
		'schema' => {
			# Optional here only so that the missing list gets the message
			# below, which says why the list is needed.
			'ours' => {
				'type'         => 'arrayref',
				'element_type' => 'string',
				'optional'     => 1,
			},
			'timeout' => {
				'type'     => 'integer',
				'optional' => 1,
				'min'      => 0,
			},
		},
	});

	croak('ours is required: give the addresses that send mail for your domains')
		unless(defined($params->{'ours'}) && @{ $params->{'ours'} });

	foreach my $address (@{ $params->{'ours'} }) {
		croak('ours holds an empty address') unless(length($address));
	}

	return bless {
		'ours'     => [ map { lc($_) } @{ $params->{'ours'} } ],
		'timeout'  => $params->{'timeout'} // $DEFAULT_TIMEOUT,
		'_records' => [],
		'_files'   => [],
	}, $class;
}

=head2 parse_report

	$dmarc->parse_report('/home/me/dmarc-archive/report.xml');
	$dmarc->parse_report(\$xml_text);
	$dmarc->parse_report($xml_text);

Reads one DMARC aggregate report and adds its records to the object.

Call it again to read more reports: records from every report are kept, in
the order the reports were read, and in document order within one report.

=head3 Arguments

=over 4

=item C<source> (string or scalar reference, required)

One of three things:

=over 8

=item * a file name, or the XML text itself

A plain string that has no C<< < >> and no newline is taken as a file name.
Anything else is taken as XML text.

=item * a scalar reference to XML text

=back

=back

=head3 Returns

The object itself, so calls can be chained.

=head3 Side Effects

Reads one file when a file name is given.  Makes no network call.

=head3 Notes

=over 4

=item *

A report that is not XML, or whose root element is not C<feedback>, is
refused with C<not a DMARC report>.  A report with no records is accepted:
a quiet day still produces a report.

=item *

A missing or empty C<source> is refused.  A file that cannot be read is
refused, and the message names the file.

=item *

A file named C<*.gz> or C<*.zip> is unpacked first, because a reporter may
compress a report.  A C<*.zip> file may hold more than one entry: the entry
named C<*.xml> is read, and the first entry when none is named that way.

=item *

Files larger than 5 MB, XML text larger than 5 MB, and text that unpacks to more
than 5 MB, are refused.

=back

=head3 API SPECIFICATION

=head4 Input

    { source => { type => [ 'string', 'scalarref' ], position => 0 } }

=head4 Output

    { type => 'object', isa => 'Email::Abuse::Investigator::DMARC' }

=cut

sub parse_report {
	my $self = shift;

	# Say what is missing here: Params::Get's own complaint is about its
	# calling convention, not about the report a caller wanted to read.
	croak('parse_report() needs a file name or XML text') unless(@_);

	my $args = Params::Get::get_params('source', \@_);
	my $source = $args->{'source'};

	croak('parse_report() needs a file name or XML text') unless defined $source;
	croak('parse_report() needs a string or a scalar reference, not another kind of reference')
		if(ref($source) && ref($source) ne 'SCALAR');

	my $xml;
	my $file = $EMPTY;
	if(ref($source) eq 'SCALAR') {
		$xml = $$source;
	} elsif($source =~ /[\n<]/) {
		$xml = $source;
	} else {
		$file = $source;
		$xml = $self->_read_file($file);
	}

	croak('parse_report() needs XML text, or a file that holds XML')
		unless(defined($xml) && $xml =~ /\S/);

	my $doc = $self->_parse_xml($xml, $file);
	$self->_add_report($doc, $file);

	return $self;
}

=head2 records

	my @records = $dmarc->records();

Returns every record read so far, as a list of hashrefs.

Each hashref has these keys:

	reporter      org_name of the reporter, or its e-mail when org_name is empty
	report_id     the reporter's id for the report
	domain        the domain the report is about
	begin         start of the period, as a UNIX time (0 when missing)
	end           end of the period, as a UNIX time (0 when missing)
	policy        hashref with keys p, sp, pct, adkim and aspf
	source_ip     the address that sent the mail
	count         how many messages came from that address (0 when missing)
	disposition   what the policy asked for: none, quarantine or reject
	dkim          pass, fail and so on, as the policy saw it
	spf           pass, fail and so on, as the policy saw it
	header_from   the From domain of the messages
	dkim_auth     arrayref of { domain, selector, result }
	spf_auth      arrayref of { domain, result }
	source_file   the file the record came from, or an empty string

A tag the report leaves out is an empty string, never C<undef>, so report code
can print it without a warning.  C<pct> is a number when the report gives one.
C<begin>, C<end> and C<count> are 0 when the report gives no value.

C<dkim_auth> and C<spf_auth> are arrayrefs because a record may carry more
than one result.  They are empty arrayrefs when the report carries none.

=head3 Arguments

None.

=head3 Returns

A list of hashrefs, empty before the first C<parse_report()> call.

=head3 Side Effects

None.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub records {
	my $self = $_[0];

	return @{ $self->{'_records'} };
}

=head2 classification

	my $class = $dmarc->classification($record);

Says what one record is.  The answer is one of these four words:

=over 4

=item C<ours>

The source address is in C<ours>, and DKIM or SPF passed.  This is your own
mail, sent properly.

=item C<forgery>

The source address is not in C<ours>, and neither DKIM nor SPF passed.

=item C<unknown>

The source address is not in C<ours>, but DKIM or SPF passed.  Something
passes DMARC for your domain and you may not know what it is.  Look at it by hand:
it is not proven abuse.

A record with no source address is also C<unknown>.  There is no address to
report, so it cannot be a forgery.

=item C<own_failure>

The source address is in C<ours>, and neither DKIM nor SPF passed.  Your own
mail, failing.  That is a configuration problem to fix, not abuse to report.

=back

An address counts as yours only when it matches an entry in C<ours> exactly.
A CIDR block or a range is not matched in this step.

=head3 Arguments

=over 4

=item C<record> (hashref, required)

One record, as C<records()> returns them.  A record with missing keys is
treated as if those keys held an empty string, so a report from a new
reporter cannot make the check die.

=back

=head3 Returns

One of C<ours>, C<forgery>, C<unknown> or C<own_failure>.

=head3 Side Effects

None.

=head3 API SPECIFICATION

=head4 Input

    { record => { type => 'hashref', position => 0 } }

=head4 Output

    { type => 'string', memberof => [ qw(ours forgery unknown own_failure) ] }

=cut

sub classification {
	my $self = shift;
	my $record = shift;

	croak('classification() needs one record, as records() returns them')
		unless(ref($record) eq 'HASH');

	my $ip = $record->{'source_ip'} // $EMPTY;

	# No address means no one to blame
	return 'unknown' unless(length($ip));

	my $passed = ($record->{'dkim'} // $EMPTY) eq $PASS
		|| ($record->{'spf'} // $EMPTY) eq $PASS;

	if($self->_is_ours($ip)) {
		return $passed ? 'ours' : 'own_failure';
	}

	return $passed ? 'unknown' : 'forgery';
}

=head2 forgeries

	my @bad = $dmarc->forgeries();

Every record that C<classification()> calls a forgery.  These are the records
worth an abuse report: an address that is not yours, sending mail for your domain,
with both checks failing.

There is one entry per record, as hashrefs with the same keys that
C<records()> returns.  An address that forged in three reports appears three
times, because step 3 groups records by abuse contact.

=head3 Arguments

None.

=head3 Returns

A list of hashrefs, in the order the reports were read.  Empty when no record
is a forgery.

=head3 Side Effects

None.  C<parse_report()> must have been called first.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub forgeries {
	my $self = $_[0];

	return grep { $self->classification($_) eq 'forgery' } $self->records();
}

=head2 unknown_senders

	my @look = $dmarc->unknown_senders();

Every record from an address that is not yours, where DKIM or SPF passed.  The
DMARC check says these are not abuse, but the sender is unknown, so they
need a person to look at them.  A record with no source address is included.

=head3 Arguments

None.

=head3 Returns

A list of hashrefs, in the order the reports were read.

=head3 Side Effects

None.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub unknown_senders {
	my $self = $_[0];

	return grep { $self->classification($_) eq 'unknown' } $self->records();
}

=head2 own_failures

	my @broken = $dmarc->own_failures();

Every record from one of your addresses where both DKIM and SPF failed.  This is your own mail, sent badly: a key, a selector or an SPF record needs a fix.  It is
not abuse, and no abuse desk should be told about it.

=head3 Arguments

None.

=head3 Returns

A list of hashrefs, in the order the reports were read.

=head3 Side Effects

None.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub own_failures {
	my $self = $_[0];

	return grep { $self->classification($_) eq 'own_failure' } $self->records();
}

=head2 abuse_groups

	my @groups = $dmarc->abuse_groups();

Takes every forgery, finds who owns the source address, and puts the records
that go to the same abuse desk into one group.  Six addresses at one hoster
become one group, not six.

Each group is a hashref:

	contact     the abuse e-mail address, lower case; empty when none was found
	org         the organisation that owns the addresses
	form        the web form to use instead of e-mail, when the owner has one
	form_first  true when the group must go through the form
	note        the provider table's advice for this owner
	ips         an arrayref of { ip, count, rdns, org, country }
	total       how many messages the group stands for

C<org> is the name from the provider table when the table knows the owner, and
the name WHOIS gave otherwise, so a group is labelled C<DigitalOcean> rather
than C<DIGITALOCEAN-157-230-0-0>.  The C<org> of each entry in C<ips> is
always the raw name from WHOIS, so the network name is not lost.

An address that appears in more than one report appears once in C<ips>, with
its counts added.  C<total> is the sum of those counts.

An address at a registry, such as C<no-email@apnic.net> or C<abuse@ripe.net>,
is a referral and never the owner's abuse desk, so it does not become a
contact.

A group whose C<contact> is empty means no abuse address was found.  Those
records need a person; they are not ready to send.  When the contact is empty
the owner name keeps the records apart, and when that is empty too the address
does, so unrelated forgeries never share a group.

Groups come back in the order their first record was read, so the output is
the same on every run.

=head3 Arguments

None.  C<parse_report()> must have been called first.

=head3 Returns

A list of hashrefs, empty when there is no forgery.

=head3 Side Effects

One reverse-DNS, RDAP or WHOIS lookup per forgery address, unless the lookup
method is replaced (see L</SUBCLASSING>).  Results may come from the parent
class's one-hour cache.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub abuse_groups {
	my $self = $_[0];

	my (%by_contact, @order);
	foreach my $record ($self->forgeries()) {
		my $ip = $record->{'source_ip'};
		my $found = $self->_lookup_contact($ip) || {};

		my $contact = lc($found->{'abuse'} // $EMPTY);

		# A WHOIS answer can name the network, not the company, as
		# DIGITALOCEAN-157-230-0-0 does, so the provider table's name is
		# preferred for the group.  Each address keeps the raw name.
		my $owner = $found->{'owner'};
		$owner = $found->{'org'} unless(defined($owner) && length($owner));
		$owner //= $EMPTY;

		# One group per abuse desk.  When no desk was found, records are kept
		# apart by owner, and by address when even the owner is unknown, so
		# that unrelated forgeries are never added to one pile.
		my $key = length($contact) ? $contact : lc($owner);
		$key = $ip unless(length($key));

		if(!exists($by_contact{$key})) {
			$by_contact{$key} = {
				'contact'    => $contact,
				'org'        => $owner,
				'form'       => $found->{'form'} // $EMPTY,
				'form_first' => length($found->{'form'} // $EMPTY) ? 1 : 0,
				'note'       => $found->{'note'} // $EMPTY,
				'ips'        => [],
				'total'      => 0,
				'_seen'      => {},
			};
			push @order, $key;
		}

		my $group = $by_contact{$key};
		my $entry = $group->{'_seen'}{$ip};
		if(!$entry) {
			$entry = {
				'ip'      => $ip,
				'count'   => 0,
				'rdns'    => $found->{'rdns'} // $EMPTY,
				'org'     => $found->{'org'} // $EMPTY,
				'country' => $found->{'country'} // $EMPTY,
			};
			$group->{'_seen'}{$ip} = $entry;
			push @{ $group->{'ips'} }, $entry;
		}

		my $count = $record->{'count'} // 0;
		$entry->{'count'} += $count;
		$group->{'total'} += $count;
	}

	my @groups;
	foreach my $key (@order) {
		my $group = $by_contact{$key};
		delete($group->{'_seen'});
		push @groups, $group;
	}

	return @groups;
}

=head2 xarf

	my @files = $dmarc->xarf(
		dir     => "$ENV{HOME}/dmarc-abuse/2026-12-12",
		contact => 'alerts@example.org',
	);

Writes X-ARF reports, the JSON files that an abuse desk can act on.  One file
is written for each address in each abuse group and each domain it forged,
because one abuse desk watches one address at a time.  The original DMARC report goes into each file
as base64 evidence.

Files go in a subdirectory of C<dir> named after the format, so a run with
C<format =E<gt> 'v3'> writes C<DIR/v3/> and leaves C<DIR/v4/> alone.  The name
of a file is the domain, the first day of the report period and the address:
C<bandsman.co.uk-2026-12-12-64.227.112.18.xarf.json>.  The domain and the
address come from the report, so characters that are not safe in a file name
are replaced, and the colons of an IPv6 address become hyphens.

A run over the same report twice writes the same bytes, so a second run does
not look like a second incident.  The version 4 C<report_id> is made from the
domain, the address and the report ids for that reason.

A record that was read from text, not from a file, has no file to embed.  Its
report carries an empty evidence list, and the description says what the
report held.  Reports for sending come from files, so this only happens in a
test.

=head3 Arguments

=over 4

=item C<dir> (string, required)

The directory to write under.  It is made if it does not exist.

=item C<contact> (string, required)

The address that the reports come from.  An X-ARF report must say who reports
the abuse, so an empty address is refused.

=item C<format> (string, optional)

C<v3> or C<v4>.  The default is C<v3>, the version that some abuse desks still
link to.  Any other value is refused.

=item C<groups> (arrayref of hashrefs, optional)

The groups to write.  They default to C<abuse_groups()>.  Pass the groups from
an earlier call to write the files again without a second set of lookups.

=back

=head3 Returns

The paths of the files written, in group order, then in address order.

=head3 Side Effects

Makes the output directory and writes one file per forging address and domain.  It makes
the lookups that C<abuse_groups()> makes, unless the groups are given.

=head3 API SPECIFICATION

=head4 Input

    {
        dir     => { type => 'string', min => 1 },
        contact => { type => 'string', min => 1 },
        format  => { type => 'string', optional => 1, memberof => [ 'v3', 'v4' ] },
        groups  => { type => 'arrayref', optional => 1 },
    }

=head4 Output

    { type => 'arrayref', element_type => 'string' }   # returned as a list

=cut

sub xarf {
	my $self = shift;
	my $args = { @_ };

	my $dir = $args->{'dir'};
	croak('xarf() needs a directory to write to') unless(defined($dir) && length($dir));

	my $format = defined($args->{'format'}) ? $args->{'format'} : 'v3';
	croak("xarf() does not know the format '$format': use v3 or v4")
		unless($format eq 'v3' || $format eq 'v4');

	my $contact = $args->{'contact'};
	croak('xarf() needs the address to report from') unless(defined($contact) && length($contact));

	require Email::Abuse::Investigator::DMARC::XARF;

	my $writer = Email::Abuse::Investigator::DMARC::XARF->new(
		'contact' => $contact,
		'ours'    => $self->{'ours'},
	);

	my $groups = $args->{'groups'} // [ $self->abuse_groups() ];

	my $where = File::Spec->catdir($dir, $format);
	make_path($where) unless(-d $where);

	my $json = JSON::PP->new->canonical->pretty->utf8;
	my @records = $self->forgeries();

	my @written;
	foreach my $group (@{ $groups }) {
		my @built = ($format eq 'v4')
			? $writer->v4($group, \@records)
			: $writer->v3($group, \@records);

		foreach my $built (@built) {
			my $path = File::Spec->catfile($where, $built->{'name'});
			# TODO: Data Flow Anomaly - TOCTOU: the output file is replaced with no lock
			open(my $fh, '>:raw', $path);
			print {$fh} $json->encode($built->{'document'}), "\n";
			close($fh);
			push @written, $path;
		}
	}

	return @written;
}

=head1 SUBCLASSING

C<_lookup_contact()> is the one method that may touch the network.  It is
marked C<:Protected>, so a subclass may replace it: tests do that, and so can
a caller with its own WHOIS source.  It takes an address and returns a hashref
with the keys C<abuse>, C<org>, C<rdns>, C<country>, C<form>, C<note> and,
when the provider table knows the owner's company name, C<owner>.  C<owner>
is preferred for a group's C<org>; C<org> is always the raw WHOIS name.

=cut

# Is this address one of the addresses that send my mail?
sub _is_ours :Private {
	my ($self, $ip) = @_;

	return 0 unless(defined($ip) && length($ip));

	my $want = lc($ip);
	foreach my $mine (@{ $self->{'ours'} }) {
		return 1 if($mine eq $want);
	}

	return 0;
}

# Who owns this address, and where does a report go?  The one place in this
# class that may touch the network, so it is the one place tests replace.
sub _lookup_contact :Protected {
	my ($self, $ip) = @_;

	require Email::Abuse::Investigator::Whois;

	$self->{'_whois'} //= Email::Abuse::Investigator::Whois->new('timeout' => $self->{'timeout'});
	my $whois = $self->{'_whois'};

	my $found = $whois->lookup_ip($ip);

	# The provider table knows which owners refuse e-mail reports.  It is asked
	# about the reverse-DNS name first, then about the owner name, then about
	# the domain of the abuse address WHOIS gave; a missing name is not a
	# hostname to look up.
	my $entry = length($found->{'rdns'}) ? $whois->provider_for_host($found->{'rdns'}) : undef;
	$entry ||= $self->_provider_from_org($found->{'org'}, $whois);
	$entry ||= $self->_provider_from_abuse($found->{'abuse'}, $whois);

	# A registry's own mailbox is a referral, not an abuse desk.  APNIC answers
	# with no-email@apnic.net and search-apnic-not-arin@apnic.net, and a RIPE
	# answer can name abuse@ripe.net.  Such an address tells a person to search
	# again, and never reaches the owner, so the table's address is used
	# instead, or the group is left for a person to look at.
	my $abuse = defined($found->{'abuse'}) ? $found->{'abuse'} : $EMPTY;
	$abuse = $EMPTY if($self->_is_referral($abuse));

	return {
		'rdns'    => $found->{'rdns'},
		'org'     => $found->{'org'},
		'owner'   => $entry ? ($entry->{'name'} // $EMPTY) : $EMPTY,
		'country' => $found->{'country'},
		'abuse'   => length($abuse) ? $abuse : ($entry && $entry->{'email'} ? $entry->{'email'} : $EMPTY),
		'form'    => $entry ? ($entry->{'form'} // $EMPTY) : $EMPTY,
		'note'    => $entry ? ($entry->{'note'} // $EMPTY) : $EMPTY,
	};
}

# An address at a registry, or the no-email@ placeholder that means "there is
# none", is a referral and never the owner's abuse desk.
sub _is_referral :Private {
	my ($self, $address) = @_;

	require Email::Abuse::Investigator;

	return Email::Abuse::Investigator->is_referral_address($address);
}

# The abuse address WHOIS gives is at the owner's own domain - abuse@mobinet.mn
# - so the table is asked about that domain too.  A network name such as
# MOBINET-MN carries no domain, and this is then the only way to the entry.
# The address is used to find the name only: an address WHOIS gave is never
# replaced by one from the table.
sub _provider_from_abuse :Private {
	my ($self, $abuse, $whois) = @_;

	return unless(defined($abuse) && length($abuse));

	my ($host) = $abuse =~ /\@([^\@\s]+)\z/;
	return unless(defined($host) && $host =~ /\./);

	return $whois->provider_for_host($host);
}

# "DigitalOcean, LLC" is not a hostname, but its first word almost always is
# the owner's domain, so that is how the provider table is asked.
sub _provider_from_org :Private {
	my ($self, $org, $whois) = @_;

	return unless(defined($org) && length($org));

	# Some WHOIS answers give a network name rather than a company name, and
	# such a name can end in a two-letter region code: DIGITALOCEAN-AP is
	# DigitalOcean's APNIC network, and HUAWEI-CLOUD-SG is Huawei's Singapore
	# one.  The code is dropped, so the name before it is tried as well.
	my @raw = ($org);
	(my $base = $org) =~ s/-[A-Za-z]{2}\z//;
	push @raw, $base if($base ne $org);

	foreach my $raw (@raw) {
		# Some networks are named after something other than the owner's
		# domain, such as SD-VIN for OVH US or CLOUDWEBMANAGE-EU-FR for
		# Cloud Web Manage.  The table's netnames list names those networks.
		my $by_network = $whois->provider_abuse_for_network($raw);
		return $by_network if($by_network);

		my $name = lc($raw);
		$name =~ s/[,\(].*//s;
		$name =~ s/[^a-z0-9]+//g;

		next unless(length($name));

		# A network name can also end in digits, as DIGITALOCEAN-157-230-0-0
		# does, so the part before the digits is tried too.
		my @names = ($name);
		(my $stem = $name) =~ s/\d+\z//;
		push @names, $stem if(length($stem) && $stem ne $name);

		foreach my $candidate (@names) {
			foreach my $suffix (@PROVIDER_HOST_SUFFIXES) {
				my $entry = $whois->provider_for_host($candidate . $suffix);
				return $entry if($entry);
			}
		}
	}

	return;
}

# -----------------------------------------------------------------------
# Reading and parsing
# -----------------------------------------------------------------------

# Read one report file.  autodie turns a failed open into an exception, so the
# size test comes first: it gives a message a person can act on.  A reporter may
# compress a report, so .gz and .zip are unpacked here: everything above this
# point then sees XML text and nothing needs to know how the report arrived.
sub _read_file :Private {
	my ($self, $path) = @_;

	croak("Cannot read $path: it is not a plain file") unless(-f $path);
	croak("Cannot read $path: it is not readable") unless(-r $path);

	my $size = -s $path;
	croak("Cannot read $path: too large to be a report ($size bytes)")
		if(defined($size) && $size > $MAX_FILE_BYTES);

	my $xml;
	if($path =~ /\.gz\z/i) {
		$xml = $self->_read_gzip($path);
	} elsif($path =~ /\.zip\z/i) {
		$xml = $self->_read_zip($path);
	} else {
		open(my $fh, '<', $path);
		local $/;
		$xml = <$fh>;
		close($fh);
	}

	croak("Cannot read $path: the file is empty") unless(defined($xml) && $xml =~ /\S/);

	return $xml;
}

# A .gz report is one gzip stream, so it is unpacked in one go.
sub _read_gzip :Private {
	my ($self, $path) = @_;

	eval { require IO::Uncompress::Gunzip; 1 }
		or croak("Cannot read $path: it is gzipped, and IO::Uncompress::Gunzip is not installed");

	my $stream = IO::Uncompress::Gunzip->new($path)
		or croak("Cannot read $path: it is not gzip data ($IO::Uncompress::Gunzip::GunzipError)");

	# TODO: Data Flow Anomaly - O~: the gzip stream is never closed explicitly
	return $self->_read_stream($stream, $path);
}

# A .zip report may hold more than one file.  The entry named *.xml is the
# report; what a zipper put beside it is not.  When no entry is named that way,
# the first file is read, since it is the only candidate there is.
sub _read_zip :Private {
	my ($self, $path) = @_;

	eval { require IO::Uncompress::Unzip; 1 }
		or croak("Cannot read $path: it is zipped, and IO::Uncompress::Unzip is not installed");

	my $zip = IO::Uncompress::Unzip->new($path)
		or croak("Cannot read $path: it is not zip data ($IO::Uncompress::Unzip::UnzipError)");

	# TODO: Data Flow Anomaly - O~: the zip stream is never closed explicitly
	my @entries;
	my $total = 0;
	my $status = 1;
	while($status > 0) {
		my $head = $zip->getHeaderInfo();
		my $name = $head->{'Name'} // $EMPTY;
		# A directory holds nothing to read, so it is not a candidate.
		unless($name =~ m{/\z}) {
			my $text = $self->_read_stream($zip, $path);
			$total += length($text);
			croak("Cannot read $path: the report is too large after it is unpacked")
				if($total > $MAX_XML_BYTES);
			push @entries, { 'name' => $name, 'xml' => $text };
		}
		$status = $zip->nextStream();
		croak("Cannot read $path: the zip file is damaged") if($status < 0);
	}

	croak("Cannot read $path: the zip file holds no report") unless(@entries);

	my ($report) = grep { $_->{'name'} =~ /\.xml\z/i } @entries;
	$report //= $entries[0];

	return $report->{'xml'};
}

# Read all of one compression stream.  A small file can unpack into a large
# amount of text, so the limit applies to what is unpacked, not to the file.
sub _read_stream :Private {
	my ($self, $stream, $path) = @_;

	my $text = $EMPTY;
	while(1) {
		my $chunk = $EMPTY;
		my $got = $stream->read($chunk);
		croak("Cannot read $path: the compressed data is damaged")
			if(!defined($got) || $got < 0);
		last unless($got > 0);
		$text .= $chunk;
		croak("Cannot read $path: the report is too large after it is unpacked")
			if(length($text) > $MAX_XML_BYTES);
	}

	return $text;
}

# Turn XML text into a tree.  XML::PP gives back the root element; the callers
# below expect a node with children, so the root is wrapped.
sub _parse_xml :Private {
	my ($self, $xml, $file) = @_;

	my $where = length($file) ? $file : 'the text';

	croak("$where is too large to be a report")
		if(length($xml) > $MAX_XML_BYTES);

	# A DMARC report is a <feedback> document.  Saying so is clearer than
	# letting the XML parser complain about a CSV or a mail.
	croak("$where is not a DMARC report: no feedback element")
		unless($xml =~ /<(?:[A-Za-z_][\w.-]*:)?feedback[\s\/>]/);

	# XML::PP writes its complaints to STDERR and then returns what it managed
	# to read, so STDERR is held in a string for the length of the parse: a
	# report with a mismatched closing tag is not a report.
	my $warnings = $EMPTY;
	my $root;
	{
		# A local glob gives a fresh handle, so the real STDERR comes back
		# when this block ends, even if the parse throws.
		local *STDERR;
		open(STDERR, '>', \$warnings);
		$root = eval { XML::PP->new()->parse($xml) };
		my $error = $@;
		croak("$where is not a DMARC report: ", _first_line($error)) if($error);
	}

	croak("$where is not a DMARC report: the XML is broken (", _first_line($warnings), ')')
		if($warnings =~ /Parsing Error/);
	croak("$where is not a DMARC report: the root element is not feedback")
		unless(ref($root) eq 'HASH' && ($root->{'name'} // $EMPTY) eq 'feedback');

	return { 'children' => [ $root ] };
}

# Every element below $node, in document order, with the given local name.
# Reporters differ in whether they use a namespace prefix, so the prefix is
# not part of the match.
sub _descendants :Private {
	my ($node, $name) = @_;

	my @found;
	foreach my $child (@{ $node->{'children'} || [] }) {
		next unless(defined($child->{'name'}));
		push @found, $child if($child->{'name'} eq $name);
		push @found, _descendants($child, $name);
	}

	return @found;
}

# The first non-empty text under a named descendant.  A reporter that repeats
# an element would otherwise make the joined text look like one value.
sub _text_in :Private {
	my ($node, $name) = @_;

	return $EMPTY unless($node);

	foreach my $found (_descendants($node, $name)) {
		my $text = _clean(_text_content($found));
		return $text if(length($text));
	}

	return $EMPTY;
}

# All the text under a node, joined.
sub _text_content {
	my $node = shift;

	return join($EMPTY, map {
		defined($_->{'name'}) ? _text_content($_) : ($_->{'text'} // $EMPTY)
	} @{ $node->{'children'} || [] });
}

# Text from a report is somebody else's text: control characters in it must
# not reach a terminal or a mail.
sub _clean {
	my $text = shift;

	return $EMPTY unless defined $text;

	$text =~ s/\A\s+//;
	$text =~ s/\s+\z//;
	$text =~ s/[\x00-\x1f\x7f]//g;

	return $text;
}

# The first line of an exception, for a one-line message.
sub _first_line {
	my $error = shift;

	return $EMPTY unless defined $error;

	my ($line) = split(/\n/, $error);

	return $line // $EMPTY;
}

# A number from a tag, or 0 when the tag is missing or is not a number.
sub _number_at {
	my ($node, $name) = @_;

	my $text = _text_in($node, $name);
	return 0 unless($text =~ /\A\d+\z/);

	return 0 + $text;
}

# Build the records for one parsed report and store them.
sub _add_report :Private {
	my ($self, $doc, $file) = @_;

	my ($meta) = _descendants($doc, 'report_metadata');
	my ($policy) = _descendants($doc, 'policy_published');
	my ($range) = $meta ? _descendants($meta, 'date_range') : ();

	my $reporter = $meta ? _text_in($meta, 'org_name') : $EMPTY;
	$reporter = _text_in($meta, 'email') if($meta && !length($reporter));

	my %published = map { $_ => _text_in($policy, $_) } @POLICY_TAGS;
	$published{'pct'} = _number_at($policy, 'pct') if($published{'pct'} =~ /\A\d+\z/);

	my %report = (
		'reporter'    => $reporter,
		'report_id'   => $meta ? _text_in($meta, 'report_id') : $EMPTY,
		'domain'      => _text_in($policy, 'domain'),
		'begin'       => _number_at($range, 'begin'),
		'end'         => _number_at($range, 'end'),
		'policy'      => \%published,
		'source_file' => $file,
	);

	# TODO: Data Flow Anomaly - D~: _files is written and never read
	push @{ $self->{'_files'} }, $file if(length($file));

	foreach my $record (_descendants($doc, 'record')) {
		push @{ $self->{'_records'} }, {
			%report,
			%{ _record_fields($record) },
		};
	}

	return;
}

# The fields that belong to one record, not to the report as a whole.
sub _record_fields {
	my $record = shift;

	my ($row) = _descendants($record, 'row');
	my ($evaluated) = $row ? _descendants($row, 'policy_evaluated') : ();
	my ($identifiers) = _descendants($record, 'identifiers');
	my ($auth) = _descendants($record, 'auth_results');

	return {
		'source_ip'   => $row ? _text_in($row, 'source_ip') : $EMPTY,
		'count'       => $row ? _number_at($row, 'count') : 0,
		'disposition' => _text_in($evaluated, 'disposition'),
		'dkim'        => _text_in($evaluated, 'dkim'),
		'spf'         => _text_in($evaluated, 'spf'),
		'header_from' => _text_in($identifiers, 'header_from'),
		'dkim_auth'   => [ _auth_results($auth, 'dkim', qw(domain selector result)) ],
		'spf_auth'    => [ _auth_results($auth, 'spf', qw(domain result)) ],
	};
}

# One entry per result of the given kind.  The keys differ between dkim and
# spf, so they are passed in.
sub _auth_results {
	my ($auth, $kind, @keys) = @_;

	return unless($auth);

	my @results;
	foreach my $found (_descendants($auth, $kind)) {
		my %entry;
		foreach my $key (@keys) {
			$entry{$key} = _text_in($found, $key);
		}
		push @results, \%entry;
	}

	return @results;
}

=head1 DIAGNOSTICS

=over 4

=item C<ours is required: give the addresses that send mail for your domains>

C<new()> was called without C<ours>.  The class cannot tell your mail from a
forgery without that list.

=item C<ours holds an empty address>

The C<ours> list holds an empty string.

=item C<parse_report() needs a file name or XML text>

C<parse_report()> was called with nothing, or with C<undef>.

=item C<Cannot read ...>

The file is missing, is a directory, is not readable, is empty, or is larger
than 5 MB.  A compressed file that is damaged, that unpacks to more than 5 MB,
or whose module is not installed, is refused the same way.  A file that holds
plain XML under a compressed name is read, because the unpacking passes it
through.  The message names the file and the reason.

=item C<... is not a DMARC report>

The text has no C<feedback> element, is not valid XML, or has a different root
element.

=item C<xarf() needs a directory to write to>

C<xarf()> was called without C<dir>.

=item C<xarf() does not know the format '...': use v3 or v4>

C<format> was something else.

=item C<xarf() needs the address to report from>

C<xarf()> was called without C<contact>.

=item C<classification() needs one record, as records() returns them>

C<classification()> was given something that is not a hashref, or was given
nothing.

=back

=head1 SEE ALSO

L<Email::Abuse::Investigator>, L<XML::PP>

=head1 AUTHOR

Nigel Horne, C<< <njh at bandsman.co.uk> >>

=head1 FORMAL SPECIFICATION

This part is for readers who know the Z notation.  You do not need it to use
the class.

=head2 types

    [ADDRESS, TEXT, RECORD, GROUP]
    State == [ ours : P ADDRESS; records : seq RECORD ]

=head2 new

    State'; ours? : P ADDRESS
    ours? /= {} /\ ours' = lower(| ours? |) /\ records' = <>

=head2 parse_report

    Delta State; source? : TEXT
    source? is a report => records' = records ^ recordsOf(source?) /\ ours' = ours
    source? is not a report => State' = State

=head2 records

    Xi State
    result! = records

=head2 classification

    Xi State; r? : RECORD
    r?.source_ip = '' => result! = unknown
    r?.source_ip in ours => result! = (if passed(r?) then ours else own_failure)
    otherwise result! = (if passed(r?) then unknown else forgery)
    passed(r) <=> r.dkim = 'pass' \/ r.spf = 'pass'

=head2 forgeries

    Xi State
    result! = records |^ { r | classification(r) = forgery }

=head2 unknown_senders

    Xi State
    result! = records |^ { r | classification(r) = unknown }

=head2 own_failures

    Xi State
    result! = records |^ { r | classification(r) = own_failure }

=head2 abuse_groups

    Xi State
    forall g : ran result! @ g.total = (sum e : ran g.ips @ e.count)
    forall g1, g2 : ran result! @ g1.contact = g2.contact /= '' => g1 = g2

=head2 xarf

    Xi State; dir?, contact? : TEXT
    contact? /= '' /\ dir? /= ''
    result! = paths of { document(ip, domain) | ip in a group, domain forged by ip }

=head1 STATE DIAGRAM

    new(ours => [...])
         |
         v
    +---------+   parse_report(bad input)
    |  EMPTY  |---------------------------+  stops with a message;
    |         |<--------------------------+  nothing changes
    +---------+
         |  parse_report(report with records): records are added
         v
    +---------+   parse_report(another report): more records are added
    | LOADED  |---+
    |         |<--+   records, classification, forgeries, unknown_senders,
    +---------+       own_failures: answer only, no network
         |
         |  abuse_groups: network lookups      xarf: the same lookups
         |  (the state does not change)        (unless groups are given),
         v                                     then writes files under dir
    +---------+
    | LOADED  |
    +---------+

A report with no records leaves an EMPTY object EMPTY.  There is no way back
from LOADED to EMPTY: make a new object.

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Nigel Horne.

This program is released under the GNU General Public License, version 2
(gpl_2), as in the F<LICENSE> file.

=cut

1;
