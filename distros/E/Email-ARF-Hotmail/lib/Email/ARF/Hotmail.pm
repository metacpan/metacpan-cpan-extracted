package Email::ARF::Hotmail;

use 5.010;
use strict;
use warnings;
use Email::ARF::Report;
use Email::MIME;
use Email::Simple::Header;
use Regexp::Common qw/net/;

require Exporter;

our @ISA = qw(Exporter);

# Items to export into callers namespace by default. Note: do not export
# names by default without a very good reason. Use EXPORT_OK instead.
# Do not simply export all your public functions/methods/constants.

# This allows declaration	use Email::ARF::Hotmail ':all';
# If you do not need this, moving things directly into @EXPORT or @EXPORT_OK
# will save memory.
our %EXPORT_TAGS = ( 'all' => [ qw(
	
) ] );

our @EXPORT_OK = ( @{ $EXPORT_TAGS{'all'} } );

our @EXPORT = qw(
	
);

our $VERSION = '0.13';

use constant HOTMAIL_SENDER => 'staff@hotmail.com';

sub _is_hotmail_report {
  my $parsed = shift;
  foreach my $field (('X-Original-Sender', 'Sender', 'From')) {
	my $val = $parsed->header($field);
	if (defined $val) {
		$val =~ s/^\<//;
		$val =~ s/\>$//;
	}

	if (defined($val) and $val eq HOTMAIL_SENDER) {
	  return 1;
	}
  }

  return 0;
}

sub create_report {
	my $class = shift;
	my $message = shift;

	my $parsed = Email::MIME->new($message);
	
	if (_is_hotmail_report($parsed)) {
	  # Get the original email and strip off all the extra header bits
	  my $part = ($parsed->parts)[0];
	  my $orig_email = $part->body;
	  my $hotmail_headers;
	  if ($orig_email =~ /Received: /) {
		$orig_email =~ s/^(.*?)\n(Received: )/$2/s;
		$hotmail_headers = Email::Simple::Header->new($1);
	  } else {
		$hotmail_headers = Email::Simple::Header->new($orig_email);
	  }

	  my $description = "An email abuse report from hotmail";
	  my %fields;
	  $fields{"Feedback-Type"} = "abuse";
	  $fields{"User-Agent"} = "Email::ARF::Hotmail-conversion";
	  $fields{"Version"} = "0.1";

	  my $subject = $parsed->header("Subject");

	  my $source_ip;

	  if ($subject =~ /complaint about message from ($RE{net}{IPv4})$/) {
		$source_ip = $1;
	  } else {
		die "Couldn't match subject: " . $subject;
	  }

	  $fields{"Source-IP"} = $source_ip;
 
	  my $or = $hotmail_headers->header('X-HmXmrOriginalRecipient');

	  if ($or) {
		$fields{'Original-Rcpt-To'} = $or;
	  }
	  
	  my $original_email = Email::MIME->new($orig_email);
	  
	  return Email::ARF::Report->create(
										original_email => $original_email,
										description => $description,
										fields => \%fields
									   );
	  
	} else {
	  die "Not a hotmail abuse report";
	}
  }

1;

__END__

=pod

=head1 NAME

Email::ARF::Hotmail - Convert legacy Hotmail complaints to ARF (deprecated)

=head1 DEPRECATION

Microsoft began switching its Junk Email Reporting Program (JMRP) to
standard Abuse Reporting Format (ARF) in June 2026. For these reports,
pass the complete message directly to L<Email::ARF::Report>:

    use Email::ARF::Report;

    my $report = Email::ARF::Report->new($message);

The new reports can omit the original recipient address. If you need to
identify a recipient, match a unique Message-ID from the original message
against your delivery records.

=head1 SYNOPSIS

For archived complaints in Hotmail's proprietary format:

    use Email::ARF::Hotmail;

    my $report = Email::ARF::Hotmail->create_report($message);
    my $ip = $report->field('Source-IP');

=head1 DESCRIPTION

This module converts legacy Hotmail complaints into L<Email::ARF::Report>
objects. It extracts the source IPv4 address from the subject and, when
present, the recipient from the C<X-HmXmrOriginalRecipient> header.

=head1 METHODS

=head2 create_report

Accepts a raw legacy complaint message and returns an L<Email::ARF::Report>
object. Dies if the sender or subject is unrecognised. Matching the sender
header does not authenticate the complaint.

=head1 LIMITATIONS

The embedded original message may still need quoted-printable decoding.

=head1 SEE ALSO

L<Microsoft Smart Network Data Services|https://substrate.office.com/ip-domain-management-snds/snds>,
L<Postmastery's report on the JMRP transition|https://www.postmastery.com/outlook-feedback-loop-is-transitioning-to-arf-recipient-address-no-longer-available/>

=head1 AUTHOR

Michael Stevens E<lt>mstevens@mstevens.orgE<gt>

=head1 CONTRIBUTORS

Mark Zealey

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2010-2026 by Michael Stevens.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

The full text of the license can be found in the
F<LICENSE> file included with this distribution.

=cut
