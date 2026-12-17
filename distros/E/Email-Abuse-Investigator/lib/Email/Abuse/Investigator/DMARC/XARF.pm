package Email::Abuse::Investigator::DMARC::XARF;

use strict;
use warnings;
use autodie qw(open close);

use Carp qw(croak);
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use MIME::Base64 qw(encode_base64);
use POSIX qw(strftime);

=head1 NAME

Email::Abuse::Investigator::DMARC::XARF - Build X-ARF reports from DMARC
forgeries

=head1 VERSION

Version 0.15

=cut

our $VERSION = '0.15';

=head1 SYNOPSIS

Most programs do not use this class directly: the C<xarf()> method of
L<Email::Abuse::Investigator::DMARC> writes the files for you.

B<Pattern 1: build reports and print their names>

	use Email::Abuse::Investigator::DMARC;
	use Email::Abuse::Investigator::DMARC::XARF;

	my $dmarc = Email::Abuse::Investigator::DMARC->new(ours => [ '192.0.2.10' ]);
	$dmarc->parse_report('report.xml');
	my @forgeries = $dmarc->forgeries();

	my $writer = Email::Abuse::Investigator::DMARC::XARF->new(
		contact => 'alerts@example.org',
		ours    => [ '192.0.2.10' ],
	);

	foreach my $group ($dmarc->abuse_groups()) {
		foreach my $built ($writer->v4($group, \@forgeries)) {
			print "$built->{name}\n";
		}
	}

B<Pattern 2: turn one report into JSON text>

	use JSON::PP;

	my ($built) = $writer->v3($group, \@forgeries);
	my $json = JSON::PP->new->canonical->pretty->utf8->encode($built->{document});

=head1 DESCRIPTION

An B<X-ARF> report is a JSON file that tells an abuse desk (the people who
handle complaints at a company) which address sent unwanted mail, and shows the
evidence.  Two versions are in use, 3 and 4.

This class takes one B<group>, a set of addresses with the same abuse desk, as
C<abuse_groups()> returns it, and builds one report for each address and each
domain that address forged.

The original DMARC report file is put into each X-ARF report as evidence, in
base64 (a way to carry any bytes as plain text).  Version 4 also records the
file's SHA-256 (a fingerprint) and size.  Version 3 has no fields for them, so
they are written into the description.

The class reads the report files, but writes no file and uses no network.

=head1 COMMON PITFALLS

=over 4

=item * Give C<v3()> and C<v4()> the B<same records> that built the group.
Otherwise they stop with "no record for ...".

=item * The report files named in the records must B<still exist>: they are
read again to make the evidence.

=item * A record that was read from text has no file, so its report has an
B<empty evidence list>.

=item * C<name> and C<ours> may be left out.  A C<name> of C<undef> becomes
C<Domain owner>; an empty string stays empty.

=item * The result is a Perl data structure, not JSON.  Encode it yourself.

=back

=head1 ENCODING

=over 4

=item * Give C<name> and record values as decoded Perl B<characters>.  Then
encode the document with C<< JSON::PP->new->utf8 >>.  Non-ASCII letters and
emoji are then correct.

=item * Values that are UTF-8 B<bytes>, such as records read from a file, are
encoded twice by C<utf8> and look garbled.

=item * C<contact> should be ASCII.  File names contain only ASCII letters,
digits, C<.>, C<_> and C<->.

=item * Evidence bytes are never changed.

=back

=head1 METHODS

=head2 new( %options )

	my $writer = Email::Abuse::Investigator::DMARC::XARF->new(
		contact => 'alerts@example.org',
	);

=head3 Arguments

=over 4

=item C<contact> (string, required)

The e-mail address that the abuse reports come from.  A report that does not
say who reports is not a report, so an empty address is refused.

=item C<name> (string, optional)

The name to show with C<contact>.  It defaults to C<Domain owner>.

=item C<ours> (arrayref of strings, optional)

The addresses that send your mail.  They go into the report text, so the
receiver can see that the forging address is not yours.  An empty list is
allowed and adds nothing.

=back

=head3 Returns

A blessed C<Email::Abuse::Investigator::DMARC::XARF> object.

=head3 Side Effects

None.

=head3 API SPECIFICATION

=head4 Input

    {
        contact => { type => 'string', min => 1 },
        name    => { type => 'string', optional => 1 },
        ours    => { type => 'arrayref', element_type => 'string', optional => 1 },
    }

=head4 Output

    { type => 'object', isa => 'Email::Abuse::Investigator::DMARC::XARF' }

=cut

sub new {
	my $class = shift;

	my $args = { @_ };

	my $contact = $args->{'contact'};
	croak('contact is required: an X-ARF report must say who reports the abuse')
		unless(defined($contact) && length($contact));

	my $name = defined($args->{'name'}) ? $args->{'name'} : 'Domain owner';

	return bless {
		'contact' => $contact,
		'name'    => $name,
		'ours'    => $args->{'ours'} // [],
	}, $class;
}

=head2 v3( $group, $records )

	my @built = $writer->v3($group, $dmarc->forgeries());

Builds X-ARF version 3 documents, the version that some abuse desks still
link to.

=head3 Arguments

=over 4

=item C<$group> (hashref, required)

One group, as C<abuse_groups()> returns it.  Each of its C<ips> gets one
document for each domain it forged.

=item C<$records> (arrayref of hashrefs, required)

The records, as C<records()> or C<forgeries()> returns them.  The records whose
C<source_ip> is the address of a group entry give the domain, the report
period, the report id and the evidence.  An address with no record is
refused, because a report with no date and no evidence is not worth sending.

=back

=head3 Returns

A list of hashrefs, in the order of the group's addresses.  Each has:

	name      the file name to use, such as
	          C<example.org-2026-12-12-192.0.2.10.xarf.json>
	document  the X-ARF document, as a hashref ready for JSON

=head3 Side Effects

One read of each DMARC report file that the records name.  No network call, and
no file is written.

=head3 API SPECIFICATION

=head4 Input

    {
        group   => { type => 'hashref', position => 0 },
        records => { type => 'arrayref', element_type => 'hashref', position => 1 },
    }

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub v3 {
	my ($self, $group, $records) = @_;

	return $self->_documents('v3', $group, $records);
}

=head2 v4( $group, $records )

	my @built = $writer->v4($group, $dmarc->forgeries());

Builds X-ARF version 4 documents, the current standard.

=head3 Arguments

=over 4

=item C<$group> (hashref, required)

One group, as C<abuse_groups()> returns it.

=item C<$records> (arrayref of hashrefs, required)

The records, as C<records()> or C<forgeries()> returns them.

=back

=head3 Returns

A list of hashrefs with the keys C<name> and C<document>, as C<v3()> returns
them, holding an X-ARF version 4 document.

=head3 Side Effects

The same as C<v3()>.

=head3 API SPECIFICATION

=head4 Input

    {
        group   => { type => 'hashref', position => 0 },
        records => { type => 'arrayref', element_type => 'hashref', position => 1 },
    }

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub v4 {
	my ($self, $group, $records) = @_;

	return $self->_documents('v4', $group, $records);
}

=head1 DIAGNOSTICS

=over 4

=item C<contact is required: an X-ARF report must say who reports the abuse>

C<new()> was called without C<contact>.

=item C<an abuse group is required>

C<v3()> or C<v4()> was not given a group hashref.

=item C<the records that built the group are required>

C<v3()> or C<v4()> was not given an arrayref of records.

=item C<a group entry needs an ip>

An entry in the group's C<ips> has no address.

=item C<no record for ...: give the records that built the group>

No record has the address of a group entry.

=back

=head1 EVIDENCE

Each DMARC report file is embedded as it arrived.  Its content type is
C<application/gzip> or C<application/zip> when it is compressed, and
C<application/xml> otherwise.

=head1 AUTHOR

Nigel Horne, C<< <njh at bandsman.co.uk> >>

=head1 FORMAL SPECIFICATION

This part is for readers who know the Z notation.  You do not need it to use
the class.

=head2 types

    [TEXT, ADDRESS, DOMAIN, GROUP, RECORD, DOCUMENT]
    State == [ contact, name : TEXT; ours : seq ADDRESS ]

=head2 new

    State'; contact? : TEXT
    contact? /= '' /\ contact' = contact?

=head2 v3

    Xi State; group? : GROUP; records? : seq RECORD
    forall ip : addresses(group?) @ exists r : ran records? @ r.source_ip = ip
    # result! = # { (ip, r.domain) | ip in addresses(group?), r in records?, r.source_ip = ip }

=head2 v4

    Xi State; group? : GROUP; records? : seq RECORD
    same as v3, with version 4 documents
    report_id depends only on (domain, ip, begin, report ids)

=head1 STATE DIAGRAM

There is one state.  Nothing that you call changes the object.

    new(contact => ...)
         |
         v
    +---------+   v3(group, records) or v4(group, records):
    |  READY  |---+  reads the report files and returns documents
    |         |<--+  (a wrong argument stops with a message;
    +---------+      the object stays READY)

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Nigel Horne.

This program is released under the GNU General Public License, version 2
(gpl_2), as in the F<LICENSE> file.

=cut

# -----------------------------------------------------------------------
# Building the documents
# -----------------------------------------------------------------------

sub _documents {
	my ($self, $format, $group, $records) = @_;

	croak('an abuse group is required') unless(ref($group) eq 'HASH');
	croak('the records that built the group are required') unless(ref($records) eq 'ARRAY');

	my @built;
	foreach my $entry (@{ $group->{'ips'} // [] }) {
		my $ip = $entry->{'ip'};
		croak('a group entry needs an ip') unless(defined($ip) && length($ip));

		# An address that forged two domains is two incidents, each with its
		# own period, results and evidence.
		my (%by_domain, @domains);
		foreach my $record (grep { ($_->{'source_ip'} // '') eq $ip } @{ $records }) {
			my $domain = $record->{'domain'} // '';
			push @domains, $domain unless($by_domain{$domain});
			push @{ $by_domain{$domain} }, $record;
		}
		croak("no record for $ip: give the records that built the group") unless(@domains);

		foreach my $domain (@domains) {
			my $facts = $self->_facts($group, $entry, $by_domain{$domain});

			# The group's count covers every domain, so it is split here
			if(@domains > 1) {
				# TODO: Data Flow Anomaly - DD: the count set by _facts() is redefined before it is read
				$facts->{'count'} = 0;
				$facts->{'count'} += $_->{'count'} // 0 foreach(@{ $by_domain{$domain} });
			}

			my $document = ($format eq 'v4') ? $self->_v4_document($facts) : $self->_v3_document($facts);

			push @built, {
				'name'     => $self->_file_name($facts),
				'document' => $document,
			};
		}
	}

	return @built;
}

# The file name holds the domain, the first day of the report period and the
# address, so a person can tell the files apart without opening them.
sub _file_name {
	my ($self, $facts) = @_;

	return join('-',
		length($facts->{'domain'}) ? _safe($facts->{'domain'}) : 'forgery',
		strftime('%Y-%m-%d', gmtime($facts->{'begin'})),
		_safe($facts->{'ip'}),
	) . '.xarf.json';
}

# The domain and address come from somebody else's report, so only characters
# that are safe in a file name on every system are kept.  The colons of an
# IPv6 address become hyphens, because Windows does not allow them.
sub _safe {
	my $text = shift;

	$text =~ tr/:/-/;
	$text =~ s/[^A-Za-z0-9._-]+/_/g;
	$text =~ s/\.{2,}/./g;

	return $text;
}

# What the report says, gathered into one place so that both versions use it.
sub _facts {
	my ($self, $group, $entry, $records) = @_;

	my $ip = $entry->{'ip'};
	my @mine = @{ $records };

	my $first = $mine[0];

	my (@files, @reports, %seen);
	my ($begin, $end);
	foreach my $record (@mine) {
		my $id = $record->{'report_id'} // '';
		push @reports, $id if(length($id));

		my $file = $record->{'source_file'} // '';
		if(length($file) && !$seen{$file}++) {
			push @files, {
				'file'      => $file,
				'report_id' => $id,
				'reporter'  => $record->{'reporter'} // '',
			};
		}

		my ($from, $to) = ($record->{'begin'} // 0, $record->{'end'} // 0);
		$begin = $from if(!defined($begin) || $from < $begin);
		$end   = $to   if(!defined($end)   || $to   > $end);
	}

	my $domain = $first->{'domain'} // '';
	my $from_header = $first->{'header_from'} // '';
	$from_header = $domain unless(length($from_header));

	return {
		'ip'        => $ip,
		'count'     => $entry->{'count'} // 0,
		'domain'    => $domain,
		'reporter'  => $first->{'reporter'} // '',
		'begin'     => $begin // 0,
		'end'       => $end // 0,
		'reports'   => \@reports,
		'files'     => \@files,
		'dkim'      => $first->{'dkim'} // '',
		'spf'       => $first->{'spf'} // '',
		'smtp_from' => 'forged@' . $from_header,
		# TODO: Data Flow Anomaly - D~: the group fact is never read
		'group'     => $group,
	};
}

# The words a person at the abuse desk reads first.  Short sentences, and no
# blame: the report says what happened and which addresses are mine.
sub _description {
	my ($self, $facts) = @_;

	my @parts;
	push @parts, sprintf('Forged email used %s as the header From domain.',
		length($facts->{'domain'}) ? $facts->{'domain'} : 'my domain');

	my $reporter = $self->_reporter_name($facts->{'reporter'});

	my $ids = join(', ', @{ $facts->{'reports'} });
	if(length($ids)) {
		push @parts, sprintf('%s DMARC report %s covers %s.', $reporter, $ids, $self->_period($facts));
	} else {
		push @parts, sprintf('%s DMARC report covers %s.', $reporter, $self->_period($facts));
	}

	push @parts, sprintf('It shows %d message(s) from %s with DKIM %s and SPF %s.',
		$facts->{'count'}, $facts->{'ip'},
		length($facts->{'dkim'}) ? $facts->{'dkim'} : 'unknown',
		length($facts->{'spf'})  ? $facts->{'spf'}  : 'unknown');

	my @ours = @{ $self->{'ours'} // [] };
	if(@ours) {
		push @parts, sprintf('%s sends mail only from %s.',
			length($facts->{'domain'}) ? $facts->{'domain'} : 'My domain',
			join(' and ', @ours));
	}

	push @parts, 'The DMARC report does not record the envelope sender.';
	push @parts, sprintf('The header From was %s.',
		length($facts->{'domain'}) ? $facts->{'domain'} : 'my domain');

	return join(' ', @parts);
}

# The reporter as a person reads it.  A reporter that is a bare domain loses
# its public suffix, so google.com becomes Google and not Google.com.  A name
# with a space in it is left alone, because it is already a name.
sub _reporter_name {
	my ($self, $reporter) = @_;

	return 'The reporter' unless(defined($reporter) && length($reporter));

	if($reporter =~ m{\A[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?\.[A-Za-z]{2,}\z}) {
		$reporter =~ s{\.[A-Za-z]{2,}\z}{};
		$reporter =~ s{\.(?:co|com|net|org|ac|gov|edu)\z}{}i;
	}

	return ucfirst($reporter);
}

# "2026-12-12 00:00 to 2026-12-12 23:59 UTC"
sub _period {
	my ($self, $facts) = @_;

	return sprintf('%s to %s UTC',
		strftime('%Y-%m-%d %H:%M', gmtime($facts->{'begin'})),
		strftime('%Y-%m-%d %H:%M', gmtime($facts->{'end'})));
}

# One sample per report file, with the report itself as base64, so the
# receiver can prove that the evidence did not change on the way.
sub _evidence {
	my ($self, $facts) = @_;

	my @evidence;
	foreach my $report (@{ $facts->{'files'} }) {
		# TODO: Data Flow Anomaly - TOCTOU: the file is read again, and may no longer hold what was parsed
		my $bytes = $self->_file_bytes($report->{'file'});
		my $hash = sha256_hex($bytes);

		my $where = sprintf('%s DMARC aggregate report for %s, %s',
			(length($report->{'reporter'}) ? $self->_reporter_name($report->{'reporter'}) : 'A'),
			length($facts->{'domain'}) ? $facts->{'domain'} : 'my domain',
			strftime('%Y-%m-%d', gmtime($facts->{'begin'})));
		$where .= sprintf(', report id %s', $report->{'report_id'})
			if(length($report->{'report_id'}));

		push @evidence, {
			'description' => sprintf('%s. SHA-256 %s, %d bytes.', $where, $hash, length($bytes)),
			'hash'        => $hash,
			'size'        => length($bytes),
			'payload'      => encode_base64($bytes, ''),
			'content_type' => _content_type($bytes),
		};
	}

	return \@evidence;
}

# The evidence is the file as it arrived, so say what it is.  The first bytes
# are asked rather than the name, because a name can be wrong.
sub _content_type {
	my $bytes = shift;

	return 'application/gzip' if($bytes =~ /\A\x1f\x8b/);
	return 'application/zip'  if($bytes =~ /\APK\x03\x04/);

	return 'application/xml';
}

sub _file_bytes {
	my ($self, $file) = @_;

	open(my $fh, '<:raw', $file);
	local $/;
	my $bytes = <$fh>;
	close($fh);

	return $bytes // '';
}

# A v4 report_id that stays the same when the same incident is written twice,
# so a second run does not look like a second incident.
sub _report_id {
	my ($self, $facts) = @_;

	my $hex = sha256_hex(join('|', $facts->{'domain'}, $facts->{'ip'}, $facts->{'begin'},
		join(',', @{ $facts->{'reports'} })));

	return join('-',
		substr($hex, 0, 8), substr($hex, 8, 4),
		substr($hex, 12, 4), substr($hex, 16, 4), substr($hex, 20, 12));
}

# The reporter's name as a tag: google.com becomes google_com.
sub _reporter_tag {
	my ($self, $facts) = @_;

	my $name = $facts->{'reporter'} // '';
	$name =~ s/[^a-z0-9]+/_/gi;
	$name =~ s/^_+|_+$//g;

	return length($name) ? $name : 'unknown';
}

sub _v3_document {
	my ($self, $facts) = @_;

	my @samples = map {
		{
			'ContentType'    => $_->{'content_type'},
			'Base64Encoded'  => JSON::PP::true,
			'Description'    => $_->{'description'},
			'Payload'        => $_->{'payload'},
		}
	} @{ $self->_evidence($facts) };

	return {
		'Version'      => '3',
		'ReporterInfo' => {
			'ReporterType'         => 'Org',
			'ReporterOrg'          => length($facts->{'domain'}) ? $facts->{'domain'} : 'Domain owner',
			'ReporterOrgDomain'    => $facts->{'domain'},
			'ReporterOrgEmail'     => $self->{'contact'},
			'ReporterContactEmail' => $self->{'contact'},
			'ReporterContactName'  => $self->{'name'},
		},
		'Disclosure'   => JSON::PP::true,
		'Report'       => {
			'ReportClass'         => 'Activity',
			'ReportType'          => 'Spam',
			'ReportSubType'       => 'Forgery',
			'Date'                => strftime('%Y-%m-%dT%H:%M:%SZ', gmtime($facts->{'begin'})),
			'SourceIp'            => $facts->{'ip'},
			'SourcePort'          => 25,
			'SmtpMailFromAddress' => $facts->{'smtp_from'},
			'ReporterNotes'       => $self->_description($facts),
			'Samples'             => \@samples,
		},
	};
}

sub _v4_document {
	my ($self, $facts) = @_;

	my @evidence = map {
		{
			'content_type' => $_->{'content_type'},
			'description'  => $_->{'description'},
			'payload'      => $_->{'payload'},
			'hash'         => 'sha256:' . $_->{'hash'},
			'size'         => $_->{'size'},
		}
	} @{ $self->_evidence($facts) };

	my @tags = ('abuse:email_forgery', 'protocol:smtp');
	push @tags, 'dmarc:dkim_fail' if(($facts->{'dkim'} // '') eq 'fail');
	push @tags, 'dmarc:spf_fail'  if(($facts->{'spf'}  // '') eq 'fail');
	push @tags, 'reporter:' . $self->_reporter_tag($facts);

	my $domain = $facts->{'domain'};

	return {
		'xarf_version'    => '4.2.0',
		'report_id'       => $self->_report_id($facts),
		'timestamp'       => strftime('%Y-%m-%dT%H:%M:%SZ', gmtime($facts->{'begin'})),
		'reporter'        => {
			'org'     => length($domain) ? $domain : 'Domain owner',
			'contact' => $self->{'contact'},
			'domain'  => $domain,
		},
		'sender'          => {
			'org'     => length($domain) ? $domain : 'Domain owner',
			'contact' => $self->{'contact'},
			'domain'  => $domain,
		},
		'source_identifier' => $facts->{'ip'},
		'source_port'     => 25,
		'category'        => 'messaging',
		'type'            => 'spam',
		'protocol'        => 'smtp',
		'smtp_from'       => $facts->{'smtp_from'},
		'evidence_source' => 'user_complaint',
		'description'     => $self->_description($facts),
		'evidence'        => \@evidence,
		'tags'            => \@tags,
	};
}

1;
