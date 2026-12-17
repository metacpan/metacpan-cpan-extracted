package Email::Abuse::Investigator::Whois;

use strict;
use warnings;

use Carp qw(croak);

use Email::Abuse::Investigator;

# This class is a subclass so that it may use the two network seams its parent
# marks :Protected.  It adds no network code of its own: one WHOIS/RDAP path
# stays in one place.
our @ISA = ('Email::Abuse::Investigator');

=head1 NAME

Email::Abuse::Investigator::Whois - Look up the owner and abuse contact of an
IP address

=head1 VERSION

Version 0.15

=cut

our $VERSION = '0.15';

=head1 SYNOPSIS

B<Pattern 1: who owns one address?>

	use Email::Abuse::Investigator::Whois;

	my $whois = Email::Abuse::Investigator::Whois->new(timeout => 10);
	my $owner = $whois->lookup_ip('8.8.8.8');

	if (length($owner->{abuse})) {
		print "Report to $owner->{abuse}\n";
	} else {
		print "No complaint address found\n";
	}

B<Pattern 2: does a company want a web form?  (No network is used.)>

	my $provider = $whois->provider_for_host('digitalocean.com');
	if ($provider && $provider->{form}) {
		print "Use the form at $provider->{form}\n";
	}

=head1 DESCRIPTION

This class answers one question: B<who owns this IP address, and where does a
complaint go?>

An B<IP address> is the number of a computer on the internet.  B<WHOIS> and
B<RDAP> are two services that say who owns it.  B<Reverse DNS> gives the name
that belongs to the number.

The class is a small front door to the lookup code in
L<Email::Abuse::Investigator>.  It is a subclass of it, so no code is copied.
C<new()> uses no network; C<lookup_ip()> does.

=head1 COMMON PITFALLS

=over 4

=item * Values that are not found are B<empty strings>, not C<undef>.  Test
them with C<length>.

=item * C<provider_for_host()> returns C<undef> when the company is unknown.
Test it before you read a key from it.

=item * C<abuse> can be an address that is of no use, such as one at an internet
registry.  Check it with C<is_referral_address()>.

=item * C<lookup_ip()> accepts any string and does not check that it is an IP
address.

=item * A time-out looks the same as "nothing found".

=back

=head1 ENCODING

Addresses and host names must be ASCII (write international domain names in the
C<xn--> form).  Organisation names may contain non-ASCII text.  They are decoded
characters when they come from RDAP, and raw bytes when they come from plain
WHOIS, so take care when you print them.

=head1 METHODS

=head2 new()

	my $whois = Email::Abuse::Investigator::Whois->new(timeout => 10);

Takes the same options as C<Email::Abuse::Investigator-E<gt>new()>.  The one
that matters here is C<timeout>, the number of seconds to wait on one network
call.  It defaults to 10.

=head3 Returns

A blessed C<Email::Abuse::Investigator::Whois> object.  No network call is made.

=head3 API SPECIFICATION

=head4 Input

    {
        timeout        => { type => 'integer', optional => 1, min => 0 },
        trusted_relays => { type => 'arrayref', element_type => 'string', optional => 1 },
        verbose        => { type => 'boolean', optional => 1 },
    }

=head4 Output

    { type => 'object', isa => 'Email::Abuse::Investigator::Whois' }

=cut

# new() is inherited: the parent blesses into the calling class.

=head2 lookup_ip()

	my $owner = $whois->lookup_ip('64.227.112.18');

Finds the reverse-DNS name, the organisation name, the abuse contact and the
country code for one address.

=head3 Arguments

=over 4

=item C<$ip> (string, required)

An IPv4 or IPv6 address.  An empty address is refused.

=back

=head3 Returns

A hashref with these keys.  A key whose value the lookup could not find holds an
empty string, never C<undef>:

	ip       the address that was asked about
	rdns     the reverse-DNS name
	org      the organisation that owns the address
	abuse    the abuse contact e-mail address
	country  the two-letter country code

When RDAP and WHOIS both fail, all four looked-up keys are empty strings.

=head3 Side Effects

One reverse-DNS query, then one RDAP query or one WHOIS session.  Results may be
cached by the parent class for one hour.

=head3 Notes

C<abuse> is an e-mail address only.  Some owners publish a web form instead;
C<provider_for_host()> says so.

=head3 Messages

=over 4

=item C<lookup_ip() needs an address>

The address was undefined or empty.

=back

=head3 API SPECIFICATION

=head4 Input

    { ip => { type => 'string', min => 1, position => 0 } }

=head4 Output

    {
        type => 'hashref',
        keys => {
            ip      => { type => 'string' },
            rdns    => { type => 'string' },
            org     => { type => 'string' },
            abuse   => { type => 'string' },
            country => { type => 'string' },
        },
    }

=cut

sub lookup_ip {
	my ($self, $ip) = @_;

	croak('lookup_ip() needs an address') unless(defined($ip) && length($ip));

	my $rdns = $self->_reverse_dns($ip) // '';
	my $info = $self->_whois_ip($ip) || {};

	return {
		'ip'      => $ip,
		'rdns'    => $rdns,
		'org'     => $info->{'org'} // '',
		'abuse'   => $info->{'abuse'} // '',
		'country' => $info->{'country'} // '',
	};
}

=head2 provider_for_host()

	my $entry = $whois->provider_for_host('digitalocean.com');

Looks a hostname up in the provider table that
C<Email::Abuse::Investigator> keeps, so that callers learn the web form, the
alternative to e-mail, without a parsed message.

=head3 Arguments

=over 4

=item C<$host> (string, required)

A hostname or domain.  An empty host is refused.  Subdomains are stripped from
the left until an entry matches, so C<exitfed.wixsite.com> finds the
C<wixsite.com> entry.

=back

=head3 Returns

The provider entry as a hashref, with whichever of C<name>, C<email>, C<form>,
C<note>, C<form_paste> and C<form_upload> the entry has.  C<name> is the
owner's company name, which is worth more than a WHOIS network name such as
C<DIGITALOCEAN-157-230-0-0>.  C<undef> when no entry matches.

=head3 Side Effects

None.  The table is in memory.

=head3 Messages

=over 4

=item C<provider_for_host() needs a hostname>

The host was undefined or empty.

=back

=head3 API SPECIFICATION

=head4 Input

    { host => { type => 'string', min => 1, position => 0 } }

=head4 Output

    { type => 'hashref', optional => 1 }

=cut

sub provider_for_host {
	my ($self, $host) = @_;

	croak('provider_for_host() needs a hostname') unless(defined($host) && length($host));

	return $self->provider_abuse_for_host($host);
}

=head1 SEE ALSO

L<Email::Abuse::Investigator>, L<Email::Abuse::Investigator::DMARC>

=head1 AUTHOR

Nigel Horne, C<< <njh at bandsman.co.uk> >>

=head1 FORMAL SPECIFICATION

This part is for readers who know the Z notation.  You do not need it to use
the class.

=head2 types

    [ADDRESS, HOST, OWNER, ENTRY]
    State == [ timeout : N ]

=head2 new

    State'
    timeout' >= 0

=head2 lookup_ip

    Xi State; ip? : ADDRESS; result! : OWNER
    ip? /= '' /\ result!.ip = ip?
    unknown fields of result! = ''

=head2 provider_for_host

    Xi State; host? : HOST; result! : optional ENTRY
    host? /= '' /\ result! = table(longest suffix of host? in dom table)

=head1 STATE DIAGRAM

There is one state.

    new(...)
       |
       v
    +---------+   lookup_ip: network lookups; answers may be stored in
    |  READY  |---+  the shared one-hour cache
    |         |<--+  provider_for_host: reads the built-in table only
    +---------+

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Nigel Horne.

This program is released under the GNU General Public License, version 2
(gpl_2), as in the F<LICENSE> file.

=cut

1;
