package Email::Abuse::Investigator;

use strict;
use warnings;
use autodie;

# TODO: phishing spam pretending to be from Fidelity Investments, should be
# forwarded to phishing@fidelity.com

use Carp qw(croak carp);
use JSON::PP;
use IO::Select;
use IO::Socket::INET;
BEGIN { $Sub::Private::config{mode} = 'enforce' }
use Sub::Private;
use Sub::Protected;
use MIME::QuotedPrint qw( decode_qp );
use MIME::Base64 qw( decode_base64 );
use Object::Configure;
use Params::Get;
use Params::Validate::Strict 0.44;
use Readonly;
use Readonly::Values::Months;
use Socket qw( inet_aton inet_ntoa AF_INET );
use Time::Piece;

=head1 NAME

Email::Abuse::Investigator - Analyse spam email to identify originating hosts,
hosted URLs, and suspicious domains

=head1 VERSION

Version 0.15

=cut

our $VERSION = '0.15';

=head1 SYNOPSIS

B<Pattern 1: print a report about one message saved in a file>

    use strict;
    use warnings;
    use Email::Abuse::Investigator;

    open(my $fh, '<:raw', 'spam.eml') or die "Cannot open spam.eml: $!";
    my $raw = do { local $/; <$fh> };    # read the whole file
    close($fh);

    my $analyser = Email::Abuse::Investigator->new();
    $analyser->parse_email($raw);
    print $analyser->report();

B<Pattern 2: list the addresses to complain to, and the text to send them>

    use Email::Abuse::Investigator;

    my $raw = do { local $/; binmode(STDIN); <STDIN> };
    my $analyser = Email::Abuse::Investigator->new()->parse_email($raw);

    foreach my $contact ($analyser->abuse_contacts()) {
        print "$contact->{address} ($contact->{role})\n";
    }
    foreach my $form ($analyser->form_contacts()) {
        print "Fill in by hand: $form->{form}\n";
    }
    print $analyser->abuse_report_text();

B<Pattern 3: check many messages, with one new object for each>

    use Email::Abuse::Investigator;

    foreach my $file (glob('spam/*.eml')) {
        open(my $fh, '<:raw', $file) or die "Cannot open $file: $!";
        my $raw = do { local $/; <$fh> };
        close($fh);

        my $analyser = Email::Abuse::Investigator->new(timeout => 5);
        my $risk = $analyser->parse_email($raw)->risk_assessment();
        print "$file: $risk->{level} ($risk->{score})\n";
    }

B<Pattern 4: skip your own mail servers>

    use Email::Abuse::Investigator;

    my $analyser = Email::Abuse::Investigator->new(
        trusted_relays => [ '203.0.113.7', '198.51.100.0/24' ],
    );
    $analyser->parse_email($raw);
    my $origin = $analyser->originating_ip();
    print $origin ? "Sent from $origin->{ip}\n" : "Sender address not found\n";

B<Pattern 5: ask where to report a domain, without any message>

    use Email::Abuse::Investigator;

    my $analyser = Email::Abuse::Investigator->new();
    my $entry = $analyser->provider_abuse_for_host('someone.wixsite.com');
    print "Report to $entry->{email}\n" if $entry && $entry->{email};

=head1 DESCRIPTION

This module looks at one spam or phishing email and helps you complain about
it.  It answers three questions:

=over 4

=item 1. B<Which computer sent the message?>

=item 2. B<Who hosts the web pages that the message links to?>

=item 3. B<Who is responsible for the email addresses in the message?>

=back

For each answer it tries to find an B<abuse address>: the email address where
a company accepts complaints about its customers.

The module only reads and analyses.  B<It never sends email.>  The
C<submit_abuse_report> script, shipped with it, does the sending.

The same distribution also handles DMARC aggregate reports (see
L</WORDS USED IN THIS DOCUMENT>).  L<Email::Abuse::Investigator::DMARC> reads
them, the C<dmarc_abuse> script writes abuse reports from them to files, and
the C<submit_dmarc_report> script sends those reports.

=head1 BEFORE YOU START

=over 4

=item * You need Perl 5.10 or later and the modules in L</REQUIRED MODULES>.

=item * You need the B<complete original message>, with all its header lines.
This is often called "raw", "source" or ".eml".  A forwarded copy, or only
the text you see on screen, is not enough.

=item * Most analysis needs a working internet connection, because the module
asks DNS, RDAP and WHOIS servers about addresses and domains.

=item * Some features work only when an optional module is installed.  See
L</REQUIRED MODULES>.

=back

=head1 WORDS USED IN THIS DOCUMENT

=over 4

=item * B<header> - a line such as C<From:> or C<Subject:> at the top of a
message.  The headers end at the first empty line.  The rest is the B<body>.

=item * B<Received: header> - a line that each mail server adds when it passes
a message on.  Together they show the path of the message.  The newest is at
the top.

=item * B<IP address> - the number of a computer on the internet, such as
C<8.8.8.8> (IPv4) or C<2001:4860:4860::8888> (IPv6).

=item * B<private address> - an IP address used only inside a local network,
or reserved for examples.  Nobody can be reported for it.

=item * B<DNS> - the internet's phone book: it turns a name into an IP
address.  A B<PTR> or B<reverse DNS> (rDNS) lookup does the opposite.  An
B<MX> record names a domain's mail server, and an B<NS> record names its DNS
server.

=item * B<WHOIS> and B<RDAP> - two services that say who owns an IP address or
a domain.  RDAP is the newer one.

=item * B<registrar> - the company where a domain name was bought.

=item * B<registrable domain> - the part of a name that somebody buys:
C<example.co.uk> in C<www.shop.example.co.uk>.

=item * B<URL shortener> - a service that hides a long web address behind a
short one.  A B<redirect cloaker> is a cloud or file-hosting address used in
the same way.

=item * B<SPF>, B<DKIM> and B<DMARC> - three checks that mail servers use to
see whether a sender is who it claims to be.  A B<DMARC aggregate report> is
a daily XML summary that a mail provider sends to the owner of a domain.

=item * B<provider table> - a list built into this module that says, for well
known companies, where their complaints go.

=item * B<cache> - stored answers, so that the same question is not asked
twice.

=back

=head1 COMMON PITFALLS

=head2 Use a new object for each message

Calling C<parse_email()> a second time on the same object clears the results,
but B<not all of the old message text>.  Links from the earlier message can
then appear in the new report, and after an empty message the old headers are
still there.  Always call C<new()> again for each message.  It is cheap,
because lookup answers are cached outside the object.

=head2 Call parse_email() first

Before C<parse_email()>, methods return empty lists or C<undef>, not an error.
C<risk_assessment()> is surprising: with no message it still reports problems
(no date, no recipient), so it gives C<LOW>, not C<INFO>.

=head2 Example IP addresses give no result

C<192.0.2.x>, C<198.51.100.x> and C<203.0.113.x> are reserved for examples,
and addresses such as C<10.x.x.x> are private.  C<originating_ip()> ignores
them all.  A test message that uses only these gives C<undef>.

=head2 Give bytes, not decoded text

Open message files with C<< '<:raw' >>.  If you decode the text first, many
characters are silently deleted.  See L</ENCODING>.

=head2 undef and missing values

=over 4

=item * C<originating_ip()> returns C<undef> when no sender is found.  Test it
before you use it: C<< $origin->{ip} >> on C<undef> stops your program under
C<use strict>.

=item * "Unknown" is not written the same way everywhere.  The originating IP
and URL results use the text C<(unknown)>, C<(no reverse DNS)> or
C<(unresolved)>.  Domain results from C<mailto_domains()> simply B<do not
have> the key.  C<country> can be C<undef>.

=item * C<header_value()> returns an B<empty list> in list context when the
header is missing.  Inside a list, write
C<< scalar($analyser->header_value('Subject')) >>.

=item * Do not pass C<< timeout => undef >> to C<new()>.  It is stored as
C<undef> and does not fall back to the default.  Leave the key out instead.

=item * C<parse_email(undef)> and C<parse_email('')> are accepted and give an
empty result.  C<parse_email()> with nothing at all stops your program.

=back

=head2 Settings from outside your program win

Values from environment variables or configuration files (see
L</CONFIGURATION>) B<replace> the values that you pass to C<new()>.

=head2 How your settings combine with the built-in ones

=over 4

=item * C<trusted_domains> and C<url_shorteners> B<add to> the built-in lists.
You cannot remove a built-in name.

=item * A C<provider_abuse> entry B<replaces> the whole built-in entry for that
domain.  The fields are not merged: if you give only C<email>, the built-in
C<form>, C<note> and C<name> for that domain are lost.

=item * These three tables B<cannot> be passed to C<new()>.  C<new()> accepts
only C<timeout>, C<trusted_relays> and C<verbose>, and any other name stops
your program.

=back

=head2 Do not change the results you are given

The hashrefs that methods return are the module's own stored copies.  If you
change one, later calls and reports see your change.  Copy it first.

=head2 The message can lie

Spammers can write any header, including C<Authentication-Results:> and
extra C<Received:> lines.  The results are good leads, not proof.  Read the
report before you send a complaint.

=head2 A lookup that fails looks like "nothing found"

A time-out or a rate limit gives an empty answer, not an error.

=head2 Trusted relays must be exact

C<trusted_relays> understands single addresses, and IPv4 ranges written as
C<address/bits>.  A wrong range, or an IPv6 range, never matches and gives no
warning.

=head1 ENCODING

An B<encoding> says how characters are stored as bytes.  This module works
with the bytes of the message.  It does not convert between character sets.

=over 4

=item * B<Message passed to parse_email()>: pass the raw bytes.  Bytes of
UTF-8 text, including emoji, are kept as they are.

=item * B<Already decoded Perl text> is B<not> safe.  Every character above
number 255 is deleted, which includes emoji and most non-Latin scripts.
Characters from 128 to 255 stay as single Latin-1 characters.

=item * B<Control characters> (except tab and line ends) are deleted.

=item * B<header_value()> returns bytes.  A header written in the coded form
C<=?UTF-8?B?...?=> is returned as written.  The report decodes it into the
bytes of the character set that it names, and does not convert that set.

=item * B<report() and abuse_report_text()> mostly contain bytes, so write them
to a handle with no encoding layer.  An C<:encoding(UTF-8)> layer encodes the
bytes a second time and garbles non-ASCII text.

=item * B<Organisation names from RDAP> are decoded characters, unlike the
rest.  A name with non-ASCII letters can therefore look wrong, or cause a
"Wide character" warning, when printed next to message text.

=item * B<Domain names>: write international names in their ASCII form, which
starts with C<xn-->.  A non-ASCII name in an email address is not recognised.

=item * B<trusted_relays> and host names that you pass in must be ASCII.

=back

=cut

# -----------------------------------------------------------------------
# Optional modules -- gracefully degraded when absent
# -----------------------------------------------------------------------

# Net::DNS enables MX, NS, AAAA lookups; falls back to gethostbyname
my $HAS_NET_DNS;

# LWP::UserAgent enables RDAP queries; falls back to raw WHOIS
my $HAS_LWP;
my $HAS_CONN_CACHE;

# HTML::LinkExtor enables structural HTML link extraction
my $HAS_HTML_LINKEXTOR;

# CHI enables a persistent cross-message cache for IP/domain data
my $HAS_CHI;

# IO::Socket::IP provides dual-stack (IPv4+IPv6) socket support
my $HAS_IO_SOCKET_IP;

# Domain::PublicSuffix enables accurate eTLD+1 normalisation
my $HAS_PUBLIC_SUFFIX;

# AnyEvent::DNS enables parallel DNS queries
my $HAS_ANYEVENT_DNS;

BEGIN {
	$HAS_NET_DNS       = eval { require Net::DNS;           1 };
	$HAS_LWP           = eval { require LWP::UserAgent;     1 };
	$HAS_CONN_CACHE    = eval { require LWP::ConnCache;     1 };
	$HAS_HTML_LINKEXTOR= eval { require HTML::LinkExtor;    1 };
	$HAS_CHI           = eval { require CHI;                1 };
	$HAS_IO_SOCKET_IP  = eval { require IO::Socket::IP;     1 };
	$HAS_PUBLIC_SUFFIX = eval { require Domain::PublicSuffix; 1 };
	$HAS_ANYEVENT_DNS  = eval { require AnyEvent::DNS;      1 };
}

# -----------------------------------------------------------------------
# Constants -- all magic numbers and strings live here
# -----------------------------------------------------------------------

# WHOIS protocol port (IANA-assigned)
Readonly::Scalar my $WHOIS_PORT        => 43;

# Bytes to read per sysread() call from a WHOIS socket
Readonly::Scalar my $WHOIS_READ_CHUNK  => 4096;

# Maximum WHOIS response bytes stored in whois_raw (keep reports compact)
Readonly::Scalar my $WHOIS_RAW_MAX     => 2048;

# Maximum multipart nesting depth (recursion guard -- RFC 2046 has no limit
# but we cap it to prevent stack exhaustion on crafted messages)
Readonly::Scalar my $MAX_MULTIPART_DEPTH => 20;

# Number of days before registration that triggers recently_registered flag
Readonly::Scalar my $RECENT_REG_DAYS   => 180;

# Number of days ahead of expiry that triggers domain_expires_soon flag
Readonly::Scalar my $EXPIRY_WARN_DAYS  => 30;

# Seconds in a day -- used in date arithmetic throughout
Readonly::Scalar my $SECS_PER_DAY      => 86400;

# Suspicious date window: dates outside +/- 7 days raise a flag
Readonly::Scalar my $DATE_SKEW_DAYS    => 7;

# Maximum positive timezone offset in minutes (+14:00 = Line Islands)
Readonly::Scalar my $TZ_MAX_POS_MINS   => 840;

# Maximum negative timezone offset in minutes (-12:00 = Baker Island)
Readonly::Scalar my $TZ_MAX_NEG_MINS   => 720;

# High-risk score threshold
Readonly::Scalar my $SCORE_HIGH        => 9;

# Medium-risk score threshold
Readonly::Scalar my $SCORE_MEDIUM      => 5;

# Low-risk score threshold
Readonly::Scalar my $SCORE_LOW         => 2;

# Flag severity weights (contribute to the numeric risk score)
Readonly::Hash my %FLAG_WEIGHT => (
	HIGH   => 3,
	MEDIUM => 2,
	LOW    => 1,
	INFO   => 0,
);

# Maximum merged-role display string length before summarisation kicks in
Readonly::Scalar my $ROLE_MAX_LEN      => 80;

# CHI cache TTL in seconds (1 hour -- IP allocations change slowly)
Readonly::Scalar my $CACHE_TTL_SECS    => 3600;

# Default constructor timeout for network operations (seconds)
Readonly::Scalar my $DEFAULT_TIMEOUT   => 10;

# Maximum role string length before truncation
Readonly::Scalar my $ROLE_WRAP_LEN     => 66;

# Maximum redirect hops to follow when resolving shortener/redirect-cloaker URLs
Readonly::Scalar my $REDIRECT_MAX_HOPS => 3;

# The five registries that hand out addresses.  An abuse address at one of
# these is a referral back to the registry's search, not a contact.
Readonly::Array my @REGISTRY_DOMAINS => qw(afrinic.net apnic.net arin.net lacnic.net ripe.net);

# Brand names checked in lookalike-domain detection.
# Overridable at runtime via Object::Configure.
Readonly::Array my @LOOKALIKE_BRANDS => qw(
	paypal apple google amazon microsoft netflix ebay
	instagram facebook twitter linkedin bankofamerica
	wellsfargo chase barclays hsbc lloyds santander
);

# -----------------------------------------------------------------------
# Private ranges -- IPs that are never actionable abuse targets
# -----------------------------------------------------------------------

# Both IPv4 and IPv6 private/reserved ranges.  Each entry is a compiled
# regex; _is_private() iterates over them and returns true on first match.
my @PRIVATE_RANGES = (
	# IPv4 ranges
	qr/^0\./,                         # 0.0.0.0/8  this-network (RFC 1122)
	qr/^127\./,                       # 127.0.0.0/8 loopback
	qr/^10\./,                        # 10.0.0.0/8  RFC 1918
	qr/^192\.168\./,                  # 192.168.0.0/16 RFC 1918
	qr/^172\.(?:1[6-9]|2\d|3[01])\./, # 172.16.0.0/12  RFC 1918
	qr/^169\.254\./,                  # 169.254.0.0/16 link-local
	qr/^100\.(?:6[4-9]|[7-9]\d|1(?:[01]\d|2[0-7]))\./,  # 100.64.0.0/10 CGN (RFC 6598)
	qr/^192\.0\.0\./,                 # 192.0.0.0/24  IETF protocol (RFC 6890)
	qr/^192\.0\.2\./,                 # 192.0.2.0/24  TEST-NET-1 (RFC 5737)
	qr/^198\.51\.100\./,              # 198.51.100.0/24 TEST-NET-2 (RFC 5737)
	qr/^203\.0\.113\./,               # 203.0.113.0/24 TEST-NET-3 (RFC 5737)
	qr/^255\./,                       # 255.0.0.0/8 broadcast
	# IPv6 ranges
	qr/^::1$/,                         # IPv6 loopback
	qr/^fe80:/i,                       # IPv6 link-local (fe80::/10)
	qr/^fc/i,                          # IPv6 ULA fc00::/7
	qr/^fd/i,                          # IPv6 ULA fd00::/8
	qr/^2001:db8:/i,                   # IPv6 documentation range (RFC 3849)
	qr/^64:ff9b:/i,                    # IPv6 NAT64 well-known prefix
);

# Priority-ordered patterns for extracting IPs from Received: headers.
# Covers bracketed IPv4, bracketed IPv6, parenthesised address, and bare dotted-quad.
my @RECEIVED_IP_RE = (
	qr/\[\s*([\d.]+)\s*\]/,                          # [1.2.3.4]
	qr/\[\s*([0-9a-fA-F:]+)\s*\]/,                  # [IPv6 address]
	qr/\(\s*[\w.-]*\s*\[?\s*([\d.]+)\s*\]?\s*\)/,   # (hostname [1.2.3.4])
	qr/from\s+[\w.-]+\s+([\d.]+)/,                  # from hostname addr
	qr/([\d]{1,3}\.[\d]{1,3}\.[\d]{1,3}\.[\d]{1,3})/, # bare dotted-quad fallback
);

# -----------------------------------------------------------------------
# Default configuration -- overridable via Object::Configure
# -----------------------------------------------------------------------

# Object::Configure may overlay
# values from a file before new() uses them.  Use Readonly for constants
# that should never be overridden at runtime.

# -----------------------------------------------------------------------
# Trusted domains (infrastructure -- never report these as abuse targets)
# Can be overrideen at runtime by Object::Configure
# -----------------------------------------------------------------------

my %TRUSTED_DOMAINS = map { $_ => 1 } qw(
	gmail.com googlemail.com yahoo.com outlook.com hotmail.com
	google.com microsoft.com apple.com amazon.com
	googlegroups.com groups.google.com
	fonts.googleapis.com fonts.gstatic.com
	ajax.googleapis.com maps.googleapis.com
	w3.org
	fedex.com ups.com dhl.com usps.com royalmail.com
);

# -----------------------------------------------------------------------
# URL shortener domains (real destination is hidden behind these)
# -----------------------------------------------------------------------

my %URL_SHORTENERS = map { $_ => 1 } qw(
	bit.ly      bitly.com   tinyurl.com  t.co        ow.ly
	goo.gl      is.gd       buff.ly      ift.tt       dlvr.it
	short.link  rebrand.ly  tiny.cc      cutt.ly      rb.gy
	shorturl.at bl.ink      smarturl.it  yourls.org   clicky.me
	snip.ly     adf.ly      bc.vc        lnkd.in      fb.me
	youtu.be
);

# Cloud object-stores and CDN hosting paths commonly abused to serve redirect
# pages that hide the real phishing destination (same evasion as a URL shortener
# but using legitimate cloud infrastructure to pass spam filters).
# Exact-match hosts; suffix patterns are in @REDIRECT_HOST_SUFFIXES below.
my %REDIRECT_HOSTS = map { $_ => 1 } qw(
	storage.googleapis.com
	blob.core.windows.net
	pages.dev
	firebaseapp.com
	web.app
);

# Subdomain-suffix patterns for bucket-style hosting (e.g. mybucket.s3.amazonaws.com).
# Checked by _is_redirect_cloaker() using a suffix match against the bare hostname.
Readonly::Array my @REDIRECT_HOST_SUFFIXES => qw(
	.s3.amazonaws.com
	.s3-website.amazonaws.com
	.cloudfront.net
	.github.io
	.firebaseapp.com
	.web.app
	.translate.goog
);

# -----------------------------------------------------------------------
# Well-known provider abuse contacts
# Can be overrideen at runtime by Object::Configure
# -----------------------------------------------------------------------

# Curated table of provider abuse contacts.  Entries with only a 'form'
# key (no 'email') require web-form submission; abuse_contacts() suppresses
# email addresses for those providers and form_contacts() surfaces them.
# An optional 'name' key holds the owner's company name, for owners whose
# WHOIS answer gives a network name instead, such as DIGITALOCEAN-157-230-0-0.
my %PROVIDER_ABUSE = (
	# Google / Gmail
	'google.com'        => { email => 'abuse@google.com',      note => 'Also report Gmail accounts via https://support.google.com/mail/contact/abuse' },
	'gmail.com'         => { email => 'abuse@google.com',      note => 'Report Gmail spam via https://support.google.com/mail/contact/abuse' },
	'googlemail.com'    => { email => 'abuse@google.com',      note => 'Report via https://support.google.com/mail/contact/abuse' },
	'1e100.net'         => { email => 'abuse@google.com',      note => 'Google infrastructure' },
	'blogspot.com'      => { email => 'abuse@google.com',      note => 'Blogger/Blogspot -- report via https://support.google.com/blogger/answer/76315' },
	'blogger.com'       => { email => 'abuse@google.com',      note => 'Blogger platform abuse' },
	'sites.google.com'        => { email => 'abuse@google.com',               note => 'Google Sites hosted content' },
	'storage.googleapis.com'  => { email => 'google-cloud-compliance@google.com', note => 'Google Cloud Storage bucket abuse -- also report via https://support.google.com/code/go/gce_abuse_report' },
	'gappssmtp.com'           => { email => 'abuse@google.com',               note => 'Google Workspace SMTP signing service -- report account abuse' },
	'translate.goog'          => { email => 'abuse@google.com',               note => 'Google Translate URL proxy used to cloak phishing URLs -- report via https://support.google.com/translate/answer/4431190' },
	'googleusercontent.com'   => { email => 'abuse@google.com',               note => 'Google user content hosting (Docs, Drive, Sites) -- also report via https://support.google.com/drive/answer/2408000' },
	# Microsoft
	'microsoft.com'     => { email => 'abuse@microsoft.com',   note => 'Also report via https://www.microsoft.com/en-us/wdsi/support/report-unsafe-site' },
	'outlook.com'       => { email => 'abuse@microsoft.com',   note => 'Report Outlook spam: https://support.microsoft.com/en-us/office/report-phishing' },
	'hotmail.com'       => { email => 'abuse@microsoft.com',   note => 'Report via https://support.microsoft.com/en-us/office/report-phishing' },
	'live.com'          => { email => 'abuse@microsoft.com',   note => 'Microsoft consumer mail' },
	'office365.com'     => { email => 'abuse@microsoft.com',   note => 'Microsoft 365 infrastructure' },
	'protection.outlook.com' => { email => 'abuse@microsoft.com', note => 'Microsoft EOP gateway' },
	# Yahoo
	'yahoo.com'         => { email => 'abuse@yahoo-inc.com',   note => 'Also use https://io.help.yahoo.com/contact/index' },
	'yahoo.co.uk'       => { email => 'abuse@yahoo-inc.com',   note => 'Yahoo UK' },
	# Apple
	'apple.com'         => { email => 'reportphishing@apple.com', note => 'iCloud / Apple Mail abuse' },
	'icloud.com'        => { email => 'reportphishing@apple.com', note => 'iCloud abuse' },
	'me.com'            => { email => 'reportphishing@apple.com', note => 'Apple legacy mail' },
	# Amazon / AWS
	'amazon.com'        => { email => 'abuse@amazonaws.com',   note => 'Also https://aws.amazon.com/forms/report-abuse' },
	'amazonaws.com'     => { email => 'abuse@amazonaws.com',   note => 'AWS abuse form: https://aws.amazon.com/forms/report-abuse' },
	'amazonses.com'     => { email => 'abuse@amazonaws.com',   note => 'Amazon SES sending infrastructure' },
	# Cloudflare
	'cloudflare.com'    => { email => 'abuse@cloudflare.com',  note => 'Report via https://www.cloudflare.com/abuse/' },
	# Fastly / Akamai
	'fastly.net'        => { email => 'abuse@fastly.com',      note => 'Fastly CDN' },
	'akamai.com'        => { email => 'abuse@akamai.com',      note => 'Akamai CDN' },
	'akamaitechnologies.com' => { email => 'abuse@akamai.com', note => 'Akamai CDN' },
	# Namecheap
	'namecheap.com'     => { email => 'abuse@namecheap.com',   note => 'Registrar abuse' },
	# GoDaddy -- web form only; email bounces
	'godaddy.com'       => {
		form        => 'https://supportcenter.godaddy.com/AbuseReport',
		form_paste  => 'Select the abuse type (spam, phishing, malware etc). '
		             . 'Enter the domain name in the Domain field. '
		             . 'Paste the originating IP, risk flags, and the relevant '
		             . 'Received: headers from the report below.',
		form_upload => 'Take a screenshot of the report as a .png or .jpg, '
		             . 'or export it as a .pdf.',
		note        => 'Registrar/host -- email reports not monitored, use web form',
	},
	# SendGrid / Twilio
	'sendgrid.net'      => { email => 'abuse@sendgrid.com',    note => 'ESP -- include full headers' },
	'sendgrid.com'      => { email => 'abuse@sendgrid.com',    note => 'ESP -- include full headers' },
	# Mailchimp / Mandrill
	'mailchimp.com'     => { email => 'abuse@mailchimp.com',   note => 'ESP abuse' },
	'mandrillapp.com'   => { email => 'abuse@mailchimp.com',   note => 'Mandrill transactional ESP' },
	# OVH
	'ovh.net'           => { email => 'abuse@ovh.net',         note => 'OVH hosting' },
	'ovh.com'           => { email => 'abuse@ovh.com',         note => 'OVH hosting' },
	# OVH US -- ARIN gives abuse@ovh.us for OVH US LLC, whose SD-VIN network
	# does not resemble the domain.
	'ovh.us'            => {
		name     => 'OVH US',
		email    => 'abuse@ovh.us',
		netnames => [ 'SD-VIN' ],
		note     => 'OVH US hosting',
	},
	# Cloud Web Manage (Kamatera) -- RIPE gives abuse@cloudwm.com for the
	# CLOUDWEBMANAGE-EU networks, whose names do not resemble the domain.
	'cloudwm.com'       => {
		name     => 'Cloud Web Manage',
		email    => 'abuse@cloudwm.com',
		netnames => [ 'CLOUDWEBMANAGE-EU', 'CLOUDWEBMANAGE-EU-FR', 'CLOUDWEBMANAGE-EU-LO' ],
		note     => 'Cloud Web Manage / Kamatera hosting',
	},
	# Hetzner
	'hetzner.com'       => { email => 'abuse@hetzner.com',     note => 'Hetzner hosting' },
	# Digital Ocean -- email reports are usually refused: abuse@digitalocean.com
	# runs automated tooling and sends back a standard "use the web form" reply,
	# even when the message carries X-ARF attachments.  Confirmed Dec 2026 with
	# both X-ARF v3 and v4 files.  The web form reaches a person, so prefer it.
	'digitalocean.com'  => {
		name        => 'DigitalOcean',
		email       => 'abuse@digitalocean.com',
		form        => 'https://www.digitalocean.com/company/contact/abuse',
		form_paste  => 'Select the abuse type (Spam or Other Abuse). Give one source '
		             . 'IP per submission. Paste the source IP, the date, and the '
		             . 'DKIM/SPF failure lines from the report below.',
		form_upload => 'Attach the report as .txt or .pdf. An X-ARF JSON file can also '
		             . 'be attached. The form is read by a person; the abuse mailbox is '
		             . 'read by a robot that only accepts X-ARF and then usually refuses.',
		note        => 'Cloud host -- email reports, including X-ARF attachments, '
		             . 'usually get only the automatic reply; use the web form: '
		             . 'https://www.digitalocean.com/company/contact/abuse',
	},
	# Huawei Cloud -- WHOIS gives the network name HUAWEI-CLOUD-SG, its
	# reverse-DNS names are under hwclouds-dns.com, and its abuse address is at
	# huaweicloud.com.  Any of the three finds this entry.
	'huaweicloud.com'   => { name => 'Huawei Cloud', email => 'hwssecurity@huaweicloud.com', note => 'Huawei Cloud abuse desk' },
	'hwclouds-dns.com'  => { name => 'Huawei Cloud', note => 'Huawei Cloud reverse-DNS domain' },
	# Mobinet -- a Mongolian host; WHOIS calls the network MOBINET-MN, and its
	# abuse address is at mobinet.mn, which is what finds this entry.
	'mobinet.mn'        => { name => 'Mobinet', email => 'abuse@mobinet.mn', note => 'Mobinet LLC hosting' },
	# Linode / Akamai
	'linode.com'        => { email => 'abuse@linode.com',      note => 'Linode/Akamai Cloud' },
	# Constant Contact
	'constantcontact.com' => { email => 'abuse@constantcontact.com', note => 'ESP abuse' },
	'r.constantcontact.com' => { email => 'abuse@constantcontact.com', note => 'Constant Contact sending infrastructure' },
	# HubSpot
	'hubspot.com'         => { email => 'abuse@hubspot.com',       note => 'ESP abuse' },
	'hs-analytics.net'    => { email => 'abuse@hubspot.com',       note => 'HubSpot analytics infrastructure' },
	# Campaign Monitor
	'createsend.com'      => { email => 'abuse@campaignmonitor.com', note => 'Campaign Monitor ESP' },
	'cmail20.com'         => { email => 'abuse@campaignmonitor.com', note => 'Campaign Monitor sending infrastructure' },
	# Klaviyo
	'klaviyo.com'         => { email => 'abuse@klaviyo.com',       note => 'ESP abuse' },
	# Brevo (formerly Sendinblue)
	'sendinblue.com'      => { email => 'abuse@sendinblue.com',    note => 'ESP abuse' },
	'brevo.com'           => { email => 'abuse@brevo.com',         note => 'ESP abuse' },
	# Mailgun
	'mailgun.com'         => { email => 'abuse@mailgun.com',       note => 'ESP abuse' },
	'mailgun.org'         => { email => 'abuse@mailgun.com',       note => 'Mailgun sending infrastructure' },
	# Postmark
	'postmarkapp.com'     => { email => 'abuse@postmarkapp.com',   note => 'ESP abuse' },
	# WordPress.com
	'wordpress.com'       => { email => 'abuse@wordpress.com',     note => 'WordPress.com hosted blog -- report via https://en.wordpress.com/abuse/' },
	'wp.com'              => { email => 'abuse@wordpress.com',     note => 'WordPress.com short domain' },
	# Wix -- wixsite.com is the subdomain used for all user-hosted Wix sites
	'wix.com'             => { email => 'abuse@wix.com',           note => 'Wix platform abuse -- report via https://support.wix.com/en/article/reporting-abusive-wix-sites' },
	'wixsite.com'         => { email => 'abuse@wix.com',           note => 'Wix user-hosted site (e.g. exitfed.wixsite.com) -- report the site URL to abuse@wix.com' },
	# Substack
	'substack.com'        => { email => 'abuse@substack.com',      note => 'Substack newsletter platform abuse' },
	# Change.org -- petition platform used by spammers as a redirect destination
	'change.org'          => { email => 'abuse@change.org',        note => 'Change.org petition platform -- report abuse via https://www.change.org/policies/abuse' },
	# ActiveCampaign
	'activecampaign.com'  => { email => 'abuse@activecampaign.com', note => 'ActiveCampaign ESP' },
	'ac-tinker.com'       => { email => 'abuse@activecampaign.com', note => 'ActiveCampaign tracking infrastructure' },
	# Salesforce Marketing Cloud
	'salesforce.com'      => { email => 'abuse@salesforce.com',    note => 'Salesforce Marketing Cloud / ExactTarget ESP' },
	'mc.salesforce.com'   => { email => 'abuse@salesforce.com',    note => 'Salesforce Marketing Cloud sending infrastructure' },
	'exacttarget.com'     => { email => 'abuse@salesforce.com',    note => 'ExactTarget / Salesforce Marketing Cloud ESP' },
	'et.exacttarget.com'  => { email => 'abuse@salesforce.com',    note => 'ExactTarget sending infrastructure' },
	# Vultr
	'vultr.com'           => { name => 'Vultr', email => 'abuse@vultr.com', note => 'Vultr hosting' },
	'vultrusercontent.com' => { name => 'Vultr', email => 'abuse@vultr.com', note => 'Vultr reverse-DNS domain' },
	# Contabo
	'contabo.com'         => { email => 'abuse@contabo.com',       note => 'Contabo hosting' },
	# Leaseweb
	'leaseweb.com'        => { email => 'abuse@leaseweb.com',      note => 'Leaseweb hosting' },
	# M247
	'm247.com'            => { email => 'abuse@m247.com',          note => 'M247 hosting' },
	# MarkMonitor -- web form only
	'markmonitor.com'       => {
		form        => 'https://corp.markmonitor.com/domain/ui/abuse-report',
		form_paste  => 'Complete all fields including the domain name and your '
		             . 'description of the abuse.  Paste the originating IP, '
		             . 'risk flags, and the relevant Received: headers from the '
		             . 'report below.',
		form_upload => 'Take a screenshot of the report as a .png or .jpg, or export it as a .pdf.  MarkMonitor does not accept .eml files.',
		note        => 'Brand-protection registrar -- email reports not processed',
	},
	# URL shortener operators
	'is.gd'             => { email => 'abuse@is.gd',           note => 'URL shortener -- report via https://is.gd/contact.php' },
	'bitly.com'         => { email => 'abuse@bitly.com',        note => 'URL shortener abuse' },
	'bit.ly'            => { email => 'abuse@bitly.com',        note => 'URL shortener abuse' },
	'tinyurl.com'       => { email => 'abuse@tinyurl.com',      note => 'URL shortener abuse' },
	'ow.ly'             => { email => 'abuse@hootsuite.com',    note => 'Hootsuite URL shortener' },
	'buff.ly'           => { email => 'abuse@buffer.com',       note => 'Buffer URL shortener' },
	'rb.gy'             => { email => 'abuse@rb.gy',            note => 'URL shortener abuse' },
	'cutt.ly'           => { email => 'abuse@cutt.ly',          note => 'URL shortener abuse' },
	'shorturl.at'       => { email => 'abuse@shorturl.at',      note => 'URL shortener abuse' },
	# Dynadot -- web form only
	'dynadot.com'           => {
		form        => 'https://www.dynadot.com/report-abuse',
		form_paste  => 'Complete all fields including the domain name and your '
		             . 'description of the abuse.  Paste the originating IP, '
		             . 'risk flags, and the relevant Received: headers from the '
		             . 'report below.',
		form_upload => 'Take a screenshot of the report as a .png or .jpg, '
		             . 'or export it as a .pdf.',
		note        => 'Registrar -- email reports not monitored, use web form',
	},
	# Global Domain Group -- web form only
	'globaldomaingroup.com' => {
		form        => 'https://globaldomaingroup.com/report-abuse',
		form_paste  => 'Complete all fields including the domain name and your '
		             . 'description of the abuse.  Paste the originating IP, '
		             . 'risk flags, and the relevant Received: headers from the '
		             . 'report below.',
		form_upload => 'Attach the original spam message as an .eml file.',
		note        => 'Registrar -- email reports explicitly not accepted',
	},
	# TPG / Internode (Australia)
	'tpgi.com.au'       => { email => 'abuse@tpg.com.au',      note => 'TPG Telecom Australia' },
	'tpg.com.au'        => { email => 'abuse@tpg.com.au',      note => 'TPG Telecom Australia' },
	'internode.on.net'  => { email => 'abuse@internode.on.net',note => 'Internode Australia' },
);

# -----------------------------------------------------------------------
# Constructor
# -----------------------------------------------------------------------

=head1 METHODS

=head2 new( %options )

Creates a new analyser object.  It holds one message at a time.  Creating it
does no network work.

=head3 Usage

    my $analyser = Email::Abuse::Investigator->new();

    my $analyser = Email::Abuse::Investigator->new(
        timeout        => 15,
        trusted_relays => [ '203.0.113.7', '10.0.0.0/8' ],
        verbose        => 1,
    );

=head3 Arguments

All are optional.  Give them as C<< name => value >> pairs, or as one hashref.

=over 4

=item C<timeout> (whole number, 0 or more; default 10)

The number of seconds to wait for one network answer.

=item C<trusted_relays> (arrayref of strings; default empty)

Addresses of your own mail servers, so that they are not reported.  Each is
one address (C<203.0.113.7>) or an IPv4 range (C<10.0.0.0/8>).

=item C<verbose> (true or false; default false)

When true, progress messages are written to standard error.

=back

=head3 Returns

A new C<Email::Abuse::Investigator> object.

=head3 Side Effects

When the C<CHI> module is installed, a cache is created that all objects in
your program share.  Settings from the environment and configuration files are
read (see L</CONFIGURATION>).

=head3 Messages

C<new()> stops with a message from L<Params::Validate::Strict> for an unknown
option name, a negative C<timeout>, or a value of the wrong type.

=head3 API SPECIFICATION

=head4 Input

    {
        timeout        => { type => 'integer', optional => 1, min => 0, default => 10 },
        trusted_relays => { type => 'arrayref', element_type => 'string', optional => 1 },
        verbose        => { type => 'boolean', optional => 1, default => 0 },
    }

=head4 Output

    { type => 'object', isa => 'Email::Abuse::Investigator' }

=cut

# Class-level cross-message CHI cache (shared across all instances).
# Populated lazily on first call to new() when CHI is available.
my $_cache;

sub new {
	my $class = shift;

	# Accept hash or hashref arguments uniformly
	my $params = Params::Validate::Strict::validate_strict({
		args => Params::Get::get_params(undef, \@_) || {},
		schema => {
			timeout => {
				'type'     => 'integer',
				'optional' => 1,
				'min'      => 0,
			},
			trusted_relays => {
				'type'         => 'arrayref',
				'element_type' => 'string',
				'optional'     => 1,
			},
			verbose => {
				'type'     => 'boolean',
				'optional' => 1,
			},
		},
	});

	# Merge in any file-based configuration via Object::Configure
	$params = Object::Configure::configure($class, $params);

	# Initialise the cross-message CHI cache on first construction
	if ($HAS_CHI && !$_cache) {
		$_cache = CHI->new(
			driver     => 'Memory',
			global     => 1,
			expires_in => $CACHE_TTL_SECS,
		);
	}

	# Build and bless the object with default slot values
	return bless {
		timeout        => $DEFAULT_TIMEOUT,
		trusted_relays => [],
		verbose        => 0,
		_raw           => '',
		_headers       => [],
		_body_plain    => '',
		_body_html     => '',
		_received      => [],
		_origin        => undef,
		_urls          => undef,     # lazy-computed by embedded_urls()
		_mailto_domains=> undef,     # lazy-computed by mailto_domains()
		_contacts      => undef,     # lazy-computed by abuse_contacts()
		_domain_info   => {},        # per-message domain analysis cache
		_sending_sw    => [],        # X-Mailer / X-PHP-Originating-Script etc.
		_rcvd_tracking => [],        # per-hop tracking IDs from Received: headers
		%{$params},  # Overlay Object::Configure and caller-supplied values
	}, $class;
}

# -----------------------------------------------------------------------
# Public: parse
# -----------------------------------------------------------------------

=head2 parse_email( $text )

Gives the message to the object.  Call it once, before the other methods.  It
reads the headers and the body; it does no network work.

=head3 Usage

    $analyser->parse_email($raw);
    $analyser->parse_email(\$raw);     # a reference avoids a copy

    # The method returns the object, so calls can be chained
    my $risk = Email::Abuse::Investigator->new()->parse_email($raw)->risk_assessment();

=head3 Arguments

=over 4

=item C<$text> (string, or reference to a string)

The complete message as bytes: headers, an empty line, then the body.  Lines
may end with LF or CRLF.

=back

=head3 Returns

The same object.

=head3 Side Effects

Stores the headers, decodes the body (quoted-printable, base64 and multipart)
and notes which mail software was used.  Earlier results are thrown away.

=head3 Notes

Use a new object for each message: see L</COMMON PITFALLS>.  A damaged
base64 or quoted-printable part does not stop your program.  Multipart
messages nested more than 20 deep produce a warning, and the rest is skipped.

=head3 Messages

=over 4

=item C<parse_email() requires a string or scalar reference>

You passed another kind of reference, such as an array.

=back

=head3 API SPECIFICATION

=head4 Input

    { text => { type => [ 'string', 'scalarref' ], position => 0 } }

=head4 Output

    { type => 'object', isa => 'Email::Abuse::Investigator' }

=cut

# TODO: Allow a Mail::Message object to be passed in
sub parse_email {
	my $self = shift;

	# Accept both positional string and named 'text' argument
	my $args = Params::Get::get_params('text', \@_);
	my $text = $args->{text};

	# Dereference a scalar-ref in a single clean pass
	$text = $$text if ref($text) eq 'SCALAR';

	# Any other reference type is a programming error
	Carp::croak(__PACKAGE__ . ': parse_email() requires a string or scalar reference') if ref($text);

	# Sanitise: strip control characters that could affect terminal output.
	# Keep \t (tabs in headers), \n (line endings), \r (CRLF mail format).
	$text =~ s/[^\x09\x0A\x0D\x20-\x7E\x80-\xFF]//g if defined $text;

	# Store the sanitised raw text for later reproduction in reports
	# TODO: Data Flow Anomaly - D~: _raw is stored and never read
	$self->{_raw} = $text // '';

	# Invalidate all per-message lazy caches
	# TODO: Data Flow Anomaly - not killed: _headers, _received, _body_plain and _body_html keep the previous message
	$self->{_origin}         = undef;
	$self->{_urls}           = undef;
	$self->{_mailto_domains} = undef;
	$self->{_contacts}       = undef;
	$self->{_domain_info}    = {};
	$self->{_risk}           = undef;
	$self->{_auth_results}   = undef;
	$self->{_sending_sw}     = [];
	$self->{_rcvd_tracking}  = [];

	# Perform synchronous header/body parsing (no network I/O)
	$self->_split_message($text) if defined $text && $text =~ /\S/;
	return $self;
}

# -----------------------------------------------------------------------
# Public: originating host
# -----------------------------------------------------------------------

=head2 originating_ip()

Finds the computer that sent the message.  It reads the C<Received:> headers
from the oldest to the newest, and takes the first address that is neither
private nor in C<trusted_relays>.

=head3 Usage

    my $origin = $analyser->originating_ip();
    if ($origin) {
        print "$origin->{ip} belongs to $origin->{org}\n";
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

C<undef> when no address is found.  Otherwise a hashref:

=over 4

=item C<ip> - the address

=item C<rdns> - its host name, or C<(no reverse DNS)>

=item C<org> - the organisation that owns it, or C<(unknown)>

=item C<abuse> - where to complain, or C<(unknown)>

=item C<country> - two-letter country code, or C<undef>

=item C<confidence> - C<high> (two or more public addresses in the path),
C<medium> (one), or C<low> (taken from the C<X-Originating-IP:> header, which
is used only when the path has no public address)

=item C<note> - a sentence saying where the address came from

=back

=head3 Side Effects

One reverse DNS lookup and one owner lookup, the first time.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    {
        type => 'hashref',
        optional => 1,
        keys => {
            ip         => { type => 'string' },
            rdns       => { type => 'string' },
            org        => { type => 'string' },
            abuse      => { type => 'string' },
            country    => { type => 'string', optional => 1 },
            confidence => { type => 'string', memberof => [ 'high', 'medium', 'low' ] },
            note       => { type => 'string' },
        },
    }

=cut

sub originating_ip {
	my $self = $_[0];

	# Return the cached result if we already have it
	$self->{_origin} //= $self->_find_origin();
	return $self->{_origin};
}

# -----------------------------------------------------------------------
# Public: HTTP/HTTPS URLs
# -----------------------------------------------------------------------

=head2 embedded_urls()

Lists the web addresses (C<http://> and C<https://>) in the body, with the
owner of each host.

=head3 Usage

    foreach my $link ($analyser->embedded_urls()) {
        print "$link->{url} is hosted by $link->{org}\n";
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list with one hashref for each different address, or an empty list:

=over 4

=item C<url> - the web address

=item C<host> - the host name in it

=item C<ip> - the address of the host, or C<(unresolved)>

=item C<org>, C<abuse> - owner and complaint address, or C<(unknown)>

=item C<country> - country code, or C<undef>

=back

=head3 Side Effects

DNS and owner lookups for each host.  For URL shorteners and redirect
cloakers, B<the address is visited> (at most 3 steps) to find where it leads,
if C<LWP::UserAgent> is installed.  Visiting a link from a spam message tells
that server that the message was looked at.

=head3 Notes

The destination found by following a shortener is added to the list; the
short address stays too.  Addresses that start with C<//> are read as
C<https://>.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub embedded_urls {
	my $self = $_[0];

	$self->{_urls} //= $self->_extract_and_resolve_urls();
	return @{ $self->{_urls} };
}

# -----------------------------------------------------------------------
# Public: mailto / reply-to / from domains
# -----------------------------------------------------------------------

=head2 mailto_domains()

Lists the domains of the email addresses in the message, and looks each one
up.  Addresses are taken from the C<From:>, C<Reply-To:>, C<Return-Path:> and
C<Sender:> headers, the C<Message-ID:>, DKIM signatures, C<List-Unsubscribe:>
(which may also give web addresses) and the body.

=head3 Usage

    foreach my $domain ($analyser->mailto_domains()) {
        my $registrar = $domain->{registrar} // 'unknown registrar';
        print "$domain->{domain}: $registrar ($domain->{source})\n";
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list of hashrefs, or an empty list.  C<domain> and C<source> (where it was
found) are always present.  The other keys are present only when the lookup
found something:

=over 4

=item C<web_ip>, C<web_org>, C<web_abuse> - the web server

=item C<mx_host>, C<mx_ip>, C<mx_org>, C<mx_abuse> - the mail server

=item C<ns_host>, C<ns_ip>, C<ns_org>, C<ns_abuse> - the DNS server

=item C<registrar>, C<registrar_abuse> - where the domain was bought

=item C<registered>, C<expires> - dates

=item C<recently_registered> - 1 when registered less than 180 days ago

=item C<whois_raw> - the start of the WHOIS answer

=back

Domains of the B<recipients> are left out, and so are well known services
that are never the target of a complaint.

=head3 Side Effects

Several DNS and WHOIS lookups for each domain.

=head3 Notes

The C<mx_> and C<ns_> keys need the C<Net::DNS> module.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub mailto_domains {
	my $self = $_[0];

	$self->{_mailto_domains} //= $self->_extract_and_analyse_domains();
	return @{ $self->{_mailto_domains} };
}

=head2 all_domains()

Lists every registrable domain in the message, from both the web addresses and
the email addresses.

=head3 Usage

    print "$_\n" foreach $analyser->all_domains();

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list of lower-case domain names, without repeats.

=head3 Side Effects

Runs C<embedded_urls()> and C<mailto_domains()> if they have not run yet.

=head3 Notes

C<Domain::PublicSuffix>, when installed, finds the registrable part more
accurately.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'string' }   # returned as a list

=cut

sub all_domains {
	my $self = $_[0];
	my (%seen, @out);

	# Collect registrable domains from URL hosts first
	for my $u ($self->embedded_urls()) {
		my $dom = _registrable($u->{host});
		push @out, $dom if $dom && !$seen{$dom}++;
	}

	# Then from contact domains (normalise subdomains to registrable parent)
	for my $d ($self->mailto_domains()) {
		my $dom = _registrable($d->{domain}) // $d->{domain};
		push @out, $dom if $dom && !$seen{$dom}++;
	}
	return @out;
}

=head2 unresolved_contacts()

Lists the hosts and domains for which no complaint address was found, so that
a person can look at them.

=head3 Usage

    foreach my $item ($analyser->unresolved_contacts()) {
        print "Check by hand: $item->{domain} ($item->{source})\n";
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list of hashrefs with C<domain>, C<type> (C<url_host> or C<domain>) and
C<source>.

=head3 Side Effects

Runs the other lookups if they have not run yet.

=head3 Notes

Domains seen only in C<From:>, C<Return-Path:> or C<Sender:> are left out,
because anyone can fake these headers.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub unresolved_contacts {
	my $self = $_[0];

	# Build a set of domains already covered by email or form contacts
	my %covered;
	for my $c ($self->abuse_contacts(), $self->form_contacts()) {
		my $dom = $c->{form_domain};
		unless ($dom) {
			# Extract domain from abuse email address
			($dom) = ($c->{address} // '') =~ /\@([\w.-]+)/;
		}
		$covered{lc $dom}++ if $dom;
	}

	# Also mark URL hosts that already have a resolved abuse address
	for my $u ($self->embedded_urls()) {
		(my $bare = lc $u->{host}) =~ s/^www\.//;
		$covered{$bare}++ if $u->{abuse} && $u->{abuse} ne '(unknown)'
			&& !$self->is_referral_address($u->{abuse});
	}

	my (@out, %seen);

	# Check URL hosts first
	for my $u ($self->embedded_urls()) {
		(my $bare = lc $u->{host}) =~ s/^www\.//;
		next if $covered{$bare};
		next if $self->_provider_abuse_for_host($bare);
		next if $seen{"url:$bare"}++;
		push @out, {
			domain => $u->{host},
			type   => 'url_host',
			source => 'URL in body',
		};
	}

	# Then check contact domains, skipping spoofable-header-only sources
	for my $d ($self->mailto_domains()) {
		my $dom    = $d->{domain};
		my $source = $d->{source} // '';
		next if $source =~ /^(?:From:|Return-Path:|Sender:) header$/;
		next if $covered{lc $dom};
		next if $self->_provider_abuse_for_host($dom);
		next if $seen{"dom:$dom"}++;
		push @out, {
			domain => $dom,
			type   => 'domain',
			source => $source,
		};
	}

	return @out;
}

# -----------------------------------------------------------------------
# Public: sending software fingerprint
# -----------------------------------------------------------------------

=head2 sending_software()

Lists headers that show which program or web script sent the message.  On
shared web hosting they can name the exact script and account, which helps the
hosting company.

=head3 Usage

    foreach my $clue ($analyser->sending_software()) {
        print "$clue->{header}: $clue->{value}\n";
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list of hashrefs with C<header> (lower case), C<value> and C<note> (what
it means), in header-name order.  The headers looked for are C<X-Mailer>,
C<User-Agent>, C<X-PHP-Originating-Script>, C<X-Source>, C<X-Source-Host> and
C<X-Source-Args>.

=head3 Side Effects

None.  The data was collected by C<parse_email()>.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub sending_software {
	my $self = $_[0];

	return @{ $self->{_sending_sw} };
}

# -----------------------------------------------------------------------
# Public: per-hop tracking IDs
# -----------------------------------------------------------------------

=head2 received_trail()

Lists what each mail server wrote about the message.  A mail company can use
these details to find the message in its records.

=head3 Usage

    foreach my $hop ($analyser->received_trail()) {
        my $id = $hop->{id} // '?';
        print "server id $id\n";
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list of hashrefs, oldest first.  C<received> is the whole header; C<ip>,
C<for> (the recipient) and C<id> (the server's reference) may each be
C<undef>.  Private addresses are included here.

=head3 Side Effects

None.  The data was collected by C<parse_email()>.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub received_trail {
	my $self = $_[0];

	return @{ $self->{_rcvd_tracking} };
}

# -----------------------------------------------------------------------
# Public: risk assessment
# -----------------------------------------------------------------------

=head2 risk_assessment()

Gives a score that says how much the message looks like spam or phishing, with
the reasons.

=head3 Usage

    my $risk = $analyser->risk_assessment();
    print "$risk->{level}: score $risk->{score}\n";
    foreach my $flag (@{ $risk->{flags} }) {
        print "  [$flag->{severity}] $flag->{detail}\n";
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A hashref with C<level>, C<score> and C<flags>.  Each flag has C<severity>,
C<flag> (a fixed short name) and C<detail> (a sentence).

A HIGH flag adds 3 to the score, MEDIUM adds 2, LOW adds 1 and INFO adds 0.
A score of 9 or more is C<HIGH>, 5 or more is C<MEDIUM>, 2 or more is C<LOW>,
and anything less is C<INFO>.

The flag names, by severity:

=over 4

=item HIGH

C<residential_sending_ip> (looks like a home connection), C<no_reverse_dns>,
C<spf_fail>, C<dkim_fail>, C<dmarc_fail>, C<display_name_domain_spoof> (the
shown name mentions another domain), C<recently_registered_domain>,
C<domain_expires_soon> (within 30 days), C<domain_expired>,
C<lookalike_domain> (contains a well known brand name)

=item MEDIUM

C<low_confidence_origin>, C<spf_softfail>, C<dkim_domain_mismatch> (when DKIM
did not pass), C<missing_date>, C<implausible_timezone>,
C<free_webmail_sender>, C<reply_to_differs_from_from>,
C<undisclosed_recipients>, C<url_shortener>, C<redirect_cloaker>

=item LOW

C<suspicious_date> (more than 7 days from now), C<encoded_subject>,
C<http_not_https>

=item INFO

C<high_spam_country>, C<dkim_domain_mismatch> (when DKIM passed)

=back

=head3 Side Effects

Runs the lookups that the checks need.

=head3 Notes

The SPF, DKIM and DMARC results are read from the
C<Authentication-Results:> header.  The module does not check them itself.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    {
        type => 'hashref',
        keys => {
            level => { type => 'string', memberof => [ 'HIGH', 'MEDIUM', 'LOW', 'INFO' ] },
            score => { type => 'integer', min => 0 },
            flags => { type => 'arrayref' },
        },
    }

=cut

sub risk_assessment {
	my $self = $_[0];

	return $self->{_risk} if $self->{_risk};

	my (@flags, $score);
	$score = 0;

	# Closure to record a flag and accumulate its weight
	my $flag = sub {
		my ($severity, $name, $detail) = @_;
		$score += $FLAG_WEIGHT{$severity} // 1;
		push @flags, { severity => $severity, flag => $name, detail => $detail };
	};

	$self->_risk_check_origin($flag);
	$self->_risk_check_auth($flag);
	$self->_risk_check_date($flag);
	$self->_risk_check_identity($flag);
	$self->_risk_check_urls_and_domains($flag);

	# Determine overall risk level from accumulated score
	my $level = $score >= $SCORE_HIGH   ? 'HIGH'
	          : $score >= $SCORE_MEDIUM ? 'MEDIUM'
	          : $score >= $SCORE_LOW    ? 'LOW'
	          :                           'INFO';

	$self->{_risk} = { level => $level, score => $score, flags => \@flags };
	return $self->{_risk};
}

# _risk_check_origin( $flag )
#
# Purpose:
#   Evaluate the originating IP for residential rDNS, absent rDNS,
#   low-confidence origin, and high-spam-volume country.
#
# Entry criteria:
#   $flag -- coderef( severity, name, detail ) that accumulates flags.
#
# Exit status:
#   Returns nothing; side effects via $flag closure.

sub _risk_check_origin :Private {
	my ($self, $flag) = @_;
	my $orig = $self->originating_ip();
	return unless $orig;

	return if(!defined($orig->{ip}));

	# Residential / broadband rDNS patterns suggest a compromised host
	if ($orig->{rdns} && $orig->{rdns} =~ /
		\d+[-_.]\d+[-_.]\d+[-_.]\d+   # dotted-quad in rDNS
		| (?:dsl|adsl|cable|broad|dial|dynamic|dhcp|ppp|
		     residential|cust|home|pool|client|user|
		     static\d|host\d)
	/xi) {
		$flag->('HIGH', 'residential_sending_ip',
			"Sending IP $orig->{ip} rDNS '$orig->{rdns}' looks like a broadband/residential line, not a legitimate mail server");
	}

	# Absence of rDNS is a strong spam indicator
	if (!$orig->{rdns} || $orig->{rdns} eq '(no reverse DNS)') {
		$flag->('HIGH', 'no_reverse_dns',
			"Sending IP $orig->{ip} has no reverse DNS -- legitimate mail servers always have rDNS");
	}

	# Low-confidence origin means the IP came from an unverifiable header
	if ($orig->{confidence} eq 'low') {
		$flag->('MEDIUM', 'low_confidence_origin',
			"Originating IP taken from unverified header ($orig->{note})");
	}

	# Statistically high-volume spam countries (informational only)
	if ($orig->{country} && $orig->{country} =~ /^(?:CN|RU|NG|VN|IN|PK|BD)$/) {
		$flag->('INFO', 'high_spam_country',
			'Sending IP is in ' . _country_name($orig->{country}) .
			" ($orig->{country}) -- statistically high spam volume country");
	}
}

# _risk_check_auth( $flag )
#
# Purpose:
#   Evaluate SPF, DKIM, DMARC results and DKIM signing domain alignment.
#
# Entry criteria:
#   $flag -- accumulator coderef.
#
# Exit status:
#   Returns nothing; side effects via $flag closure.

sub _risk_check_auth :Private {
	my ($self, $flag) = @_;
	my $auth = $self->_parse_auth_results_cached();

	if (defined $auth->{spf}) {
		if ($auth->{spf} =~ /^fail/i) {
			$flag->('HIGH', 'spf_fail',
				"SPF result: $auth->{spf} -- sending IP not authorised by domain's SPF record");
		} elsif ($auth->{spf} =~ /^softfail/i) {
			$flag->('MEDIUM', 'spf_softfail',
				"SPF result: softfail (~all) -- sending IP not explicitly authorised");
		} elsif ($auth->{spf} !~ /^pass/i) {
			$flag->('HIGH', 'spf_fail',
				"SPF result: $auth->{spf} -- sending IP not authorised");
		}
	}
	if (defined $auth->{dkim} && $auth->{dkim} !~ /^pass/i) {
		$flag->('HIGH', 'dkim_fail',
			"DKIM result: $auth->{dkim} -- message signature invalid or absent");
	}
	if (defined $auth->{dmarc} && $auth->{dmarc} !~ /^pass/i) {
		$flag->('HIGH', 'dmarc_fail', "DMARC result: $auth->{dmarc}");
	}

	# DKIM signing domain vs From: domain mismatch check
	return unless $auth->{dkim_domain};
	my ($from_domain) = ($self->_header_value('from') // '') =~ /\@([\w.-]+)/;
	return unless $from_domain;
	my $reg_dkim = _registrable($auth->{dkim_domain}) // $auth->{dkim_domain};
	my $reg_from = _registrable(lc $from_domain)     // lc $from_domain;
	return if $reg_dkim eq $reg_from;

	# Passing DKIM with a different domain is normal for ESPs
	if ($auth->{dkim} && $auth->{dkim} =~ /^pass/i) {
		$flag->('INFO', 'dkim_domain_mismatch',
			"DKIM signed by '$auth->{dkim_domain}' but From: domain is '$from_domain'"
			. ' -- message sent via third-party sender (normal for bulk/ESP mail)');
	} else {
		# Failing DKIM plus mismatched domain is more suspicious
		$flag->('MEDIUM', 'dkim_domain_mismatch',
			"DKIM signed by '$auth->{dkim_domain}' but From: domain is '$from_domain'"
			. ' and DKIM did not pass -- possible impersonation');
	}
}

# _risk_check_date( $flag )
#
# Purpose:
#   Validate the Date: header for presence, plausible timezone, and
#   date not too far in the past or future.
#
# Entry criteria:
#   $flag -- accumulator coderef.
#
# Exit status:
#   Returns nothing; side effects via $flag closure.

sub _risk_check_date :Private {
	my ($self, $flag) = @_;
	my $date_raw = $self->_header_value('date');

	if (!$date_raw || $date_raw !~ /\S/) {
		$flag->('MEDIUM', 'missing_date',
			'No Date: header -- violates RFC 5322; common in spam');
		return;
	}

	# Check for an implausible timezone offset (outside real-world bounds)
	if ($date_raw =~ /([+-])(\d{2})(\d{2})\s*$/) {
		my ($sign, $hh, $mm) = ($1, $2, $3);
		my $offset_mins = $hh * 60 + $mm;
		my $implausible = $mm >= 60
			|| ($sign eq '+' && $offset_mins > $TZ_MAX_POS_MINS)
			|| ($sign eq '-' && $offset_mins > $TZ_MAX_NEG_MINS);
		if ($implausible) {
			$flag->('MEDIUM', 'implausible_timezone',
				"Date: '$date_raw' contains an implausible timezone offset "
				. "($sign$hh$mm) -- header is likely forged");
		}
	}

	# Check for dates more than DATE_SKEW_DAYS outside the analysis window
	my $date_epoch = _parse_rfc2822_date($date_raw);
	return unless defined $date_epoch;
	my $delta = time() - $date_epoch;
	if ($delta > $DATE_SKEW_DAYS * $SECS_PER_DAY) {
		$flag->('LOW', 'suspicious_date',
			"Date: '$date_raw' is more than $DATE_SKEW_DAYS days in the past");
	} elsif ($delta < -($DATE_SKEW_DAYS * $SECS_PER_DAY)) {
		$flag->('LOW', 'suspicious_date',
			"Date: '$date_raw' is more than $DATE_SKEW_DAYS days in the future");
	}
}

# _risk_check_identity( $flag )
#
# Purpose:
#   Check From: display-name spoofing, free webmail, Reply-To mismatch,
#   undisclosed recipients, and MIME-encoded Subject.
#
# Entry criteria:
#   $flag -- accumulator coderef.
#
# Exit status:
#   Returns nothing; side effects via $flag closure.

sub _risk_check_identity :Private {
	my ($self, $flag) = @_;
	my $from_raw     = $self->_header_value('from') // '';
	my $from_decoded = $self->_decode_mime_words($from_raw);

	# Display-name domain spoofing: "PayPal paypal.com" <phish@evil.example>
	if ($from_decoded =~ /^"?([^"<]+?)"?\s*<([^>]+)>/) {
		my ($display, $addr) = ($1, $2);
		while ($display =~ /\b([\w-]+\.(?:com|net|org|io|co|uk|au|gov|edu))\b/gi) {
			my $disp_domain = lc $1;
			my ($addr_domain) = $addr =~ /\@([\w.-]+)/;
			$addr_domain = lc($addr_domain // '');
			my $reg_disp = _registrable($disp_domain);
			my $reg_addr = _registrable($addr_domain);
			if ($reg_disp && $reg_addr && $reg_disp ne $reg_addr) {
				$flag->('HIGH', 'display_name_domain_spoof',
					"From: display name mentions '$disp_domain' but actual address is <$addr>");
			}
		}
	}

	# Free webmail sender flag (no corporate infrastructure)
	if ($from_raw =~ /\@(gmail|yahoo|hotmail|outlook|live|aol|protonmail|yandex)\./i
	 || $from_raw =~ /\@mail\.ru(?:[\s>]|$)/i) {
		$flag->('MEDIUM', 'free_webmail_sender',
			"Message sent from free webmail address ($from_raw)");
	}

	# Reply-To differs from From: -- replies harvested by different address
	my $reply_to = $self->_header_value('reply-to');
	if ($reply_to) {
		my ($from_addr)  = $from_raw =~ /([\w.+%-]+\@[\w.-]+)/;
		my ($reply_addr) = $reply_to =~ /([\w.+%-]+\@[\w.-]+)/;
		if ($from_addr && $reply_addr && lc($from_addr) ne lc($reply_addr)) {
			$flag->('MEDIUM', 'reply_to_differs_from_from',
				"Reply-To ($reply_addr) differs from From: ($from_addr)");
		}
	}

	# Undisclosed or absent To: header
	my $to = $self->_header_value('to') // '';
	if ($to =~ /undisclosed|:;/ || $to eq '') {
		$flag->('MEDIUM', 'undisclosed_recipients',
			"To: header is '$to' -- message was bulk-sent with hidden recipient list");
	}

	# MIME-encoded Subject (potential filter evasion)
	my $subj_raw = $self->_header_value('subject') // '';
	if ($subj_raw =~ /=\?[^?]+\?[BQ]\?/i) {
		$flag->('LOW', 'encoded_subject',
			"Subject line is MIME-encoded: '$subj_raw' (decoded: '"
			. $self->_decode_mime_words($subj_raw) . "')");
	}
}

# _risk_check_urls_and_domains( $flag )
#
# Purpose:
#   Check embedded URLs for shorteners and plain HTTP, and contact domains
#   for recent registration, imminent expiry, and lookalike brand names.
#
# Entry criteria:
#   $flag -- accumulator coderef.
#
# Exit status:
#   Returns nothing; side effects via $flag closure.

sub _risk_check_urls_and_domains :Private {
	my ($self, $flag) = @_;
	my (%shortener_seen, %cloaker_seen, %url_host_seen);

	for my $u ($self->embedded_urls()) {
		# Skip trusted infrastructure -- these are not spam indicators
		next unless($u->{host});
		my $bare = lc $u->{host};
		next unless defined($bare);
		$bare =~ s/^www\.//;
		next if $self->{trusted_domains}->{$bare};
		next if $TRUSTED_DOMAINS{$bare};

		# URL shortener hides real destination
		if(($URL_SHORTENERS{$bare} || $self->{url_shorteners}->{$bare}) && !$shortener_seen{$bare}++) {
			$flag->('MEDIUM', 'url_shortener',
				"$u->{host} is a URL shortener -- the real destination is hidden");
		}
		# Cloud object-store / CDN used as a redirect cloaker
		if ($self->_is_redirect_cloaker($bare) && !$cloaker_seen{$bare}++) {
			$flag->('MEDIUM', 'redirect_cloaker',
				"$u->{host} is a cloud storage or CDN host used as a redirect cloaker -- the real phishing destination is hidden behind a client-side redirect");
		}
		# Plain HTTP provides no encryption
		if ($u->{url} =~ m{^http://}i && !$url_host_seen{ $u->{host} }++) {
			$flag->('LOW', 'http_not_https',
				"$u->{host} linked over plain HTTP -- no encryption");
		}
	}

	# Domain-level checks against contact/reply domains
	for my $d ($self->mailto_domains()) {
		# Recently registered domain is a common phishing indicator
		if ($d->{recently_registered}) {
			$flag->('HIGH', 'recently_registered_domain',
				"$d->{domain} was registered $d->{registered} (less than ${\$RECENT_REG_DAYS} days ago)");
		}

		# Domain expiry checks
		if ($d->{expires}) {
			if(my $exp = $self->_parse_date_to_epoch($d->{expires})) {
				my $now      = time();
				my $remaining = $exp - $now;
				if ($remaining > 0 && $remaining < $EXPIRY_WARN_DAYS * $SECS_PER_DAY) {
					$flag->('HIGH', 'domain_expires_soon',
						"$d->{domain} expires $d->{expires} -- may be a throwaway domain");
				} elsif ($remaining <= 0) {
					$flag->('HIGH', 'domain_expired',
						"$d->{domain} expired $d->{expires} -- domain has lapsed");
				}
			}
		}

		# Lookalike domain check (brand name in a non-brand domain)
		for my $brand (@LOOKALIKE_BRANDS) {
			next if(!defined($d->{domain}));
			if ($d->{domain} =~ /\Q$brand\E/i &&
			    $d->{domain} !~ /^\Q$brand\E\.(?:com|co\.uk|net|org)$/) {
				$flag->('HIGH', 'lookalike_domain',
					"$d->{domain} contains brand name '$brand' but is not the real domain -- possible phishing");
				last;
			}
		}
	}
}

# -----------------------------------------------------------------------
# Public: abuse report text
# -----------------------------------------------------------------------

=head2 abuse_report_text()

Builds a short plain-text complaint that you can put in an email to an abuse
desk: the risk level, the reasons, the sender's address, the web addresses,
the contacts and the message headers.  The message body is left out.

=head3 Usage

    my $text = $analyser->abuse_report_text();
    foreach my $contact ($analyser->abuse_contacts()) {
        # send $text to $contact->{address} with your own mail code
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A string that ends with a new line.  It is never empty.

=head3 Side Effects

Runs the lookups that it needs.

=head3 Notes

Control characters are removed.  The headers include the recipient's
address, so check that you are happy to share it.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'string', min => 1 }

=cut

sub abuse_report_text {
	my $self = $_[0];
	my @out;

	push @out, 'This is an automated abuse report generated by Email::Abuse::Investigator.',
		 'Please investigate the following spam/phishing message.',
		'';

	my $risk = $self->risk_assessment();
	push @out, "RISK LEVEL: $risk->{level} (score: $risk->{score})",
		'';

	# List each red flag with its severity prefix
	if (@{ $risk->{flags} }) {
		push @out, 'RED FLAGS IDENTIFIED:';
		for my $f (@{ $risk->{flags} }) {
			push @out, "  [$f->{severity}] " . _sanitise_output($f->{detail});
		}
		push @out, '';
	}

	# Originating IP summary block
	my $orig = $self->originating_ip();
	if ($orig) {
		push @out, 'ORIGINATING IP: ' . _sanitise_output("$orig->{ip} ($orig->{rdns})"),
			'NETWORK OWNER:  ' . _sanitise_output($orig->{org}),
			'';
	}

	# List every reported URL so the receiving abuse desk knows exactly
	# which resources to investigate or suspend.
	my @urls = $self->embedded_urls();
	if (@urls) {
		push @out, 'REPORTED URLs:';
		for my $u (@urls) {
			push @out, '  ' . _sanitise_output($u->{url});
			my @meta;
			push @meta, "host: $u->{host}"   if $u->{host};
			push @meta, "IP: $u->{ip}"       if $u->{ip} && $u->{ip} ne '(unresolved)';
			push @meta, "org: $u->{org}"     if $u->{org} && $u->{org} ne '(unknown)';
			push @out, '    (' . join('  ', @meta) . ')' if @meta;
		}
		push @out, '';
	}

	# Email abuse contacts
	my @contacts = $self->abuse_contacts();
	if (@contacts) {
		push @out, 'ABUSE CONTACTS:';
		push @out, '  ' . _sanitise_output("$_->{address} ($_->{role})") for @contacts;
		push @out, '';
	}

	# Web-form contacts (providers that reject email)
	if(my @form_cs = $self->form_contacts()) {
		push @out, 'WEB-FORM REPORTS REQUIRED:',
			'  The following parties do not accept email -- submit manually:';
		for my $c (@form_cs) {
			push @out, "  [$c->{role}]",
				'    Form   : ' . _sanitise_output($c->{form});
			push @out, '    Domain : ' . _sanitise_output($c->{form_domain}) if $c->{form_domain};
			push @out, '    Paste  : ' . _sanitise_output($c->{form_paste})  if $c->{form_paste};
			push @out, '    Upload : ' . _sanitise_output($c->{form_upload}) if $c->{form_upload};
		}
		push @out, '';
	}

	# Separator and raw headers (body excluded for brevity)
	push @out, '-' x 72,
		'ORIGINAL MESSAGE HEADERS:',
		'-' x 72;

	for my $h (@{ $self->{_headers} }) {
		push @out, _sanitise_output("$h->{name}: $h->{value}");
	}
	push @out, '';

	return join("\n", @out);
}

# -----------------------------------------------------------------------
# Public: abuse contacts
# -----------------------------------------------------------------------

=head2 abuse_contacts()

Lists the email addresses to complain to.  It collects them from the sender's
network, the web hosts, the domains in the message (web, mail, DNS and
registrar), the mail provider named in the headers, the DKIM signer, the
C<List-Unsubscribe:> service and reply addresses in the body.

=head3 Usage

    my @addresses = map { $_->{address} } $analyser->abuse_contacts();

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list with one hashref for each different address, or an empty list:

=over 4

=item C<address> - the email address.  Note: the key is C<address>, not C<email>.

=item C<role> - why this address is listed, as one readable string

=item C<roles> - arrayref of all the reasons

=item C<note> - extra detail

=item C<via> - C<provider-table>, C<ip-whois> or C<domain-whois>

=back

=head3 Side Effects

Runs the lookups that it needs.

=head3 Notes

Companies that take complaints only through a web page are in
C<form_contacts()> instead.  Addresses at the internet address registries are
left out (see C<is_referral_address()>).  When the reasons are too long to
read, C<role> becomes a summary that starts "N routes:".

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub abuse_contacts {
	my $self = $_[0];
	$self->{_contacts} //= [ $self->_compute_abuse_contacts() ];
	return @{ $self->{_contacts} };
}

# _compute_abuse_contacts() -> list of contact hashrefs
#
# Purpose:
#   Actual implementation of abuse_contacts(). Separated so the public
#   method can cache without duplicating logic.
#
# Entry criteria:
#   parse_email() must have been called.
#
# Exit status:
#   Returns list of deduplicated contact hashrefs.

sub _compute_abuse_contacts :Private {
	my $self = $_[0];

	my (@contacts, %seen_idx);

	# Inner closure: add one contact entry, merging roles for duplicate addresses
	my $add = sub {
		my (%args) = @_;
		my $addr = lc($args{address} // '');
		return unless $addr && $addr =~ /\@/;

		# A registry mailbox or placeholder never reaches the owner
		return if $self->is_referral_address($addr);

		# Suppress addresses belonging to form-only providers (no email accepted)
		if ($addr =~ /\@([\w.-]+)$/) {
			my $dom = $1;
			my $pa  = $self->_provider_abuse_for_host($dom);
			return if $pa && $pa->{form} && !$pa->{email};
		}

		if (exists $seen_idx{$addr}) {
			# Merge the new role into the existing entry
			my $entry = $contacts[ $seen_idx{$addr} ];
			push @{ $entry->{roles} }, $args{role};

			# Collapse repeated role labels to avoid unreadable strings
			my (%role_counts, @ordered_roles);
			for my $r (@{ $entry->{roles} }) {
				push @ordered_roles, $r unless $role_counts{$r}++;
			}
			my @display = map {
				$role_counts{$_} > 1 ? "$_ (x$role_counts{$_})" : $_
			} @ordered_roles;
			my $joined = join(' and ', @display);

			# Summarise if the merged string is too long to read.
			# "URL host: hostname" entries are grouped by listing the actual
			# hostnames so the summary is actionable (e.g. "URL host: a.example,
			# b.example" rather than the unhelpful "URL host, URL host").
			# All other role types fall back to stripping at the first [:(\d]
			# boundary to produce a compact type label.
			if (length($joined) > $ROLE_MAX_LEN) {
				my (@url_hosts, %seen_short, @short);
				for my $r (@display) {
					if ($r =~ /^URL host:\s*(.+)$/) {
						push @url_hosts, $1;
					} else {
						(my $s = $r) =~ s/[:(\d].*//;
						$s =~ s/\s+$//;
						push @short, $s unless $seen_short{$s}++;
					}
				}
				my @parts;
				if (@url_hosts) {
					my $extra = @url_hosts > 3
						? ' and ' . (@url_hosts - 3) . ' more' : '';
					my @shown = @url_hosts > 3 ? @url_hosts[0..2] : @url_hosts;
					push @parts, 'URL host: ' . join(', ', @shown) . $extra;
				}
				push @parts, @short;
				$joined = scalar(@display) . ' routes: ' . join(', ', @parts);
			}
			$entry->{role} = $joined;
			return;
		}

		# First time seeing this address -- record and store
		$seen_idx{$addr} = scalar @contacts;
		$args{roles} = [ $args{role} ];
		push @contacts, \%args;
	};

	# Route 1 -- Sending ISP (originating IP)
	my $orig = $self->originating_ip();
	if ($orig) {
		my $pa = $self->_provider_abuse_for_ip($orig->{ip}, $orig->{rdns});
		if ($pa) {
			$add->(
				role    => 'Sending ISP',
				address => $pa->{email},
				note    => "$orig->{ip} ($orig->{rdns}) -- $pa->{note}",
				via     => 'provider-table',
			);
		}
		if ($orig->{abuse} && $orig->{abuse} ne '(unknown)') {
			$add->(
				role    => 'Sending ISP',
				address => $orig->{abuse},
				note    => "Network owner of originating IP $orig->{ip} ($orig->{org})",
				via     => 'ip-whois',
			);
		}
	}

	# Route 2 -- URL hosts
	my %url_host_seen;
	for my $u ($self->embedded_urls()) {
		next if $url_host_seen{ $u->{host} }++;
		my $bare_host = lc $u->{host};
		$bare_host =~ s/^www\.//;
		# Skip trusted infrastructure (Google, W3C, etc.)
		next if $self->{trusted_domains}->{$bare_host};
		next if $TRUSTED_DOMAINS{$bare_host};
		my $pa = $self->_provider_abuse_for_host($u->{host});
		if ($pa) {
			$add->(
				role    => "URL host: $u->{host}",
				address => $pa->{email},
				note    => "$u->{host} -- $pa->{note}",
				via     => 'provider-table',
			);
		}
		if ($u->{abuse} && $u->{abuse} ne '(unknown)') {
			$add->(
				role    => "URL host: $u->{host}",
				address => $u->{abuse},
				note    => "Hosting $u->{host} ($u->{ip}, $u->{org})",
				via     => 'ip-whois',
			);
		}
	}

	# Route 3 -- Contact domain hosting and registration
	for my $d ($self->mailto_domains()) {
		my $dom = $d->{domain};

		# Web host contact
		if ($d->{web_abuse}) {
			my $pa = $self->_provider_abuse_for_host($dom);
			if ($pa) {
				$add->(role => "Web host of $dom", address => $pa->{email},
				       note => $pa->{note}, via => 'provider-table');
			}
			$add->(
				role    => "Web host of $dom",
				address => $d->{web_abuse},
				note    => sprintf('Hosting %s (%s, %s)',
				             $dom             // '(unknown domain)',
				             $d->{web_ip}     // '(unknown IP)',
				             $d->{web_org}    // '(unknown org)'),
				via     => 'ip-whois',
			);
		}

		# MX (mail host) contact
		if ($d->{mx_abuse}) {
			$add->(
				role    => "Mail host (MX) for $dom",
				address => $d->{mx_abuse},
				note    => sprintf('MX %s (%s, %s)',
				             $d->{mx_host} // '(unknown host)',
				             $d->{mx_ip}   // '(unknown IP)',
				             $d->{mx_org}  // '(unknown org)'),
				via     => 'ip-whois',
			);
		}

		# NS (DNS host) contact
		if ($d->{ns_abuse}) {
			$add->(
				role    => "DNS host (NS) for $dom",
				address => $d->{ns_abuse},
				note    => sprintf('NS %s (%s, %s)',
				             $d->{ns_host} // '(unknown host)',
				             $d->{ns_ip}   // '(unknown IP)',
				             $d->{ns_org}  // '(unknown org)'),
				via     => 'ip-whois',
			);
		}

		# Domain registrar (skip if domain only seen in spoofable headers)
		if ($d->{registrar_abuse}) {
			my $spoofable_only =
				$d->{source} =~ /^(?:From:|Return-Path:|Sender:) header$/ &&
				!scalar(grep {
					$_->{host} &&
					_registrable($_->{host}) eq (_registrable($dom) // $dom)
				} $self->embedded_urls());
			unless ($spoofable_only) {
				$add->(
					role    => "Domain registrar for $dom",
					address => $d->{registrar_abuse},
					note    => 'Registrar: ' . ($d->{registrar} // '(unknown)'),
					via     => 'domain-whois',
				);
			}
		}
	}

	# Route 4 -- From:/Reply-To:/Return-Path:/Sender: account provider
	for my $hname (qw(from reply-to return-path sender)) {
		my $val = $self->_header_value($hname) // next;

		# Extract addr-spec from angle-bracket form to avoid display-name @-signs
		my $addr_spec = ($val =~ /<([^>]*)>\s*$/) ? $1 : $val;
		my ($addr_domain) = $addr_spec =~ /\@([\w.-]+)/;
		next unless $addr_domain;

		# Skip SRS-rewritten forwarder addresses (not the real sender)
		next if $addr_spec =~ /\+SRS[0-9]?=/i;

		my $pa = $self->_provider_abuse_for_host($addr_domain);
		if ($pa) {
			my $role_addr = $addr_spec =~ /\@/ ? $addr_spec : $val;
			$role_addr =~ s/^\s+|\s+$//g;
			$add->(
				role    => "Account provider ($hname: $role_addr)",
				address => $pa->{email},
				note    => $pa->{note},
				via     => 'provider-table',
			);
		}
	}

	# Route 5 -- DKIM signing organisation
	my $auth = $self->_parse_auth_results_cached();
	if ($auth->{dkim_domain}) {
		my $pa = $self->_provider_abuse_for_host($auth->{dkim_domain});
		if ($pa) {
			$add->(
				role    => "DKIM signer: $auth->{dkim_domain}",
				address => $pa->{email},
				note    => $pa->{note},
				via     => 'provider-table',
			);
		}
	}

	# Route 6 -- List-Unsubscribe ESP domain
	my $unsub = $self->_header_value('list-unsubscribe');
	if ($unsub) {
		my @unsub_domains;
		while ($unsub =~ m{https?://([^/:?\s>]+)}gi) {
			push @unsub_domains, lc $1;
		}
		while ($unsub =~ m{mailto:[^@\s>]+\@([\w.-]+)}gi) {
			push @unsub_domains, lc $1;
		}
		my %unsub_seen;
		for my $dom (grep { !$unsub_seen{$_}++ } @unsub_domains) {
			my $pa = $self->_provider_abuse_for_host($dom);
			if ($pa) {
				$add->(
					role    => "ESP / bulk sender (List-Unsubscribe: $dom)",
					address => $pa->{email},
					note    => "$pa->{note} -- responsible for this bulk delivery",
					via     => 'provider-table',
				);
			}
		}
	}

	# Route 7 -- Reply addresses embedded in the message body
	my %body_addr_seen;
	my $combined_body = $self->{_body_plain} . "\n" . $self->{_body_html};
	for my $addr_dom ($self->_domains_from_text($combined_body)) {
		next if $body_addr_seen{$addr_dom}++;
		my $pa = $self->_provider_abuse_for_host($addr_dom);
		next unless $pa && $pa->{email};
		my ($example_addr) = $combined_body =~ /(\S+\@\Q$addr_dom\E)/i;
		$example_addr //= "\@$addr_dom";
		$add->(
			role    => "Reply address in body ($example_addr)",
			address => $pa->{email},
			note    => $pa->{note},
			via     => 'provider-table',
		);
	}

	return @contacts;
}

# -----------------------------------------------------------------------
# Public: provider table lookup
# -----------------------------------------------------------------------

=head2 provider_abuse_for_host()

Looks up one host name in the provider table.  It needs no message and does no
network work.

=head3 Usage

    my $entry = $analyser->provider_abuse_for_host('digitalocean.com');
    print "Use the form at $entry->{form}\n" if $entry && $entry->{form};

=head3 Arguments

=over 4

=item C<$host> (string, not empty)

A host or domain name.  If the full name is not in the table, parts are
removed from the left until a match is found: C<a.wixsite.com> matches
C<wixsite.com>.

=back

=head3 Returns

C<undef> when nothing matches.  Otherwise a hashref with some of C<name>
(company), C<email>, C<form>, C<note>, C<form_paste>, C<form_upload> and
C<netnames>.

=head3 Side Effects

None.

=head3 Messages

=over 4

=item C<provider_abuse_for_host() needs a hostname>

The host was C<undef> or empty.

=back

=head3 API SPECIFICATION

=head4 Input

    { host => { type => 'string', min => 1, position => 0 } }

=head4 Output

    { type => 'hashref', optional => 1 }

=cut

sub provider_abuse_for_host {
	my $self = shift;
	my $host = shift;

	croak('provider_abuse_for_host() needs a hostname')
		unless(defined($host) && length($host));

	return $self->_provider_abuse_for_host($host);
}

=head2 provider_abuse_for_network()

Looks up a B<network name> in the provider table.  A network name is the label
that WHOIS gives a block of addresses, such as C<SD-VIN>, which may look
nothing like the company's name.

=head3 Usage

    my $entry = $analyser->provider_abuse_for_network('SD-VIN');

=head3 Arguments

=over 4

=item C<$name> (string, not empty)

The network name.  Capital letters, spaces and punctuation do not matter.

=back

=head3 Returns

The table entry as a hashref, or C<undef>.

=head3 Side Effects

None.

=head3 Messages

=over 4

=item C<provider_abuse_for_network() needs a network name>

The name was C<undef> or empty.

=back

=head3 API SPECIFICATION

=head4 Input

    { name => { type => 'string', min => 1, position => 0 } }

=head4 Output

    { type => 'hashref', optional => 1 }

=cut

sub provider_abuse_for_network {
	my $self = shift;
	my $name = shift;

	croak('provider_abuse_for_network() needs a network name')
		unless(defined($name) && length($name));

	return $self->_provider_abuse_for_network($name);
}

=head2 is_referral_address()

Says whether a complaint address is useless because it belongs to an internet
address registry (C<afrinic.net>, C<apnic.net>, C<arin.net>, C<lacnic.net>,
C<ripe.net>) or is the placeholder C<no-email@>.  Mail sent there does not
reach the owner of the network.

=head3 Usage

    print "skip\n" if $analyser->is_referral_address('abuse@ripe.net');

=head3 Arguments

=over 4

=item C<$address> (string, may be missing)

=back

=head3 Returns

1 for a referral address.  0 for anything else, including C<undef>.

=head3 Side Effects

None.

=head3 API SPECIFICATION

=head4 Input

    { address => { type => 'string', optional => 1, position => 0 } }

=head4 Output

    { type => 'boolean' }

=cut

sub is_referral_address {
	my ($self, $address) = @_;

	return 0 unless(defined($address) && length($address));

	my ($local, $host) = $address =~ /\A([^\@]*)\@([^\@\s]+)\z/;
	return 0 unless(defined($host));

	return 1 if(lc($local) eq 'no-email');

	$host = lc($host);
	foreach my $registry (@REGISTRY_DOMAINS) {
		return 1 if($host eq $registry || $host =~ /\.\Q$registry\E\z/);
	}

	return 0;
}

# -----------------------------------------------------------------------
# Public: form contacts (providers that require web-form submission)
# -----------------------------------------------------------------------

=head2 form_contacts()

Lists the companies that want complaints through a web page, not by email.  A
person has to fill in each form.

=head3 Usage

    foreach my $form ($analyser->form_contacts()) {
        print "Open $form->{form}\n";
        print "Paste: $form->{form_paste}\n" if $form->{form_paste};
    }

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A list with one hashref for each different form, or an empty list:
C<form> (the web page), C<role>, C<note>, C<via>, and sometimes
C<form_domain> (which domain it is about).  C<form_paste> and C<form_upload>
say what to paste or upload, and may be empty strings.

=head3 Side Effects

Runs the lookups that it needs.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'arrayref', element_type => 'hashref' }   # returned as a list

=cut

sub form_contacts {
	my $self = $_[0];

	my (@contacts, %seen);

	# Inner closure: add one form-contact entry, deduplicating by form URL
	my $add = sub {
		my (%args) = @_;
		my $form = $args{form} // '';
		return unless $form;
		return if $seen{$form}++;
		push @contacts, \%args;
	};

	# Route 1 -- Sending ISP
	my $orig = $self->originating_ip();
	if ($orig) {
		my $pa = $self->_provider_abuse_for_ip($orig->{ip}, $orig->{rdns});
		if ($pa && $pa->{form}) {
			$add->(
				role        => 'Sending ISP',
				form        => $pa->{form},
				note        => $pa->{note} // '',
				form_paste  => $pa->{form_paste}  // '',
				form_upload => $pa->{form_upload} // '',
				via         => 'provider-table',
			);
		}
	}

	# Route 2 -- URL hosts
	my %url_host_seen;
	for my $u ($self->embedded_urls()) {
		next if $url_host_seen{ $u->{host} }++;
		my $pa = $self->_provider_abuse_for_host($u->{host});
		if ($pa && $pa->{form}) {
			$add->(
				role        => "URL host: $u->{host}",
				form        => $pa->{form},
				form_domain => $u->{host},
				note        => $pa->{note} // '',
				form_paste  => $pa->{form_paste}  // '',
				form_upload => $pa->{form_upload} // '',
				via         => 'provider-table',
			);
		}
	}

	# Route 3 -- Contact domains (web host + registrar)
	for my $d ($self->mailto_domains()) {
		my $dom = $d->{domain};
		my $pa  = $self->_provider_abuse_for_host($dom);
		if ($pa && $pa->{form}) {
			$add->(
				role        => "Web host of $dom",
				form        => $pa->{form},
				form_domain => $dom,
				note        => $pa->{note} // '',
				form_paste  => $pa->{form_paste}  // '',
				form_upload => $pa->{form_upload} // '',
				via         => 'provider-table',
			);
		}

		# Registrar identified via WHOIS -- check for form-only registrar
		if ($d->{registrar_abuse} && $d->{registrar_abuse} =~ /\@([\w.-]+)/) {
			my $reg_domain = lc $1;
			my $rpa = $self->_provider_abuse_for_host($reg_domain);
			if ($rpa && $rpa->{form}) {
				$add->(
					role        => "Domain registrar for $dom (web form only)",
					form        => $rpa->{form},
					form_domain => $dom,
					note        => $rpa->{note} // '',
					form_paste  => $rpa->{form_paste}  // '',
					form_upload => $rpa->{form_upload} // '',
					via         => 'provider-table',
				);
			}
		}
	}

	# Route 4 -- Account provider headers
	for my $hname (qw(from reply-to return-path sender)) {
		my $val = $self->_header_value($hname) // next;
		my $addr_spec = ($val =~ /<([^>]*)>\s*$/) ? $1 : $val;
		my ($addr_domain) = $addr_spec =~ /\@([\w.-]+)/;
		next unless $addr_domain;
		# Skip SRS forwarder rewrite addresses
		next if $addr_spec =~ /\+SRS[0-9]?=/i;
		my $pa = $self->_provider_abuse_for_host($addr_domain);
		if ($pa && $pa->{form}) {
			my $role_addr = $addr_spec =~ /@/ ? $addr_spec : $val;
			$role_addr =~ s/^\s+|\s+$//g;
			$add->(
				role        => "Account provider ($hname: $role_addr)",
				form        => $pa->{form},
				note        => $pa->{note} // '',
				form_paste  => $pa->{form_paste}  // '',
				form_upload => $pa->{form_upload} // '',
				via         => 'provider-table',
			);
		}
	}

	# Route 5 -- DKIM signer
	my $auth = $self->_parse_auth_results_cached();
	if ($auth->{dkim_domain}) {
		my $pa = $self->_provider_abuse_for_host($auth->{dkim_domain});
		if ($pa && $pa->{form}) {
			$add->(
				role        => "DKIM signer: $auth->{dkim_domain}",
				form        => $pa->{form},
				note        => $pa->{note} // '',
				form_paste  => $pa->{form_paste}  // '',
				form_upload => $pa->{form_upload} // '',
				via         => 'provider-table',
			);
		}
	}

	# Route 6 -- List-Unsubscribe ESP domains
	my $unsub = $self->_header_value('list-unsubscribe');
	if ($unsub) {
		my @unsub_domains;
		while ($unsub =~ m{https?://([^/:?\s>]+)}gi) { push @unsub_domains, lc $1 }
		while ($unsub =~ m{mailto:[^@\s>]+\@([\w.-]+)}gi) { push @unsub_domains, lc $1 }
		my %useen;
		for my $dom (grep { !$useen{$_}++ } @unsub_domains) {
			my $pa = $self->_provider_abuse_for_host($dom);
			if ($pa && $pa->{form}) {
				$add->(
					role        => "ESP / bulk sender (List-Unsubscribe: $dom)",
					form        => $pa->{form},
					note        => $pa->{note} // '',
					form_paste  => $pa->{form_paste}  // '',
					form_upload => $pa->{form_upload} // '',
					via         => 'provider-table',
				);
			}
		}
	}

	return @contacts;
}

# -----------------------------------------------------------------------
# Public: full analyst report
# -----------------------------------------------------------------------

=head2 report()

Builds the full report for a person to read: headers, risk, sender, mail
software, server references, web addresses, domains and where to complain.

=head3 Usage

    open(my $out, '>:raw', 'report.txt') or die "Cannot write report.txt: $!";
    print {$out} $analyser->report();
    close($out);

=head3 Arguments

None.  Call C<parse_email()> first.

=head3 Returns

A string that ends with a new line.  It is never empty.

=head3 Side Effects

Runs all the analysis that has not run yet.

=head3 Notes

Calling it twice gives the same text.  Use C<abuse_report_text()> for the
message that you send to other people.

=head3 API SPECIFICATION

=head4 Input

    # No arguments
    {}

=head4 Output

    { type => 'string', min => 1 }

=cut

sub report {
	my $self = $_[0];

	my @out;

	# Banner header
	push @out, '=' x 72;
	push @out, "  Email::Abuse::Investigator Report  (v$VERSION)";
	push @out, '=' x 72;
	push @out, '';

	# Envelope summary -- decode MIME encoded-words for readability
	for my $f (qw(from reply-to return-path subject date message-id)) {
		my $v = $self->_header_value($f);
		next unless defined $v;
		my $decoded = $self->_decode_mime_words($v);
		my $label   = ucfirst($f);
		push @out, sprintf('  %-14s : %s', $label,
			_sanitise_output($decoded ne $v ? "$decoded  [encoded: $v]" : $v));
	}
	push @out, '';

	# Risk assessment section
	my $risk = $self->risk_assessment();
	push @out, "[ RISK ASSESSMENT: $risk->{level} (score: $risk->{score}) ]";
	if (@{ $risk->{flags} }) {
		for my $f (@{ $risk->{flags} }) {
			push @out, "  [$f->{severity}] " . _sanitise_output($f->{detail});
		}
	} else {
		push @out, '  (no specific red flags detected)';
	}
	push @out, '';

	# Originating host section
	push @out, '[ ORIGINATING HOST ]';
	if(my $orig = $self->originating_ip()) {
		push @out, '  IP           : ' . _sanitise_output($orig->{ip});
		push @out, '  Reverse DNS  : ' . _sanitise_output($orig->{rdns})    if $orig->{rdns};
		push @out, '  Country      : ' . _sanitise_output($orig->{country}) if $orig->{country};
		push @out, '  Organisation : ' . _sanitise_output($orig->{org})     if $orig->{org};
		push @out, '  Abuse addr   : ' . _sanitise_output($orig->{abuse})   if $orig->{abuse};
		push @out, "  Confidence   : $orig->{confidence}";
		push @out, '  Note         : ' . _sanitise_output($orig->{note})    if $orig->{note};
	} else {
		push @out, '  (could not determine originating IP)';
	}
	push @out, '';

	# Sending software section (omitted if none found)
	my @sw = $self->sending_software();
	if (@sw) {
		push @out, '[ SENDING SOFTWARE / INFRASTRUCTURE CLUES ]';
		for my $s (@sw) {
			push @out, sprintf('  %-14s : %s', $s->{header}, _sanitise_output($s->{value}));
			push @out, "  Note           : $s->{note}";
			push @out, '';
		}
	}

	# Received chain tracking IDs (only hops with id or for are shown)
	my @trail = grep { defined $_->{id} || defined $_->{for} }
	            $self->received_trail();
	if (@trail) {
		push @out, '[ RECEIVED CHAIN TRACKING IDs ]';
		push @out, '  (Supply these to the relevant ISP abuse team to trace the session)';
		push @out, '';
		for my $hop (@trail) {
			# TODO: Data Flow Anomaly - D~: the '(unknown)' default is never used, because _sanitise_output() never returns undef
			push @out, '  IP           : ' . (_sanitise_output($hop->{ip}) // '(unknown)');
			push @out, '  Envelope for : ' . _sanitise_output($hop->{for}) if $hop->{for};
			push @out, '  Server ID    : ' . _sanitise_output($hop->{id})  if $hop->{id};
			push @out, '';
		}
	}

	# Embedded URLs section -- grouped by hostname
	push @out, '[ EMBEDDED HTTP/HTTPS URLs ]';
	my @urls = $self->embedded_urls();
	if (@urls) {
		my (%host_order, %host_meta, %host_paths);
		my $seq = 0;
		for my $u (@urls) {
			my $h = $u->{host};
			unless (exists $host_order{$h}) {
				$host_order{$h} = $seq++;
				$host_meta{$h}  = {
					ip      => $u->{ip},
					org     => $u->{org},
					abuse   => $u->{abuse},
					country => $u->{country},
				};
			}
			push @{ $host_paths{$h} }, $u->{url};
		}

		# Output each host group in first-seen order
		for my $h (sort { $host_order{$a} <=> $host_order{$b} } keys %host_order) {
			my $m    = $host_meta{$h};
			my $bare = lc $h; $bare =~ s/^www\.//;
			push @out, '  Host         : ' . _sanitise_output($h) .
			           (($URL_SHORTENERS{$bare} || $self->{url_shorteners}->{$bare})
			            ? '  *** URL SHORTENER -- real destination hidden ***' : '');
			push @out, '  IP           : ' . _sanitise_output($m->{ip})      if $m->{ip};
			push @out, '  Country      : ' . _sanitise_output($m->{country}) if $m->{country};
			push @out, '  Organisation : ' . _sanitise_output($m->{org})     if $m->{org};
			push @out, '  Abuse addr   : ' . _sanitise_output($m->{abuse})   if $m->{abuse};
			my @paths = @{ $host_paths{$h} };
			if (@paths == 1) {
				push @out, '  URL          : ' . _sanitise_output($paths[0]);
			} else {
				push @out, '  URLs (' . scalar(@paths) . ')     :';
				push @out, '    ' . _sanitise_output($_) for @paths;
			}
			push @out, '';
		}
	} else {
		push @out, '  (none found)';
		push @out, '';
	}

	# Contact / reply-to domains section
	push @out, '[ CONTACT / REPLY-TO DOMAINS ]';
	my @mdoms = $self->mailto_domains();
	if (@mdoms) {
		for my $d (@mdoms) {
			push @out, '  Domain       : ' . _sanitise_output($d->{domain});
			push @out, '  Found in     : ' . _sanitise_output($d->{source});
			if ($d->{recently_registered}) {
				push @out, '  *** WARNING: RECENTLY REGISTERED - possible phishing domain ***';
			}
			push @out, '  Registered   : ' . $d->{registered}       if $d->{registered};
			push @out, '  Expires      : ' . $d->{expires}           if $d->{expires};
			push @out, '  Registrar    : ' . _sanitise_output($d->{registrar})       if $d->{registrar};
			push @out, '  Reg. abuse   : ' . _sanitise_output($d->{registrar_abuse}) if $d->{registrar_abuse};
			if ($d->{web_ip}) {
				push @out, '  Web host IP  : ' . _sanitise_output($d->{web_ip});
				push @out, '  Web host org : ' . _sanitise_output($d->{web_org})   if $d->{web_org};
				push @out, '  Web abuse    : ' . _sanitise_output($d->{web_abuse}) if $d->{web_abuse};
			} else {
				push @out, '  Web host     : (no A record / unreachable)';
			}
			if ($d->{mx_host}) {
				push @out, '  MX host      : ' . _sanitise_output($d->{mx_host});
				push @out, '  MX IP        : ' . _sanitise_output($d->{mx_ip})    if $d->{mx_ip};
				push @out, '  MX org       : ' . _sanitise_output($d->{mx_org})   if $d->{mx_org};
				push @out, '  MX abuse     : ' . _sanitise_output($d->{mx_abuse}) if $d->{mx_abuse};
			} else {
				push @out, '  MX host      : (none found)';
			}
			if ($d->{ns_host}) {
				push @out, '  NS host      : ' . _sanitise_output($d->{ns_host});
				push @out, '  NS IP        : ' . _sanitise_output($d->{ns_ip})    if $d->{ns_ip};
				push @out, '  NS org       : ' . _sanitise_output($d->{ns_org})   if $d->{ns_org};
				push @out, '  NS abuse     : ' . _sanitise_output($d->{ns_abuse}) if $d->{ns_abuse};
			}
			push @out, '';
		}
	} else {
		push @out, '  (none found)';
		push @out, '';
	}

	# Abuse contacts summary
	push @out, '[ WHERE TO SEND ABUSE REPORTS ]';
	my @contacts = $self->abuse_contacts();
	if (@contacts) {
		for my $c (@contacts) {
			push @out, '  Role         : ' . _sanitise_output($c->{role});
			push @out, '  Send to      : ' . _sanitise_output($c->{address});
			push @out, '  Note         : ' . _sanitise_output($c->{note}) if $c->{note};
			push @out, "  Discovered   : $c->{via}";
			push @out, '';
		}
	} else {
		push @out, '  (no abuse contacts could be determined)';
		push @out, '';
	}

	# Web-form contacts (providers that require manual form submission)
	my @form_cs = $self->form_contacts();
	if (@form_cs) {
		push @out, '[ WHERE TO FILE WEB-FORM REPORTS ]';
		push @out, '  The following parties require manual submission via a web form.';
		push @out, '  Open each URL in a browser, then follow the instructions below it.';
		push @out, '';
		for my $c (@form_cs) {
			push @out, '  Role         : ' . _sanitise_output($c->{role});
			push @out, '  Form URL     : ' . _sanitise_output($c->{form});
			push @out, '  Domain/URL   : ' . _sanitise_output($c->{form_domain}) if $c->{form_domain};
			push @out, '  Note         : ' . _sanitise_output($c->{note})        if $c->{note};
			if ($c->{form_paste}) {
				# Word-wrap the paste hint at ROLE_WRAP_LEN characters
				my $hint  = $c->{form_paste};
				my @words = split /\s+/, $hint;
				my (@lines, $line);
				for my $w (@words) {
					if (defined $line && length("$line $w") > $ROLE_WRAP_LEN) {
						push @lines, $line;
						$line = $w;
					} else {
						$line = defined $line ? "$line $w" : $w;
					}
				}
				push @lines, $line if defined $line;
				push @out, '  Paste        : ' . shift @lines if @lines;
				push @out, '                 ' . $_ for @lines;
			}
			push @out, '  Upload       : ' . _sanitise_output($c->{form_upload}) if $c->{form_upload};
			push @out, '';
		}
	}

	push @out, '=' x 72;
	return join("\n", @out) . "\n";
}

# -----------------------------------------------------------------------
# Private: output sanitisation
# -----------------------------------------------------------------------

# _sanitise_output( $str ) -> $str
#
# Purpose:
#   Strip control characters that could affect terminal rendering or HTML
#   injection from any string that will appear in a report or abuse email.
#   Preserves printable ASCII, high-bytes (for UTF-8 content), tabs, and
#   line endings.
#
# Entry criteria:
#   $str -- a defined or undef scalar.
#
# Exit status:
#   Returns the sanitised string, or the empty string if $str is undef.
#
# Notes:
#   Only strips C0 control characters below 0x20 (except \t) and the DEL
#   character (0x7F).  High bytes (0x80-0xFF) are preserved because they
#   form valid UTF-8 multi-byte sequences in headers and body text.

sub _sanitise_output :Private {
	my $str = $_[0];
	return '' unless defined $str;
	# Remove C0 controls (except tab) and DEL
	$str =~ s/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]//g;
	return $str;
}

# -----------------------------------------------------------------------
# Private: message parsing
# -----------------------------------------------------------------------

# _split_message( $text )
#
# Purpose:
#   Split a raw RFC 2822 email into headers and body, parse all headers,
#   decode the body (including multipart), extract sending-software
#   fingerprints, and populate per-hop tracking data.
#
# Entry criteria:
#   $text -- defined scalar, already dereferenced by parse_email().
#   $self->{_sending_sw} and $self->{_rcvd_tracking} reset to [] by caller.
#
# Exit status:
#   Returns undef silently if the header block is empty/whitespace-only.
#   Otherwise all results are communicated via side effects on $self.
#
# Side effects:
#   Populates _headers, _received, _body_plain, _body_html, _sending_sw,
#   and _rcvd_tracking.
#
# Notes:
#   Delegates to _decode_multipart() for multipart/* content types.
#   Lines not matching the header pattern are silently discarded.
#   Boundary extraction uses a simple regex; missing boundary causes the
#   body to be skipped silently.

sub _split_message :Private {
	my ($self, $text) = @_;

	# Split at the first blank line (RFC 2822 header/body separator)
	my ($header_block, $body_raw) = split /\r?\n\r?\n/, $text, 2;

	return unless defined $header_block && $header_block =~ /\S/;
	$body_raw //= '';

	# Unfold RFC 2822 continuation lines (s2.2.3)
	$header_block =~ s/\r?\n([ \t]+)/ $1/g;

	# Parse each header line into a { name, value } pair
	my @headers;
	for my $line (split /\r?\n/, $header_block) {
		if ($line =~ /^([\w-]+)\s*:\s*(.*)/) {
			push @headers, { name => lc($1), value => $2 };
		}
	}
	$self->{_headers}  = \@headers;

	# Collect all Received: header values (most-recent first, as in message)
	$self->{_received} = [
		map  { $_->{value} }
		grep { $_->{name} eq 'received' } @headers
	];

	# Determine content type and transfer encoding from top-level headers
	my ($ct_h)  = grep { $_->{name} eq 'content-type' }              @headers;
	my ($cte_h) = grep { $_->{name} eq 'content-transfer-encoding' } @headers;
	my $ct  = defined $ct_h  ? $ct_h->{value}  : '';
	my $cte = defined $cte_h ? $cte_h->{value} : '';

	# Decode multipart or single-part body as appropriate
	if ($ct =~ /multipart/i) {
		my ($boundary) = $ct =~ /boundary="?([^";]+)"?/i;
		# Pass depth=0 to enforce the MAX_MULTIPART_DEPTH recursion guard
		$self->_decode_multipart($body_raw, $boundary, 0) if $boundary;
	} else {
		my $decoded = $self->_decode_body($body_raw, $cte);
		if ($ct =~ /html/i) { $self->{_body_html}  = $decoded }
		else                 { $self->{_body_plain} = $decoded }
	}

	$self->_debug(sprintf 'Parsed %d headers, %d Received lines',
		scalar @headers, scalar @{ $self->{_received} });

	# --- Sending software fingerprints ---
	# These headers identify the mailer or shared-hosting script that sent
	# the message; invaluable for shared-hosting abuse reports.
	my %sw_notes = (
		'x-php-originating-script' => 'PHP script on shared hosting -- report to hosting abuse team',
		'x-source'                 => 'Source file on shared hosting -- report to hosting abuse team',
		'x-source-host'            => 'Sending hostname injected by shared hosting provider',
		'x-source-args'            => 'Command-line args injected by shared hosting provider',
		'x-mailer'                 => 'Email client or bulk-mailer identifier',
		'user-agent'               => 'Email client identifier',
	);
	for my $sw_hdr (sort keys %sw_notes) {
		my ($h) = grep { $_->{name} eq $sw_hdr } @headers;
		next unless $h;
		push @{ $self->{_sending_sw} }, {
			header => $sw_hdr,
			value  => $h->{value},
			note   => $sw_notes{$sw_hdr},
		};
	}

	# --- Per-hop tracking IDs from Received: chain ---
	# Walk oldest-first (reverse) so _rcvd_tracking is oldest-first
	for my $rcvd (reverse @{ $self->{_received} }) {
		my $ip = $self->_extract_ip_from_received($rcvd);
		my ($for_addr) = $rcvd =~ /\bfor\s+<?([^\s>]+\@[\w.-]+\.[\w]+)>?/i;
		my ($srv_id)   = $rcvd =~ /\bid\s+([\w.-]+)/i;
		# Skip hops with no actionable tracking data
		next unless defined $ip || defined $for_addr || defined $srv_id;
		push @{ $self->{_rcvd_tracking} }, {
			received => $rcvd,
			ip       => $ip,
			for      => $for_addr,
			id       => $srv_id,
		};
	}
}

# _decode_multipart( $body, $boundary, $depth )
#
# Purpose:
#   Recursively split a MIME multipart body on its boundary and decode each
#   text/plain and text/html part.  Nested multipart/* containers are
#   recursed into up to MAX_MULTIPART_DEPTH levels deep.
#
# Entry criteria:
#   $body     -- the raw body text of the multipart container.
#   $boundary -- the boundary string from the Content-Type header.
#   $depth    -- current recursion depth (starts at 0 from _split_message).
#
# Exit status:
#   Returns undef if $depth >= MAX_MULTIPART_DEPTH (recursion guard).
#   Otherwise all results via side effects.
#
# Side effects:
#   Appends decoded text to $self->{_body_plain} and $self->{_body_html}.
#
# Notes:
#   Whitespace-only MIME segments between boundaries are silently skipped.
#   Decoding errors are silenced; raw bytes are used as fallback.

sub _decode_multipart :Private {
	my ($self, $body, $boundary, $depth) = @_;
	$depth //= 0;

	# Enforce the recursion depth limit to prevent stack exhaustion on
	# pathological crafted messages with deeply nested multipart structures.
	if ($depth >= $MAX_MULTIPART_DEPTH) {
		Carp::carp 'Email::Abuse::Investigator: multipart nesting depth limit',
			"($MAX_MULTIPART_DEPTH) exceeded; stopping recursion";
		return;
	}

	# Split on the boundary marker; the (?:--)? suffix handles closing boundary
	my @parts = split /--\Q$boundary\E(?:--)?/, $body;

	for my $part (@parts) {
		# Skip whitespace-only segments between boundaries
		next unless $part =~ /\S/;

		$part =~ s/^\r?\n//;

		# Each MIME part has its own headers separated from body by a blank line
		my ($phdr_block, $pbody) = split /\r?\n\r?\n/, $part, 2;
		next unless defined $pbody;

		# Unfold continuation header lines within this part
		$phdr_block =~ s/\r?\n([ \t]+)/ $1/g;

		# Parse this part's headers into a simple hash
		my %phdr;
		for my $line (split /\r?\n/, $phdr_block) {
			$phdr{ lc($1) } = $2 if $line =~ /^([\w-]+)\s*:\s*(.*)/;
		}

		my $pct  = $phdr{'content-type'}              // '';
		my $pcte = $phdr{'content-transfer-encoding'} // '';

		# Nested multipart/* must be recursed into; without this URLs in
		# multipart/alternative inside multipart/mixed would be missed.
		if ($pct =~ /multipart/i) {
			my ($inner_boundary) = $pct =~ /boundary\s*=\s*"?([^";]+)"?/i;
			if ($inner_boundary) {
				$inner_boundary =~ s/\s+$//;
				# Increment depth counter for the recursion guard
				$self->_decode_multipart($pbody, $inner_boundary, $depth + 1);
			}
			next;
		}

		# Decode transfer encoding and accumulate by content type
		my $decoded = $self->_decode_body($pbody, $pcte);
		if    ($pct =~ /text\/html/i)    { $self->{_body_html}  .= $decoded }
		elsif ($pct =~ /text/i || !$pct) { $self->{_body_plain} .= $decoded }
	}
}

# _decode_body( $body, $cte ) -> string
#
# Purpose:
#   Decode a MIME body part according to its Content-Transfer-Encoding.
#
# Entry criteria:
#   $body -- raw body string (may be undef).
#   $cte  -- Content-Transfer-Encoding value string (may be undef).
#
# Exit status:
#   Returns the decoded string, or the original string if the encoding is
#   7bit/8bit/binary or unrecognised.
#
# Notes:
#   decode_qp and decode_base64 are imported from MIME:: modules; errors
#   from malformed content are silenced by the eval wrappers they provide.

sub _decode_body :Private {
	my ($self, $body, $cte) = @_;
	$cte //= '';
	return decode_qp($body)     if $cte =~ /quoted-printable/i;
	return decode_base64($body) if $cte =~ /base64/i;
	return $body // '';
}

# -----------------------------------------------------------------------
# Private: Received-chain -> originating IP
# -----------------------------------------------------------------------

# _find_origin()
#
# Purpose:
#   Walk the Received: chain (oldest-first) to find the first external IP,
#   or fall back to X-Originating-IP.  Enrich with rDNS and WHOIS.
#
# Entry criteria:
#   $self->{_received} populated by _split_message().
#   $self->{trusted_relays} set by new().
#
# Exit status:
#   Returns { ip, rdns, org, abuse, country, confidence, note } on success.
#   Returns undef if no usable IP can be identified.
#
# Side effects:
#   Network I/O via _enrich_ip(): one PTR lookup, one RDAP/WHOIS query.
#   Results are also stored in the CHI cross-message cache if available.
#
# Notes:
#   confidence 'high' = 2+ distinct external IPs;
#   'medium' = exactly one external IP;
#   'low' = taken from X-Originating-IP.

sub _find_origin :Private {
	my $self = $_[0];

	my @candidates;

	# Walk oldest-first (reverse) to collect external IPs
	for my $hdr (reverse @{ $self->{_received} }) {
		my $ip = $self->_extract_ip_from_received($hdr) // next;
		next if $self->_is_private($ip);
		next if $self->_is_trusted($ip);
		push @candidates, $ip;
	}

	# Fall back to X-Originating-IP if no external IPs in Received: chain
	unless (@candidates) {
		my $xoip = $self->_header_value('x-originating-ip');
		if ($xoip) {
			$xoip =~ s/[\[\]\s]//g;
			return $self->_enrich_ip($xoip, 'low',
				'Taken from X-Originating-IP (webmail, unverified)')
				unless $self->_is_private($xoip);
		}
		return;
	}

	# Report the oldest (first) external IP; confidence depends on count
	return $self->_enrich_ip(
		$candidates[0],
		@candidates > 1 ? 'high' : 'medium',
		'First external hop in Received: chain',
	);
}

# _extract_ip_from_received( $hdr ) -> ipv4_or_ipv6_string | undef
#
# Purpose:
#   Extract the most-significant IP address from a raw Received: header
#   value, trying patterns in priority order.  Supports both IPv4 dotted-
#   quad and IPv6 bracket notation.
#
# Entry criteria:
#   $hdr -- a defined Received: header value string.
#
# Exit status:
#   Returns the IP string on success, undef if no IP can be extracted.
#
# Notes:
#   IPv4 addresses are validated (all octets <= 255).
#   IPv6 addresses are returned as-is if they contain colons.

sub _extract_ip_from_received :Private {
	my ($self, $hdr) = @_;
	for my $re (@RECEIVED_IP_RE) {
		if ($hdr =~ $re) {
			my $ip = $1;

			# Accept IPv6 addresses (contain colons) without further validation
			return $ip if $ip =~ /:/;

			# Validate IPv4 format and octet range
			next unless $ip =~ /^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$/;
			next if grep { $_ > 255 } split /\./, $ip;
			return $ip;
		}
	}
	return;
}

# _is_private( $ip ) -> bool
#
# Purpose:
#   Test whether an IP address falls in any private, reserved, or special-
#   use range (IPv4 or IPv6) that should never be reported as a spam origin.
#
# Entry criteria:
#   $ip -- a scalar IP string (IPv4 or IPv6); may be undef.
#
# Exit status:
#   Returns 1 (true) if the IP is private/reserved, 0 (false) otherwise.
#   Returns 1 for undef or empty strings.
#
# Notes:
#   Uses the module-level @PRIVATE_RANGES array of pre-compiled regexes.
#   Covers all ranges listed in RFC 1122, 1918, 5737, 6598, and RFC 4193.

sub _is_private :Private {
	my ($self, $ip) = @_;
	return 1 if !defined($ip) || $ip eq '';
	for my $re (@PRIVATE_RANGES) { return 1 if $ip =~ $re }
	return 0;
}

# _is_trusted( $ip ) -> bool
#
# Purpose:
#   Test whether an IP address matches any entry in the caller-supplied
#   trusted_relays list (exact IP or CIDR block).
#
# Entry criteria:
#   $ip -- a defined IPv4 address string.
#   $self->{trusted_relays} -- arrayref of exact IPs or CIDR strings.
#
# Exit status:
#   Returns 1 (true) if the IP matches any trusted relay, 0 otherwise.

sub _is_trusted :Private {
	my ($self, $ip) = @_;
	for my $cidr (@{ $self->{trusted_relays} }) {
		return 1 if $self->_ip_in_cidr($ip, $cidr);
	}
	return 0;
}

# -----------------------------------------------------------------------
# Private: HTTP/HTTPS URL extraction and resolution
# -----------------------------------------------------------------------

# _extract_and_resolve_urls() -> arrayref of url hashrefs
#
# Purpose:
#   Extract all HTTP/HTTPS URLs from the decoded body, resolve each unique
#   hostname to an IP, and enrich with WHOIS/RDAP data.  Optionally uses
#   AnyEvent::DNS to parallelise the DNS resolution step.
#
# Entry criteria:
#   $self->{_body_plain} and $self->{_body_html} populated by _split_message().
#
# Exit status:
#   Returns an arrayref of url hashrefs (possibly empty).
#
# Side effects:
#   Network I/O per unique hostname: one A/AAAA lookup, one RDAP/WHOIS.
#   Results stored in the CHI cross-message cache if available.

sub _extract_and_resolve_urls :Private {
	my $self = $_[0];
	my (%url_seen, %host_cache);
	my @results;
	my $combined = $self->{_body_plain} . "\n" . $self->{_body_html};

	# Collect unique URLs from body
	my @urls = grep { !$url_seen{$_}++ } $self->_extract_http_urls($combined);

	# For URL-shortener and redirect-cloaker hosts, follow the redirect chain to
	# discover the real destination (e.g. GCS bucket → phishing landing page).
	# Done before DNS resolution so that destination hostnames can be parallelised.
	# _follow_redirect_chain() is a :Protected seam that handles LWP availability
	# internally — do not guard this block with $HAS_LWP so the seam can be
	# stubbed unconditionally in tests regardless of whether LWP is installed.
	for my $url (@urls) {
		my ($host) = $url =~ m{https?://([^/:?\s#]+)}i;
		next unless $host;
		my $bare = lc $host;
		$bare =~ s/^www\.//;
		next unless $URL_SHORTENERS{$bare}
		         || ($self->{url_shorteners} && $self->{url_shorteners}{$bare})
		         || $self->_is_redirect_cloaker($bare);
		my $dest = $self->_follow_redirect_chain($url);
		next unless defined $dest && !$url_seen{$dest}++;
		push @urls, $dest;
	}

	# Extract unique hostnames for parallel DNS resolution (including redirect destinations)
	my %hostname_needed;
	for my $url (@urls) {
		my ($host) = $url =~ m{https?://([^/:?\s#]+)}i;
		$hostname_needed{$host}++ if $host;
	}

	# Parallelise DNS lookups if AnyEvent::DNS is available
	if ($HAS_ANYEVENT_DNS && scalar(keys %hostname_needed) > 1) {
		$self->_parallel_resolve_hosts(\%hostname_needed, \%host_cache);
	}

	# Process each URL: resolve hostname and WHOIS-enrich
	for my $url (@urls) {
		my ($host) = $url =~ m{https?://([^/:?\s#]+)}i;
		next unless $host;

		# Resolve and WHOIS once per unique hostname, then cache the result
		unless (exists $host_cache{$host}) {
			# Check the cross-message CHI cache first
			my $cached = $_cache ? $_cache->get("url:$host") : undef;
			if ($cached) {
				$host_cache{$host} = $cached;
			} else {
				my $ip    = $self->_resolve_host($host) // '(unresolved)';
				my $whois = $ip ne '(unresolved)'
				          ? $self->_whois_ip($ip)
				          : {};

				# Fall back to domain WHOIS if IP lookup returned nothing
				if (!$whois->{abuse}) {
					my $reg = _registrable($host) // $host;
					my $dw  = $self->_parse_domain_whois_abuse($reg);
					# TODO: Data Flow Anomaly - DD: org and country from the IP lookup are overwritten before they are read
					$whois  = $dw if $dw->{abuse};
				}

				my $entry = {
					ip      => $ip,
					org     => $whois->{org}     // '(unknown)',
					abuse   => $whois->{abuse}   // '(unknown)',
					country => $whois->{country} // undef,
				};
				$host_cache{$host} = $entry;

				# Store in cross-message cache for reuse across messages
				$_cache->set("url:$host", $entry) if $_cache;
			}
		}

		push @results, { url => $url, host => $host, %{ $host_cache{$host} } };
	}
	return \@results;
}

# _is_redirect_cloaker( $bare_host ) -> bool
#
# Purpose:
#   Return true if $bare_host is a known cloud-storage or CDN host that is
#   commonly abused to serve client-side redirect pages hiding the real
#   phishing destination.  Checks the exact-match %REDIRECT_HOSTS table and
#   the suffix patterns in @REDIRECT_HOST_SUFFIXES.
#
# Entry criteria:
#   $bare_host -- lowercase hostname with any leading "www." already stripped.
#
# Exit status:
#   Returns 1 (true) or empty string (false).

sub _is_redirect_cloaker :Private {
	my (undef, $host) = @_;
	return 1 if $REDIRECT_HOSTS{$host};
	for my $suffix (@REDIRECT_HOST_SUFFIXES) {
		return 1 if length($host) > length($suffix)
		         && substr($host, -length($suffix)) eq $suffix;
	}
	return '';
}

# _follow_redirect_chain( $url ) -> $final_url | undef
#
# Purpose:
#   Follow up to $REDIRECT_MAX_HOPS HTTP hops for a given URL and return the
#   final destination.  Detects HTTP 3xx Location: redirects, HTML
#   <meta http-equiv="refresh" content="...url=..."> tags, and
#   window.location.replace() / window.location.href JavaScript patterns.
#   Used to expose the real phishing landing page hidden behind a cloud
#   object-store redirect page (e.g. a GCS bucket containing only a
#   meta-refresh pointing to the attacker-controlled domain).
#
# Entry criteria:
#   $url  -- an https?:// URL string whose host has already been identified
#             as a URL shortener or redirect cloaker.
#   LWP::UserAgent must be installed ($HAS_LWP must be true).
#
# Exit status:
#   Returns the first URL that differs from the input after following the
#   chain, or undef if no redirect was found or LWP is unavailable.
#   Never returns the input $url unchanged.
#
# Side effects:
#   Up to $REDIRECT_MAX_HOPS HTTP GET requests.
#   Successful result cached in the cross-message CHI cache keyed
#   "redirect:<url>" to avoid re-fetching across messages.

sub _follow_redirect_chain :Protected {
	my ($self, $url) = @_;
	return unless $HAS_LWP;

	# Serve from cache when available
	if ($_cache) {
		my $cached = $_cache->get("redirect:$url");
		return $cached if defined $cached;
	}

	# Dedicated no-follow UA so we can inspect each redirect hop manually.
	# Stored separately from the RDAP UA ($self->{ua}) which needs auto-follow.
	unless (defined $self->{_ua_nofollow}) {
		my $ua = LWP::UserAgent->new(
			timeout      => $self->{timeout},
			agent        => "Email-Abuse-Investigator/$VERSION",
			max_redirect => 0,
		);
		if ($HAS_CONN_CACHE) {
			my $cc = LWP::ConnCache->new();
			$cc->total_capacity(4);
			$ua->conn_cache($cc);
		}
		$ua->env_proxy(1);
		$self->{_ua_nofollow} = $ua;
	}
	my $ua = $self->{_ua_nofollow};

	my $current = $url;
	my $final;
	for my $hop (1 .. $REDIRECT_MAX_HOPS) {
		my $res = eval { $ua->get($current) };
		last unless $res;

		if ($res->is_redirect()) {
			# HTTP 3xx: extract Location header
			my $loc = $res->header('Location');
			last unless defined $loc;

			# Resolve relative Location URLs against the current base
			if ($loc !~ m{^https?://}i) {
				require URI;
				$loc = URI->new_abs($loc, $current)->as_string();
			}
			$final   = $loc;
			$current = $loc;
		} elsif ($res->is_success()) {
			# 2xx: inspect body for client-side redirect patterns
			my $body = $res->decoded_content() // '';
			my $dest;

			# <meta http-equiv="refresh" content="N; url=https://...">
			if ($body =~ m{<meta[^>]+http-equiv\s*=\s*["']?refresh["']?[^>]+
			                content\s*=\s*["'][^"']*url\s*=\s*(https?://[^"'\s>]+)}xi) {
				$dest = $1;
			}
			# window.location.replace("...") or window.location.href = "..."
			elsif ($body =~ m{window\.location(?:\.replace\s*\(\s*|\.href\s*=\s*)
			                   ["'](https?://[^"']+)["']}xi) {
				$dest = $1;
			}

			last unless defined $dest;
			$final   = $dest;
			$current = $dest;
		} else {
			last;
		}
	}

	# Cache for reuse across messages in this session
	$_cache->set("redirect:$url", $final) if $_cache && defined $final;

	return $final;
}

# _parallel_resolve_hosts( \%hostnames, \%cache )
#
# Purpose:
#   Resolve multiple hostnames to IPs in parallel using AnyEvent::DNS.
#   Populates the cache with resolved IPs so the sequential loop in
#   _extract_and_resolve_urls() can skip the DNS step for pre-resolved hosts.
#
# Entry criteria:
#   $hostnames_ref -- hashref keyed by hostname (values ignored).
#   $cache_ref     -- hashref to populate with { ip => '...' } results.
#   AnyEvent::DNS must be installed ($HAS_ANYEVENT_DNS is true).
#
# Exit status:
#   Returns undef; all results written to %$cache_ref via side effects.
#
# Notes:
#   Errors (NXDOMAIN, timeout) are silently swallowed; the sequential
#   resolution loop will return '(unresolved)' for those hosts.

sub _parallel_resolve_hosts :Private {
	my ($self, $hostnames_ref, $cache_ref) = @_;
	# Guard both conditions together: an empty hash must never reach condvar
	# creation because $cv->recv would block forever with $pending == 0.
	return unless $HAS_ANYEVENT_DNS && %$hostnames_ref;

	# Build an AnyEvent condvar to wait for all lookups to complete
	my $cv      = AnyEvent->condvar;
	my $pending = scalar keys %$hostnames_ref;

	# AnyEvent::DNS::resolve is a method, not a standalone function.
	# Use the global resolver singleton; passing a bare string as the
	# first arg would make Perl treat the hostname as the invocant.
	my $resolver = AnyEvent::DNS::resolver();

	for my $host (keys %$hostnames_ref) {
		# Fire an async A query for each hostname
		$resolver->resolve(
			$host, 'a',
			sub {
				my @answers = @_;
				if (@answers) {
					# Cache the first A record result
					# TODO: Data Flow Anomaly - ~U: this partial entry is later used as complete, so org, abuse and country are never defined
					$cache_ref->{$host} = { ip => $answers[0][4] };
				}
				# Decrement the pending counter; signal when all done
				$cv->send if --$pending <= 0;
			},
		);
	}

	# Block until all DNS queries complete (subject to AnyEvent's own timeouts)
	$cv->recv;
}

# _extract_http_urls( $body ) -> list of url strings
#
# Purpose:
#   Extract all HTTP and HTTPS URLs from a body string, using both
#   structural HTML parsing (if HTML::LinkExtor is available) and a
#   plain-text regex pass.  Deduplicates and strips trailing punctuation.
#
# Entry criteria:
#   $body -- combined plain+HTML body string.
#
# Exit status:
#   Returns a list of URL strings (possibly empty), deduplicated.

sub _extract_http_urls :Private {
	my ($self, $body) = @_;
	my @urls;

	# Structural HTML link extraction (handles quoted attributes correctly)
	if ($HAS_HTML_LINKEXTOR) {
		my $p = HTML::LinkExtor->new(sub {
			my ($tag, %attrs) = @_;
			for my $attr (qw(href src action)) {
				my $val = $attrs{$attr} // '';
				if ($val =~ m{^https?://}i) {
					push @urls, $val;
				} elsif ($val =~ m{^//[\w.-]}) {
					# Protocol-relative -- assume https
					push @urls, 'https:' . $val;
				}
			}
		});
		$p->parse($body);
	}

	# Plain-text regex pass for bare URLs not in HTML attributes
	while ($body =~ m{(https?://[^\s<>"'\)\]]+)}gi) {
		push @urls, $1;
	}

	# Protocol-relative URLs not caught above
	while ($body =~ m{(?:^|[\s"'=])(//[\w.-][^\s<>"'\)\]]*)}gim) {
		push @urls, 'https:' . $1;
	}

	# Deduplicate and strip trailing punctuation
	my %seen;
	my @all = grep { !$seen{$_}++ } @urls;
	s/[.,;:!?\)>\]]+$// for @all;
	return @all;
}

# -----------------------------------------------------------------------
# Private: domain extraction and full analysis
# -----------------------------------------------------------------------

# _extract_and_analyse_domains() -> arrayref of domain hashrefs
#
# Purpose:
#   Collect all non-infrastructure contact domains from headers and body,
#   run the full domain intelligence pipeline on each, and return an arrayref
#   suitable for storage in $self->{_mailto_domains}.
#
# Entry criteria:
#   _split_message() must have been called.
#
# Exit status:
#   Always returns an arrayref; never undef.
#
# Side effects:
#   Network I/O per domain via _analyse_domain().
#   Results stored in $self->{_domain_info} and CHI cache.

sub _extract_and_analyse_domains :Private {
	my $self = $_[0];
	my (%seen, @domains_with_source);

	# Build a set of recipient domains to exclude (victims, not senders)
	my %recipient_domains;
	for my $hname (qw(to cc)) {
		my $val = $self->_header_value($hname) // next;
		for my $dom ($self->_domains_from_text($val)) {
			my $reg = _registrable($dom) // $dom;
			$recipient_domains{$dom}++;
			$recipient_domains{$reg}++;
		}
	}

	# Also exclude domains from Received: "for" envelope recipients
	for my $hop (@{ $self->{_rcvd_tracking} }) {
		next unless $hop->{for} && $hop->{for} =~ /\@([\w.-]+)/;
		my $dom = lc $1;
		my $reg = _registrable($dom) // $dom;
		$recipient_domains{$dom}++;
		$recipient_domains{$reg}++;
	}

	# Inner closure: record a domain if it passes all filters
	my $record = sub {
		my ($dom, $source) = @_;
		$dom = lc $dom;
		$dom =~ s/\.$//;
		next if $self->{trusted_domains}->{$dom};
		return if $TRUSTED_DOMAINS{$dom};
		return if $recipient_domains{$dom};
		return if $recipient_domains{ _registrable($dom) // $dom };
		# Discard non-routable hostnames (single-label, pseudo-TLDs, etc.)
		return unless $dom =~ /\.[a-zA-Z]{2,}$/;
		return if $dom =~ /\.(?:local|internal|lan|localdomain|arpa)$/i;
		return if $seen{$dom}++;
		push @domains_with_source, { domain => $dom, source => $source };
	};

	# Collect from standard sender/reply headers
	my %header_sources = (
		'from'        => 'From: header',
		'reply-to'    => 'Reply-To: header',
		'return-path' => 'Return-Path: header',
		'sender'      => 'Sender: header',
	);
	for my $hname (sort keys %header_sources) {
		my $val = $self->_header_value($hname) // next;
		$record->($_, $header_sources{$hname})
			for $self->_domains_from_text($val);
	}

	# Message-ID domain often reveals the real bulk-sending platform
	my $mid = $self->_header_value('message-id');
	if ($mid && $mid =~ /\@([\w.-]+)/) {
		my $mid_dom = lc $1;
		my $mid_reg = _registrable($mid_dom) // $mid_dom;
		$record->($mid_dom, 'Message-ID: header')
			unless $TRUSTED_DOMAINS{$mid_dom} || $TRUSTED_DOMAINS{$mid_reg} || $self->{trusted_domains}->{$mid_dom} || $self->{trusted_domains}->{$mid_reg};
	}

	# DKIM signing domain(s) -- the organisation that vouches for the message
	my $auth = $self->_parse_auth_results_cached();
	for my $dkim_d (@{ $auth->{dkim_domains} // [] }) {
		$record->($dkim_d, 'DKIM-Signature: d= (signing domain)');
	}

	# List-Unsubscribe identifies the ESP or bulk sender
	my $unsub = $self->_header_value('list-unsubscribe');
	if ($unsub) {
		while ($unsub =~ m{https?://([^/:?\s>]+)}gi) {
			$record->(lc $1, 'List-Unsubscribe: header');
		}
		while ($unsub =~ m{mailto:[^@\s>]+\@([\w.-]+)}gi) {
			$record->(lc $1, 'List-Unsubscribe: header');
		}
	}

	# Body email addresses (mailto: and bare user@domain forms)
	my $combined = $self->{_body_plain} . "\n" . $self->{_body_html};
	$record->($_, 'email address / mailto in body')
		for $self->_domains_from_text($combined);

	# Run the full intelligence pipeline on each collected domain
	my @results;
	for my $entry (@domains_with_source) {
		my $info = $self->_analyse_domain($entry->{domain});
		push @results, { %$entry, %$info };
	}
	return \@results;
}

# _domains_from_text( $text ) -> list of domain strings
#
# Purpose:
#   Extract unique domain names from mailto: links and bare user@domain
#   addresses in a block of text.
#
# Entry criteria:
#   $text -- a defined scalar of decoded body or header text.
#
# Exit status:
#   Returns a list of lower-cased domain strings (possibly empty).

sub _domains_from_text :Private {
	my ($self, $text) = @_;
	my (%seen, @out);

	# mailto: links (including HTML-entity-encoded @ signs from QP)
	while ($text =~ /mailto:(?:[^@\s<>"]+)@([\w.-]+)/gi) {
		my $dom = lc $1; $dom =~ s/\.$//;
		push @out, $dom unless $seen{$dom}++;
	}

	# Bare user@domain patterns
	while ($text =~ /\b[\w.+%-]+@([\w.-]+\.[a-zA-Z]{2,})\b/g) {
		my $dom = lc $1; $dom =~ s/\.$//;
		push @out, $dom unless $seen{$dom}++;
	}
	return @out;
}

# _analyse_domain( $domain ) -> hashref
#
# Purpose:
#   Run the complete intelligence pipeline for a single domain: A record
#   (web hosting), MX record (mail hosting), NS record (DNS hosting),
#   and WHOIS (registrar, creation/expiry dates, abuse contact).
#   Each IP is enriched via RDAP/WHOIS.  Results are cached per domain
#   in $self->{_domain_info} and in the CHI cross-message cache.
#
# Entry criteria:
#   $domain -- lower-cased, no trailing dot, not in TRUSTED_DOMAINS.
#   $self->{timeout} used for all network operations.
#
# Exit status:
#   Always returns a hashref reference; never undef; may be empty ({}).
#   Possible keys: web_ip, web_org, web_abuse, mx_host, mx_ip, mx_org,
#   mx_abuse, ns_host, ns_ip, ns_org, ns_abuse, registrar,
#   registrar_abuse, registered, expires, recently_registered, whois_raw.
#
# Side effects:
#   Network I/O; writes result to $self->{_domain_info}{$domain} and CHI.
#
# Notes:
#   MX/NS lookups require Net::DNS; absent without it.
#   recently_registered is set to 1 (not 0) when the threshold is met.
#   whois_raw is truncated to WHOIS_RAW_MAX bytes.

sub _analyse_domain :Private {
	my ($self, $domain) = @_;

	# Return the per-message cached result if already analysed
	return $self->{_domain_info}{$domain}
		if $self->{_domain_info}{$domain};

	# Check the cross-message CHI cache before hitting the network
	if ($_cache) {
		my $cached = $_cache->get("dom:$domain");
		if ($cached) {
			$self->{_domain_info}{$domain} = $cached;
			return $cached;
		}
	}

	$self->_debug("Analysing domain: $domain");
	my %info;

	# --- A record -> web hosting IP ---
	my $web_ip = $self->_resolve_host($domain);
	if ($web_ip) {
		$info{web_ip} = $web_ip;
		my $w = $self->_whois_ip($web_ip);
		$info{web_org}   = $w->{org}   if $w->{org};
		$info{web_abuse} = $w->{abuse} if $w->{abuse};
	}

	# MX and NS lookups require Net::DNS
	if ($HAS_NET_DNS) {
		my $res = Net::DNS::Resolver->new(
			tcp_timeout => $self->{timeout},
			udp_timeout => $self->{timeout},
		);

		# --- MX record -> mail hosting ---
		if(my $mxq = $res->search($domain, 'MX')) {
			my ($best) = sort { $a->preference <=> $b->preference }
			             grep { $_->type eq 'MX' } $mxq->answer;
			if ($best) {
				(my $mx_host = lc $best->exchange) =~ s/\.$//;
				$info{mx_host} = $mx_host;
				my $mx_ip = $self->_resolve_host($mx_host);
				if ($mx_ip) {
					$info{mx_ip} = $mx_ip;
					my $mw = $self->_whois_ip($mx_ip);
					$info{mx_org}   = $mw->{org}   if $mw->{org};
					$info{mx_abuse} = $mw->{abuse} if $mw->{abuse};
				}
			}
		}

		# --- NS record -> DNS hosting ---
		if(my $nsq = $res->search($domain, 'NS')) {
			# Sort alphabetically so DNS round-robin ordering never changes which
			# nameserver we record -- both runs of the same domain always agree.
			my ($first) = sort { $a->nsdname cmp $b->nsdname } grep { $_->type eq 'NS' } $nsq->answer;
			if ($first) {
				(my $ns_host = lc $first->nsdname) =~ s/\.$//;
				$info{ns_host} = $ns_host;
				my $ns_ip = $self->_resolve_host($ns_host);
				if ($ns_ip) {
					$info{ns_ip} = $ns_ip;
					my $nw = $self->_whois_ip($ns_ip);
					$info{ns_org}   = $nw->{org}   if $nw->{org};
					$info{ns_abuse} = $nw->{abuse} if $nw->{abuse};
				}
			}
		}
	}

	# --- Domain WHOIS -> registrar + dates ---
	if(my $domain_whois = $self->_domain_whois($domain)) {
		# Truncate raw WHOIS for storage but parse structured fields from full text
		$info{whois_raw} = substr($domain_whois, 0, $WHOIS_RAW_MAX);

		# Registrar name
		if ($domain_whois =~ /Registrar:\s*(.+)/i) {
			($info{registrar} = $1) =~ s/\s+$//;
		}

		# Registrar abuse contact email (try multiple field names)
		for my $pat (
			qr/Registrar Abuse Contact Email:\s*(\S+@\S+)/i,
			qr/Abuse Contact Email:\s*(\S+@\S+)/i,
			qr/abuse-contact:\s*(\S+@\S+)/i,
		) {
			if (!$info{registrar_abuse} && $domain_whois =~ $pat) {
				($info{registrar_abuse} = $1) =~ s/\s+$//;
			}
		}

		# Domain creation date (multiple registrar field name variations)
		for my $pat (
			qr/Creation Date:\s*(\S+)/i,
			qr/Created(?:\s+On)?:\s*(\S+)/i,
			qr/Registration Time:\s*(\S+)/i,
			qr/^registered:\s*(\S+)/im,
		) {
			if (!$info{registered} && $domain_whois =~ $pat) {
				($info{registered} = $1) =~ s/[TZ].*//;
			}
		}

		# Domain expiry date
		for my $pat (
			qr/Registry Expiry Date:\s*(\S+)/i,
			qr/Expir(?:y|ation)(?: Date)?:\s*(\S+)/i,
			qr/paid-till:\s*(\S+)/i,
		) {
			if (!$info{expires} && $domain_whois =~ $pat) {
				($info{expires} = $1) =~ s/[TZ].*//;
			}
		}

		# Flag recently-registered domains (< RECENT_REG_DAYS old)
		if ($info{registered}) {
			my $epoch = $self->_parse_date_to_epoch($info{registered});
			$info{recently_registered} = 1
				if $epoch && (time() - $epoch) < $RECENT_REG_DAYS * $SECS_PER_DAY;
		}
	}

	# Store in per-message and cross-message caches
	$self->{_domain_info}{$domain} = \%info;
	$_cache->set("dom:$domain", \%info) if $_cache;

	return \%info;
}

# -----------------------------------------------------------------------
# Private: DNS helpers
# -----------------------------------------------------------------------

# _resolve_host( $host ) -> ip_string | undef
#
# Purpose:
#   Resolve a hostname to an IPv4 (or IPv6) address.  Uses Net::DNS for
#   both A and AAAA queries when available; falls back to inet_aton for
#   pure IPv4 resolution.
#
# Entry criteria:
#   $host -- hostname string or already-numeric IP.
#
# Exit status:
#   Returns the first resolved IP string, or undef on failure.
#
# Notes:
#   When the input is already a dotted-quad IPv4 it is returned immediately.
#   AAAA records are tried if the A query fails and Net::DNS is available.

sub _resolve_host :Protected {
	my ($self, $host) = @_;
	return $host if $host =~ /^\d{1,3}(?:\.\d{1,3}){3}$/;

	# Check the CHI cache before hitting DNS
	if ($_cache) {
		my $cached_ip = $_cache->get("resolve:$host");
		return $cached_ip if defined $cached_ip;
	}

	my $ip;

	if ($HAS_NET_DNS) {
		my $res = Net::DNS::Resolver->new(
			tcp_timeout => $self->{timeout},
			udp_timeout => $self->{timeout},
		);

		# Try A record first, then AAAA for IPv6
		for my $type (qw(A AAAA)) {
			my $query = $res->search($host, $type);
			if ($query) {
				for my $rr ($query->answer) {
					if ($rr->type eq 'A') {
						$ip = $rr->address;
						last;
					} elsif ($rr->type eq 'AAAA') {
						$ip = $rr->address;
						last;
					}
				}
			}
			last if defined $ip;
		}
	} else {
		# Fallback: gethostbyname (IPv4 only)
		my $packed = eval { inet_aton($host) };
		$ip = $packed ? inet_ntoa($packed) : undef;
	}

	# Cache the result (including undef as '' to avoid repeated failed lookups)
	if ($_cache) {
		# TODO: Data Flow Anomaly - an undef result is redefined as '', which callers treat as an address
		$_cache->set("resolve:$host", $ip // '');
	}

	return $ip;
}

# _reverse_dns( $ip ) -> hostname | undef
#
# Purpose:
#   Perform a PTR (reverse DNS) lookup for an IP address.  Supports both
#   IPv4 and IPv6 via Net::DNS when available; falls back to gethostbyaddr.
#
# Entry criteria:
#   $ip -- a defined IPv4 or IPv6 address string.
#
# Exit status:
#   Returns the PTR hostname string, or undef if no record exists.

sub _reverse_dns :Protected {
	my ($self, $ip) = @_;
	return unless $ip;

	if ($HAS_NET_DNS) {
		my $res   = Net::DNS::Resolver->new(tcp_timeout => $self->{timeout});
		my $query = $res->search($ip, 'PTR');
		if ($query) {
			for my $rr ($query->answer) {
				return $rr->ptrdname if $rr->type eq 'PTR';
			}
		}
		return;
	}

	# Fallback for IPv4 only
	return scalar gethostbyaddr(inet_aton($ip), AF_INET);
}

# -----------------------------------------------------------------------
# Private: WHOIS / RDAP
# -----------------------------------------------------------------------

# _whois_ip( $ip ) -> hashref
#
# Purpose:
#   Enrich an IP address with organisation name, abuse contact, and country
#   code.  Tries RDAP first (if LWP is available), then falls back to raw
#   WHOIS via IANA referral for whichever of the organisation and the abuse
#   address RDAP did not give.  Results are cached in CHI if available.
#
# Entry criteria:
#   $ip -- a defined IPv4 or IPv6 address string.
#
# Exit status:
#   Returns { org, abuse, country } hashref; keys absent when unknown.

sub _whois_ip :Protected {
	my ($self, $ip) = @_;

	# Check CHI cache before going to the network
	if ($_cache) {
		my $cached = $_cache->get("whois_ip:$ip");
		return $cached if $cached;
	}

	my $result = $HAS_LWP ? $self->_rdap_lookup($ip) : {};

	# Fall back to raw WHOIS if RDAP returned neither an organisation nor an
	# abuse address.  Some RDAP answers name the network but leave the abuse
	# contact out, and the abuse contact is the point of the lookup.
	unless ($result->{org} && $result->{abuse}) {
		my $raw = $self->_raw_whois($ip, 'whois.iana.org');
		if ($raw) {
			my ($ref) = $raw =~ /whois:\s*([\w.-]+)/i;
			my $detail = $ref ? $self->_raw_whois($ip, $ref) : $raw;
			if ($detail) {
				my $more = $self->_parse_whois_text($detail);
				# Keep what RDAP found; fill only the gaps from WHOIS
				foreach my $key (qw(org abuse country)) {
					$result->{$key} = $more->{$key}
						if (!$result->{$key} && $more->{$key});
				}
			}
		}
	}

	# Cache the enrichment result
	$_cache->set("whois_ip:$ip", $result) if $_cache && $result;

	return $result;
}

# _domain_whois( $domain ) -> raw_whois_string | undef
#
# Purpose:
#   Perform a two-step WHOIS lookup for a domain: first ask IANA for the
#   TLD's authoritative WHOIS server, then query that server.
#
# Entry criteria:
#   $domain -- a lower-cased domain name string.
#
# Exit status:
#   Returns the raw WHOIS response string, or undef on failure.

sub _domain_whois :Protected {
	my ($self, $domain) = @_;
	my $iana = $self->_raw_whois($domain, 'whois.iana.org') // return;
	my ($server) = $iana =~ /whois:\s*([\w.-]+)/i;
	return unless $server;
	return $self->_raw_whois($domain, $server);
}

# _parse_domain_whois_abuse( $domain ) -> hashref
#
# Purpose:
#   Lightweight domain WHOIS lookup to extract only registrar name and
#   abuse contact.  Used as a fallback in _extract_and_resolve_urls() when
#   a URL host cannot be resolved to an IP.
#
# Entry criteria:
#   $domain -- a registrable domain name string.
#
# Exit status:
#   Returns { org, abuse } hashref; empty hashref on failure.

sub _parse_domain_whois_abuse :Private {
	my ($self, $domain) = @_;
	my $raw = $self->_domain_whois($domain) // return {};
	my %info;
	if ($raw =~ /Registrar:\s*(.+)/i) {
		($info{org} = $1) =~ s/\s+$//;
	}
	# Try multiple field name patterns for the abuse email
	for my $pat (
		qr/Registrar Abuse Contact Email:\s*(\S+\@\S+)/i,
		qr/Abuse Contact Email:\s*(\S+\@\S+)/i,
		qr/abuse-contact:\s*(\S+\@\S+)/i,
	) {
		if (!$info{abuse} && $raw =~ $pat) {
			($info{abuse} = $1) =~ s/\s+$//;
		}
	}
	return \%info;
}

# _rdap_lookup( $ip ) -> hashref
#
# Purpose:
#   Query the ARIN RDAP API for IP block ownership information.  RDAP is
#   preferred over raw WHOIS because it returns structured JSON.
#
# Entry criteria:
#   $ip     -- a defined IPv4 or IPv6 address string.  RFC 4007 zone
#              identifiers (e.g. %eth0 appended to link-local addresses)
#              are stripped before validation.  The remaining value must
#              match dotted-quad IPv4 or bare hex-colon IPv6; malformed
#              inputs return {} immediately without a network call.
#   LWP::UserAgent must be installed.
#
# Exit status:
#   Returns { org, abuse, country } hashref; empty hashref on failure or
#   when $ip does not pass format validation.
#
# Security:
#   $ip is validated before being interpolated into the RDAP URL path to
#   prevent URL path manipulation.  Zone IDs are stripped first because
#   a literal '%' in the path would corrupt the URL.

sub _rdap_lookup :Protected {
	my ($self, $ip) = @_;
	return {} unless $HAS_LWP;

	my $ua = $self->{ua};
	if(!defined($ua)) {
		$ua = LWP::UserAgent->new(
			timeout => $self->{timeout},
			agent   => "Email-Abuse-Investigator/$VERSION",
		);

		if($HAS_CONN_CACHE) {
			my $conn_cache = LWP::ConnCache->new();
			$conn_cache->total_capacity(10);
			$ua->conn_cache($conn_cache);
		}

		$ua->env_proxy(1);
		$self->{ua} = $ua;
	}

	# Validate and normalise the IP before interpolating into the URL path.
	# Strip RFC 4007 IPv6 zone IDs (%eth0 suffix) which would corrupt the URL,
	# then assert the result is a valid dotted-quad IPv4 or bare hex IPv6.
	(my $safe_ip = $ip) =~ s/%.*\z//;
	unless ($safe_ip =~ /\A\d{1,3}(?:\.\d{1,3}){3}\z/
	     || $safe_ip =~ /\A[0-9a-fA-F:]+\z/) {
		$self->_debug("_rdap_lookup: malformed IP '$ip' -- skipping");
		return {};
	}

	# Use the ARIN RDAP endpoint; it covers the ARIN region and redirects
	# for RIPE/APNIC/LACNIC/AfriNIC allocations.
	my $res = eval { $ua->get("https://rdap.arin.net/registry/ip/$safe_ip") };
	return {} unless $res && $res->is_success();

	return $self->_parse_rdap_json($res->decoded_content());
}

# Decode one RDAP answer.  The first "name" in an RDAP answer is the network
# name (SD-VIN, NET-144-202-72-0-23), not the owner's company; the company is
# in the registrant entity's vCard, and the abuse address is in the entity
# whose role is "abuse" or in an email property marked as abuse.  The JSON is
# decoded properly instead of matched with patterns, which missed both.
sub _parse_rdap_json :Private {
	my ($self, $text) = @_;

	return {} unless(defined($text) && length($text));

	my $data = eval { JSON::PP->new->decode($text) };
	return {} unless(ref($data) eq 'HASH');

	my %info;
	if(defined($data->{'handle'}) && !ref($data->{'handle'}) && length($data->{'handle'})) {
		$info{'handle'} = $data->{'handle'};
	}
	if(defined($data->{'country'}) && !ref($data->{'country'}) && $data->{'country'} =~ /\A([A-Za-z]{2})\z/) {
		$info{'country'} = uc($1);
	}

	my ($registrant_org, $role_org, $other_org);
	my ($abuse_role, $abuse_typed);

	foreach my $entity (@{ $self->_rdap_entities($data) }) {
		my %roles = map { lc($_) => 1 }
			grep { defined($_) && !ref($_) } @{ $entity->{'roles'} || [] };

		my ($email, $abuse_email) = $self->_rdap_entity_emails($entity);
		if($roles{'abuse'}) {
			$abuse_role //= $abuse_email // $email;
		} else {
			$abuse_typed //= $abuse_email;
		}

		my $org = $self->_rdap_entity_org($entity);
		next unless(defined($org));
		if($roles{'registrant'}) {
			$registrant_org //= $org;
		} elsif($roles{'abuse'} || $roles{'administrative'} || $roles{'technical'}) {
			$role_org //= $org;
		} else {
			$other_org //= $org;
		}
	}

	my $abuse = $abuse_role // $abuse_typed;
	$info{'abuse'} = $abuse if(defined($abuse));

	my $org = $registrant_org // $role_org // $other_org;
	# No entity named a company: keep the answer's own name, as before, so a
	# simple RDAP answer still says something.
	if(!defined($org) && defined($data->{'name'}) && !ref($data->{'name'}) && length($data->{'name'})) {
		$org = $data->{'name'};
	}
	$info{'org'} = $org if(defined($org));

	return \%info;
}

# Every entity in an RDAP answer, including entities nested inside another
# (ARIN puts the abuse contact inside the registrant entity).
sub _rdap_entities :Private {
	my ($self, $node, $out) = @_;

	$out ||= [];
	return $out unless(ref($node) eq 'HASH');

	if(ref($node->{'entities'}) eq 'ARRAY') {
		foreach my $entity (@{ $node->{'entities'} }) {
			next unless(ref($entity) eq 'HASH');
			push @{ $out }, $entity;
			$self->_rdap_entities($entity, $out);
		}
	}

	return $out;
}

# The vCard properties of one RDAP entity: first any email address, then any
# email marked as an abuse address.
sub _rdap_entity_emails :Private {
	my ($self, $entity) = @_;

	my $vcard = $entity->{'vcardArray'};
	return unless(ref($vcard) eq 'ARRAY' && @{ $vcard } >= 2 && ref($vcard->[1]) eq 'ARRAY');

	my ($first, $abuse);
	foreach my $prop (@{ $vcard->[1] }) {
		next unless(ref($prop) eq 'ARRAY' && @{ $prop } >= 4);
		next unless(defined($prop->[0]) && !ref($prop->[0]) && lc($prop->[0]) eq 'email');

		my $value = $prop->[3];
		$value = $value->[0] if(ref($value) eq 'ARRAY');
		next unless(defined($value) && !ref($value) && $value =~ /\A[^\@\s]+\@[^\@\s]+\z/);

		my $is_abuse = 0;
		if(ref($prop->[1]) eq 'HASH') {
			my $type = $prop->[1]->{'type'};
			my @types = ref($type) eq 'ARRAY' ? @{ $type } : (defined($type) ? ($type) : ());
			$is_abuse = 1 if(grep { defined($_) && !ref($_) && lc($_) eq 'abuse' } @types);
		}

		$first //= $value;
		$abuse //= $value if($is_abuse);
	}

	return ($first, $abuse);
}

# The company name in one RDAP entity's vCard.  An fn is used only when the
# vCard says the entity is an organisation or a group: a person's name or a
# maintainer handle such as CloudWebManage-MNT is not the owner's company.
sub _rdap_entity_org :Private {
	my ($self, $entity) = @_;

	my $vcard = $entity->{'vcardArray'};
	return unless(ref($vcard) eq 'ARRAY' && @{ $vcard } >= 2 && ref($vcard->[1]) eq 'ARRAY');

	my ($fn, $org, $kind);
	foreach my $prop (@{ $vcard->[1] }) {
		next unless(ref($prop) eq 'ARRAY' && @{ $prop } >= 4);
		next unless(defined($prop->[0]) && !ref($prop->[0]));
		my $name = lc($prop->[0]);
		next unless($name eq 'org' || $name eq 'fn' || $name eq 'kind');

		my $value = $prop->[3];
		$value = $value->[0] if(ref($value) eq 'ARRAY');
		next unless(defined($value) && !ref($value));
		$value =~ s/\A\s+//;
		$value =~ s/\s+\z//;
		next unless(length($value));

		$org = $value if($name eq 'org' && !defined($org));
		$fn = $value if($name eq 'fn' && !defined($fn));
		$kind = lc($value) if($name eq 'kind' && !defined($kind));
	}

	return $org if(defined($org));
	return $fn if(defined($fn) && (!defined($kind) || $kind eq 'org' || $kind eq 'group'));

	return;
}

# _raw_whois( $query, $server ) -> string | undef
#
# Purpose:
#   Open a TCP connection to a WHOIS server on port 43, send the query,
#   and return the full response as a string.  Uses IO::Select for read
#   timeouts so that alarm() is never needed (alarm() is unreliable on
#   Windows and in threaded Perl).  Supports IPv6 WHOIS servers via
#   IO::Socket::IP when that module is available.
#
# Entry criteria:
#   $query   -- the domain name or IP to query (defined, non-empty after
#               stripping control characters; croaks if it becomes empty).
#   $server  -- the WHOIS server hostname (default: 'whois.iana.org').
#   $self->{timeout} -- seconds used for connect and per-read waits.
#
# Exit status:
#   Returns the raw WHOIS response string, or undef on connection/write failure.
#   Croaks if $query is empty or contains only control characters.
#
# Security:
#   All ASCII control characters (C0 range 0x00-0x1F and DEL 0x7F) are
#   stripped from $query before it is sent to the socket.  This prevents
#   WHOIS protocol injection via CRLF sequences that could smuggle a second
#   query into the same TCP stream.  The guard is enforced at this
#   :Protected boundary so subclass callers are also protected.
#
# Notes:
#   Uses IO::Socket::IP (dual-stack) when available, falling back to
#   IO::Socket::INET (IPv4 only) otherwise.  The IO::Select loop reads
#   until the server closes the connection or the per-read timeout expires.

sub _raw_whois :Protected {
	my ($self, $query, $server) = @_;
	$server //= 'whois.iana.org';

	# Strip all C0/C1 control characters to prevent WHOIS protocol injection.
	# Legitimate domain names and IP addresses never contain CR, LF, NUL, or
	# any other control character; their presence indicates either a caller bug
	# or hostile input embedded in a malicious email.  This guard is placed at
	# the :Protected boundary so subclass callers are also protected.
	(my $safe_query = $query) =~ s/[\x00-\x1F\x7F]+//g;
	Carp::croak(__PACKAGE__ . '::_raw_whois: empty query after stripping control characters')
		unless length $safe_query;

	$self->_debug("WHOIS $server -> $safe_query");

	# Choose the socket class based on what is installed.
	# IO::Socket::IP supports both IPv4 and IPv6 WHOIS servers.
	my $sock_class = $HAS_IO_SOCKET_IP ? 'IO::Socket::IP' : 'IO::Socket::INET';

	# Attempt TCP connection to port 43 on the WHOIS server
	my $sock = eval {
		$sock_class->new(
			PeerAddr => $server,
			PeerPort => $WHOIS_PORT,
			Proto    => 'tcp',
			Timeout  => $self->{timeout},
		);
	};
	return unless $sock;

	# Send the WHOIS query in wire format (CRLF-terminated per RFC 3912)
	$sock->print("$safe_query\r\n") or do { $sock->close(); return };

	# Use IO::Select to implement per-read timeouts without alarm()
	my $sel      = IO::Select->new($sock);
	my $response = '';
	my $buf      = '';

	# Read until EOF (server closes) or timeout
	while ($sel->can_read($self->{timeout})) {
		# Wrap in eval to catch 'Connection reset by peer' thrown by Fatal/autodie
		my $n = eval { sysread($sock, $buf, $WHOIS_READ_CHUNK) };

		if ($@ || !defined $n || $n <= 0) {
			$self->_debug("WHOIS read failed: $@") if $@;
			last;
		}
		last if !defined($n) || $n <= 0;
		$response .= $buf;
	}

	$sock->close();
	return $response || undef;
}

# _parse_whois_text( $text ) -> hashref
#
# Purpose:
#   Parse a raw WHOIS IP block response to extract organisation name,
#   abuse contact email, and country code.
#
# Entry criteria:
#   $text -- a defined WHOIS response string.
#
# Exit status:
#   Returns { org, abuse, country } hashref; keys absent when not found.

sub _parse_whois_text :Private {
	my ($self, $text) = @_;
	return {} unless $text;
	my %info;

	# Try multiple field names for the organisation name
	for my $pat (
		qr/^OrgName:\s*(.+)/mi,    qr/^org-name:\s*(.+)/mi,
		qr/^owner:\s*(.+)/mi,      qr/^descr:\s*(.+)/mi,
	) {
		if (!$info{org} && $text =~ $pat) {
			($info{org} = $1) =~ s/\s+$//;
		}
	}

	# Try multiple field names for the abuse email
	for my $pat (
		qr/OrgAbuseEmail:\s*(\S+@\S+)/mi,
		qr/abuse-mailbox:\s*(\S+@\S+)/mi,
	) {
		if (!$info{abuse} && $text =~ $pat) {
			($info{abuse} = $1) =~ s/\s+$//;
		}
	}

	# Last-resort: any abuse@ address in the response
	if (!$info{abuse} && $text =~ /(abuse\@[\w.-]+)/i) { $info{abuse} = $1 }

	# Country code (case-insensitive match, normalised to uppercase)
	if ($text =~ /^country:\s*([A-Za-z]{2})\s*$/m) {
		$info{country} = uc $1;
	}
	return \%info;
}

# -----------------------------------------------------------------------
# Private: authentication results parsing
# -----------------------------------------------------------------------

# _parse_auth_results_cached() -> hashref
#
# Purpose:
#   Parse the Authentication-Results: header(s) from the message once,
#   cache the result, and return it.  Extracts SPF, DKIM, DMARC, ARC
#   results and the DKIM signing domain(s).
#
# Entry criteria:
#   $self->{_headers} populated by _split_message().
#
# Exit status:
#   Returns { spf, dkim, dmarc, arc, dkim_domain, dkim_domains } hashref.
#   Keys absent when the corresponding header or field is not present.

sub _parse_auth_results_cached :Private {
	my $self = $_[0];
	return $self->{_auth_results} if $self->{_auth_results};

	my %auth;

	# Concatenate all Authentication-Results: header values
	my $raw = join('; ',
		map  { $_->{value} }
		grep { $_->{name} eq 'authentication-results' }
		@{ $self->{_headers} }
	);

	# Extract individual authentication mechanism results
	if ($raw =~ /\bspf=(\S+)/i)   { $auth{spf}   = $1 }
	if ($raw =~ /\bdkim=(\S+)/i)  { $auth{dkim}  = $1 }
	if ($raw =~ /\bdmarc=(\S+)/i) { $auth{dmarc} = $1 }
	if ($raw =~ /\barc=(\S+)/i)   { $auth{arc}   = $1 }

	# Strip trailing punctuation captured by the greedy \S+
	for my $k (qw(spf dkim dmarc arc)) {
		$auth{$k} =~ s/[;,\s]+$// if defined $auth{$k};
	}

	# Extract DKIM signing domains from all DKIM-Signature: d= tags.
	# Prefer the first domain that matches the provider table (identifies ESP).
	my @dkim_domains;
	for my $h (grep { $_->{name} eq 'dkim-signature' } @{ $self->{_headers} }) {
		if ($h->{value} =~ /\bd=([^;,\s]+)/) {
			push @dkim_domains, lc $1;
		}
	}

	if (@dkim_domains) {
		# Check if any signing domain matches a known provider
		my $preferred;
		for my $d (@dkim_domains) {
			if ($self->_provider_abuse_for_host($d)) {
				$preferred = $d;
				last;
			}
		}
		$auth{dkim_domain}  = $preferred // $dkim_domains[0];
		$auth{dkim_domains} = \@dkim_domains;
	}

	$self->{_auth_results} = \%auth;
	return \%auth;
}

# -----------------------------------------------------------------------
# Private: provider-table lookups
# -----------------------------------------------------------------------

# _provider_abuse_for_network( $name ) -> hashref | undef
#
# Purpose:
#   Look up a WHOIS network name in the C<netnames> lists of the provider
#   table, for owners whose network names do not resemble their domains.
#
# Entry criteria:
#   $name -- a defined network name such as 'SD-VIN'.
#
# Exit status:
#   Returns the matching %PROVIDER_ABUSE entry hashref, undef otherwise.

sub _provider_abuse_for_network :Private {
	my ($self, $name) = @_;

	(my $want = lc $name) =~ s/[^a-z0-9]+//g;
	return unless(length($want));

	my $overrides = $self->{provider_abuse} || {};
	foreach my $table ($overrides, \%PROVIDER_ABUSE) {
		foreach my $key (sort keys %{ $table }) {
			my $entry = $table->{$key};
			next unless(ref($entry) eq 'HASH' && $entry->{netnames});
			foreach my $netname (@{ $entry->{netnames} }) {
				(my $candidate = lc $netname) =~ s/[^a-z0-9]+//g;
				return $entry if($candidate eq $want);
			}
		}
	}

	return;
}

# _provider_abuse_for_host( $host ) -> hashref | undef
#
# Purpose:
#   Look up a hostname (and each of its parent domains, stripping one label
#   at a time from the left) in the %PROVIDER_ABUSE table.
#
# Entry criteria:
#   $host -- a defined hostname or domain string.
#
# Exit status:
#   Returns the %PROVIDER_ABUSE entry hashref on match, undef otherwise.

sub _provider_abuse_for_host :Private {
	my ($self, $host) = @_;
	$host = lc $host;
	# Strip successive subdomains until we find a match or exhaust labels
	while ($host =~ /\./) {
		return $self->{provider_abuse}->{$host} if $self->{provider_abuse}->{$host};
		return $PROVIDER_ABUSE{$host} if $PROVIDER_ABUSE{$host};
		$host =~ s/^[^.]+\.//;
	}
	return;
}

# _provider_abuse_for_ip( $ip, $rdns ) -> hashref | undef
#
# Purpose:
#   Look up an IP's reverse-DNS hostname in the %PROVIDER_ABUSE table to
#   identify well-known provider networks by rDNS pattern.
#
# Entry criteria:
#   $ip   -- IPv4 or IPv6 address string (used as fallback if $rdns absent).
#   $rdns -- optional rDNS hostname string.
#
# Exit status:
#   Returns the %PROVIDER_ABUSE entry on match, undef otherwise.

sub _provider_abuse_for_ip :Private {
	my ($self, $ip, $rdns) = @_;
	return $self->_provider_abuse_for_host($rdns) if $rdns;
	return;
}

# -----------------------------------------------------------------------
# Private: eTLD+1 normalisation
# -----------------------------------------------------------------------

# _registrable( $host ) -> string | undef
#
# Purpose:
#   Return the registrable eTLD+1 form of a hostname.  Uses
#   Domain::PublicSuffix when installed for accurate results; falls back
#   to a built-in heuristic for the common two-letter ccTLD+2 pattern.
#
# Entry criteria:
#   $host -- a hostname string (may include subdomains).
#
# Exit status:
#   Returns the registrable domain string, or undef for single-label
#   hostnames (e.g. 'localhost').
#
# Notes:
#   The heuristic handles co.uk, com.au, net.jp, org.nz etc. but not
#   uncommon second-level delegations like ltd.uk or plc.uk.

sub _registrable :Private {
	my $host = $_[0];
	return unless $host && $host =~ /\./;

	# Use Domain::PublicSuffix for accurate PSL-based normalisation
	if ($HAS_PUBLIC_SUFFIX) {
		my $psl = Domain::PublicSuffix->new();
		my $root = $psl->get_root_domain(lc $host);
		return $root if $root;
	}

	# Built-in heuristic fallback
	my @labels = split /\./, lc $host;
	return $host if @labels <= 2;

	# Detect common ccTLD second-level patterns (e.g. co.uk, com.au)
	if ($labels[-1] =~ /^[a-z]{2}$/ &&
	    $labels[-2] =~ /^(?:co|com|net|org|gov|edu|ac|me)$/) {
		return join('.', @labels[-3..-1]);
	}
	return join('.', @labels[-2..-1]);
}

# -----------------------------------------------------------------------
# Private: utilities
# -----------------------------------------------------------------------

# _enrich_ip( $ip, $confidence, $note ) -> origin hashref
#
# Purpose:
#   Perform rDNS and WHOIS/RDAP for a single IP and package the results
#   into the standard origin hashref returned by originating_ip().
#
# Entry criteria:
#   $ip         -- a defined, non-private IPv4 or IPv6 address string.
#   $confidence -- 'high', 'medium', or 'low'.
#   $note       -- human-readable explanation of why this IP was chosen.
#
# Exit status:
#   Returns { ip, rdns, org, abuse, country, confidence, note } hashref.

sub _enrich_ip :Private {
	my ($self, $ip, $confidence, $note) = @_;
	my $rdns  = $self->_reverse_dns($ip);
	my $whois = $self->_whois_ip($ip);
	return {
		ip         => $ip,
		rdns       => $rdns  // '(no reverse DNS)',
		org        => $whois->{org}     // '(unknown)',
		abuse      => $whois->{abuse}   // '(unknown)',
		country    => $whois->{country} // undef,
		confidence => $confidence,
		note       => $note,
	};
}

# _header_value( $name ) -> value_string | undef
#
# Purpose:
#   Return the value of the first header matching the given lower-cased
#   header name.
=head2 header_value( $name )

Returns the value of one header of the message.

=head3 Usage

    my $subject = $analyser->header_value('Subject');

=head3 Arguments

=over 4

=item C<$name> (string)

The header name without the colon.  Capital letters do not matter.

=back

=head3 Returns

The text after the colon, not decoded.  If the header appears more than
once, the first one.  If it is missing, C<undef> (an empty list in list
context).

=head3 Side Effects

None.

=head3 Messages

A missing header is not an error.  Calling the method with no name stops your
program with a usage message.

=head3 API SPECIFICATION

=head4 Input

    { name => { type => 'string', position => 0 } }

=head4 Output

    { type => 'string', optional => 1 }

=cut

sub header_value {
	my $self = shift;

	my $params = Params::Validate::Strict::validate_strict({
		args => Params::Get::get_params('name', \@_) || {},
		schema => {
			name => {
				'type'     => 'string',
				'optional' => 0,
			}
		}
	});

	return if((!defined($params)) || !defined($params->{name}));
	return if ref($params->{name});
	return $self->_header_value($params->{name});
}

#
# _header_value( $name ) -> string | undef
#
# Purpose:
#   Internal implementation for header_value().  Walks _headers list and
#   returns the value of the first matching header.
#
# Entry criteria:
#   $name -- a lower-cased header name string.
#   $self->{_headers} populated by _split_message().
#
# Exit status:
#   Returns the value string, or undef if the header is not present.

sub _header_value :Private {
	my ($self, $name) = @_;
	for my $h (@{ $self->{_headers} }) {
		return $h->{value} if $h->{name} eq lc($name);
	}
	return;
}

# _ip_in_cidr( $ip, $cidr ) -> bool
#
# Purpose:
#   Test whether an IPv4 address falls within a CIDR block or is an exact
#   match (when $cidr contains no '/' separator).
#
# Entry criteria:
#   $ip   -- a defined dotted-quad IPv4 address string.
#   $cidr -- a CIDR string like '10.0.0.0/8' or an exact IP.
#
# Exit status:
#   Returns 1 (true) if the IP is within the CIDR block, 0 otherwise.

sub _ip_in_cidr :Private {
	my ($self, $ip, $cidr) = @_;
	return $ip eq $cidr unless $cidr =~ m{/};
	my ($net_addr, $prefix) = split m{/}, $cidr;
	return 0 if !defined($prefix) || $prefix !~ /^\d+$/ || $prefix > 32;

	# Compute the network mask and compare masked network addresses
	my $mask  = ~0 << (32 - $prefix);
	my $net_n = unpack 'N', (inet_aton($net_addr) // return 0);
	my $ip_n  = unpack 'N', (inet_aton($ip)       // return 0);
	return ($ip_n & $mask) == ($net_n & $mask);
}

# _decode_mime_words( $str ) -> decoded_string
#
# Purpose:
#   Decode MIME encoded-words (=?charset?B/Q?...?=) in a header value
#   string for human-readable display in reports.
#
# Entry criteria:
#   $str -- a defined header value string; may be undef.
#
# Exit status:
#   Returns the decoded string, or '' if $str is undef.

sub _decode_mime_words :Private {
	my ($self, $str) = @_;
	return '' unless defined $str;
	# Replace each encoded-word with its decoded equivalent
	$str =~ s/=\?([^?]+)\?([BbQq])\?([^?]*)\?=/_decode_ew($1,$2,$3)/ge;
	return $str;
}

# _decode_ew( $charset, $enc, $text ) -> decoded_bytes
#
# Purpose:
#   Decode a single MIME encoded-word component (base64 or quoted-printable).
#
# Notes:
#   Non-UTF-8 charsets return raw bytes; good enough for display-name spoof
#   detection which only needs ASCII matching.

sub _decode_ew :Private {
	my ($charset, $enc, $text) = @_;
	my $raw;
	if (uc($enc) eq 'B') {
		$raw = decode_base64($text);
	} else {
		# Quoted-printable encoded-word uses underscore for space
		$text =~ s/_/ /g;
		$raw  = decode_qp($text);
	}
	return $raw;
}

# _parse_date_to_epoch( $str ) -> epoch_int | undef
#
# Purpose:
#   Parse common WHOIS date strings to a Unix epoch integer.
#   Handles YYYY-MM-DD, YYYY-MM-DDThh:mm:ssZ, and DD-Mon-YYYY formats.
#
# Entry criteria:
#   $str -- a defined date string; may be undef.
#
# Exit status:
#   Returns epoch integer on success, undef if the string cannot be parsed.

sub _parse_date_to_epoch :Private {
	my ($self, $str) = @_;
	return unless $str;

	# Clean the string of trailing whitespace/newlines
	$str =~ s/^\s+|\s+$//g;

	# Guard Regex: Validates the strict YYYY-MM-DDThh:mm:ssZ format
	if ($str =~ /^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.\d+)?Z$/) {
		# Parse the string
		# We use 'strptime' to create a Time::Piece object.
		# The 'Z' indicates UTC (Zulu time).
		my $epoch = eval {
			my $t = Time::Piece->strptime($1, '%Y-%m-%dT%H:%M:%S');

			# Return seconds since the epoch
			# Time::Piece handles the timezone offset internally when calling ->epoch

			# strptime returns a local time object.
			# We must subtract the local timezone offset to get the true UTC epoch.
			return $t->epoch - $t->tzoffset->seconds;
		};
		return $epoch if defined $epoch;
	}
	my ($y, $m, $d);

	if    ($str =~ /^(\d{4})-(\d{2})-(\d{2})/)         { ($y,$m,$d)=($1,$2,$3) }
	elsif ($str =~ /^(\d{2})-([A-Za-z]{3})-(\d{4})/)   { ($d,$m,$y)=($1,$Readonly::Values::Months::months{lc$2}//0,$3) }
	elsif ($str =~ /^(\d{2})\/(\d{2})\/(\d{4})/)        { ($m,$d,$y)=($1,$2,$3) }

	return unless $y && $m && $d;

	if (eval { require Time::Local; 1 }) {
		return eval { Time::Local::timegm(0,0,0,$d,$m-1,$y-1900) };
	}
	# Approximate fallback without Time::Local
	return ($y-1970)*365.25*$SECS_PER_DAY + ($m-1)*30.5*$SECS_PER_DAY + ($d-1)*$SECS_PER_DAY;
}

# _parse_rfc2822_date( $str ) -> epoch_int | undef
#
# Purpose:
#   Parse an RFC 2822 Date: header value to a Unix epoch integer.
#   Timezone offsets are intentionally ignored; the function returns a
#   UTC-equivalent value.  For the 7-day suspicious_date window the
#   maximum error is ~14 hours, well within the tolerance.
#
# Entry criteria:
#   $str -- a defined Date: header value string.
#
# Exit status:
#   Returns epoch integer on success, undef if the string cannot be parsed.

sub _parse_rfc2822_date :Private {
	my $str = $_[0];
	return unless $str;

	# Match: DD Mon YYYY HH:MM:SS (timezone offset ignored)
	if ($str =~ /(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})/) {
		my ($d, $m, $y, $H, $M, $S) =
			($1, $Readonly::Values::Months::months{ lc $2 } // 0, $3, $4, $5, $6);
		return unless $m;
		if (eval { require Time::Local; 1 }) {
			return eval { Time::Local::timegm($S, $M, $H, $d, $m - 1, $y - 1900) };
		}
	}
	return;
}

# _country_name( $cc ) -> country_name_string
#
# Purpose:
#   Return a human-readable country name for a two-letter ISO 3166-1
#   alpha-2 country code.  Only the small set of statistically high-volume
#   spam-originating countries is covered; other codes are returned as-is.
#
# Entry criteria:
#   $cc -- a two-letter uppercase country code string.
#
# Exit status:
#   Returns the country name string, or the code itself if not in the table.

sub _country_name :Private {
	my $cc = $_[0];
	my %names = (
		CN => 'China',       RU => 'Russia',    NG => 'Nigeria',
		VN => 'Vietnam',     IN => 'India',      PK => 'Pakistan',
		BD => 'Bangladesh',
	);
	return $names{$cc} // $cc;
}

# _debug( $msg )
#
# Purpose:
#   Write a diagnostic message to STDERR when verbose mode is enabled.
#
# Entry criteria:
#   $msg -- a defined message string.
#
# Notes:
#   Messages are prefixed with the class name for easy grepping.

sub _debug :Private {
	my ($self, $msg) = @_;

	if($self->{verbose}) {
		if (my $logger = $self->{logger}) { # Set via Object::Configure
			$logger->debug("[Email::Abuse::Investigator] $msg");
		} else {
			print STDERR "[Email::Abuse::Investigator] $msg\n";
		}
	}
}

1;

__END__

=head1 CONFIGURATION

L<Object::Configure> can change settings without changing your program.  One
way is an environment variable named after the class, with C<__> in place of
C<::>:

    export Email__Abuse__Investigator__timeout=30
    export Email__Abuse__Investigator__verbose=1

Three tables can be extended this way: C<trusted_domains>, C<url_shorteners>
and C<provider_abuse>.  A shell cannot C<export> a name that contains a dot, so
use the C<env> command:

    env 'Email__Abuse__Investigator__trusted_domains__example.org=1' \
        abuse_check spam.eml

See L</COMMON PITFALLS> for how these combine, and L<Object::Configure> for
configuration files.

=head1 HOW A DOMAIN IS LOOKED UP

    domain name
        |
        +-- web server address ----> owner and complaint address
        +-- mail server (MX) ------> owner and complaint address
        +-- DNS server (NS) -------> owner and complaint address
        +-- WHOIS -----------------> registrar, registration and expiry dates

=head1 CACHING

Two stores save lookups.  Each object remembers its domain results for its
current message.  With the C<CHI> module installed, a second store is shared
by every object in your program and keeps answers for one hour.

=head1 SECURITY

=over 4

=item * Control characters are removed from WHOIS questions, so a strange
domain name cannot add a second command.

=item * IP addresses are checked before they are put into an RDAP web address.

=item * The C<abuse_check> and C<submit_abuse_report> scripts refuse file
names that contain line ends, zero bytes or C<../>.

=back

=head1 IPV6 SUPPORT

IPv6 addresses are read from C<Received:> headers and looked up like IPv4
addresses.  C<trusted_relays> ranges work only for IPv4.  Looking up the IPv6
address of a host needs C<Net::DNS>.

=head1 SEE ALSO

=over 4

=item * L<Email::Abuse::Investigator::DMARC>,
L<Email::Abuse::Investigator::DMARC::XARF>,
L<Email::Abuse::Investigator::Sender>,
L<Email::Abuse::Investigator::Whois>

=item * L<Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/Email-Abuse-Investigator/coverage/>

=item * L<ARIN RDAP|https://rdap.arin.net/>

=back

=head1 REPOSITORY

L<https://github.com/nigelhorne/Email-Abuse-Investigator>

=head1 SUPPORT

This module is provided as-is without any warranty.

Please report any bugs or feature requests to C<bug-email-abuse-investigator at rt.cpan.org>,
or through the web interface at
L<http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Email-Abuse-Investigator>.
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

    perldoc Email::Abuse::Investigator

You can also look for information at:

=over 4

=item * MetaCPAN

L<https://metacpan.org/dist/Email-Abuse-Investigator>

=item * RT: CPAN's request tracker

L<https://rt.cpan.org/NoAuth/Bugs.html?Dist=Email-Abuse-Investigator>

=item * CPAN Testers' Matrix

L<http://matrix.cpantesters.org/?dist=Email-Abuse-Investigator>

=item * CPAN Testers Dependencies

L<http://deps.cpantesters.org/?module=Email-Abuse-Investigator>

=back

=head1 REQUIRED MODULES

The following modules are mandatory:

    autodie                   Carp
    Digest::SHA               File::Basename
    File::Path                File::Spec
    Getopt::Long              IO::Select
    IO::Socket::INET          JSON::PP
    MIME::Base64              MIME::QuotedPrint
    Net::SMTP                 Object::Configure
    Params::Get               Params::Validate::Strict
    Pod::Usage                POSIX
    Readonly                  Readonly::Values::Months
    Socket                    Sub::Private
    Sub::Protected            Time::Piece
    XML::PP

The following are optional but strongly recommended:

    Net::DNS            -- enables MX, NS, AAAA record lookups
    LWP::UserAgent      -- enables RDAP (faster and richer than raw WHOIS)
                          and following redirect chains for URL shorteners
                          and cloud-storage redirect cloakers
    LWP::ConnCache      -- enables HTTP connection reuse (used with LWP::UserAgent)
    HTML::LinkExtor     -- enables structural HTML link extraction with entity decoding
    CHI                 -- enables cross-message IP/domain result caching
    IO::Socket::IP      -- enables IPv6 WHOIS connections
    Domain::PublicSuffix -- enables accurate eTLD+1 domain normalisation
    AnyEvent::DNS       -- enables parallel DNS resolution for multiple URL hosts

=head1 LIMITATIONS

=over 4

=item * The message text is not converted between character sets.

=item * The built-in reader of multipart messages is simple.  It skips parts
that it cannot read, and does not open attached messages.

=item * C<trusted_relays> ranges are IPv4 only.

=item * WHOIS rate limits are not retried.

=item * The module is not safe to share between threads.

=item * DMARC results come from the message headers; no DNS check is made.

=item * C<abuse_contacts()> and C<form_contacts()> collect from the same places
with separate code.

=back

=head1 AUTHOR

Nigel Horne, C<< <njh@nigelhorne.com> >>

=head1 FORMAL SPECIFICATION

This part is for readers who know the Z notation.  You do not need it to use
the module.

=head2 types

    [BYTES, STRING]
    CACHE_SLOT ::= empty | full
    State == [ headers : seq HEADER; body : BYTES; origin, urls, domains, contacts, risk : CACHE_SLOT ]

=head2 new

    new == [ State'; timeout? : N |
             headers' = <> /\ body' = {} /\
             origin' = urls' = domains' = contacts' = risk' = empty ]

=head2 parse_email

    parse_email == [ Delta State; text? : BYTES |
             origin' = urls' = domains' = contacts' = risk' = empty /\
             (text? has a header block => headers' = headersOf(text?)) /\
             (text? has no header block => headers' = headers /\ body' = body) ]

=head2 originating_ip

    Xi State (cached results may change from empty to full)
    result! = first { ip : reverse(received) | ip notin PRIVATE u TRUSTED }
    (no such ip => result! = x_originating_ip or undefined)

=head2 embedded_urls

    Xi State (cached results may change from empty to full)
    ran result! = { u : urls_in(body) } u { follow(u) | u : shorteners u cloakers }

=head2 mailto_domains

    Xi State (cached results may change from empty to full)
    dom result! = domains_of(headers, body) \ (recipients u TRUSTED_DOMAINS)

=head2 all_domains

    Xi State (cached results may change from empty to full)
    ran result! = registrable (| hosts(embedded_urls) u domains(mailto_domains) |)

=head2 unresolved_contacts

    Xi State (cached results may change from empty to full)
    ran result! = (hosts u domains) \ covered(abuse_contacts, form_contacts)

=head2 sending_software

    Xi State (cached results may change from empty to full)
    ran result! = { h : headers | h.name in SOFTWARE_HEADERS }

=head2 received_trail

    Xi State (cached results may change from empty to full)
    result! = map(tracking, reverse(received))

=head2 risk_assessment

    Xi State (cached results may change from empty to full)
    result!.score = (sum f : result!.flags @ w(f.severity))
    w = { HIGH |-> 3, MEDIUM |-> 2, LOW |-> 1, INFO |-> 0 }
    result!.level = if score >= 9 then HIGH else if score >= 5 then MEDIUM
                    else if score >= 2 then LOW else INFO

=head2 abuse_report_text

    Xi State (cached results may change from empty to full)
    result! = render(risk, origin, urls, contacts, forms, headers) /\ result! /= <>

=head2 abuse_contacts

    Xi State (cached results may change from empty to full)
    forall c1, c2 : ran result! @ c1.address = c2.address => c1 = c2
    forall c : ran result! @ not referral(c.address)

=head2 provider_abuse_for_host

    result! = table(longest suffix s of host? with s in dom table)

=head2 provider_abuse_for_network

    result! in { e : ran table | normalise(name?) in normalise(| e.netnames |) }
    or result! = undefined

=head2 is_referral_address

    result! = 1 <=> local(address?) = 'no-email' \/
                    domain(address?) in REGISTRY_DOMAINS_AND_SUBDOMAINS

=head2 form_contacts

    Xi State (cached results may change from empty to full)
    forall c1, c2 : ran result! @ c1.form = c2.form => c1 = c2

=head2 report

    Xi State (cached results may change from empty to full)
    result! = render(all results) /\ last(result!) = newline

=head2 header_value

    Xi State (cached results may change from empty to full)
    result! = (first h : headers | lower(h.name) = lower(name?)).value

=head1 STATE DIAGRAM

An object is in one of these states.

    new(...)
       |  makes the object; reads settings; creates the shared cache
       v
  +-----------+   parse_email(empty or undef)   +---------------+
  |  NO       |<---------- (only if nothing was |               |
  |  MESSAGE  |             loaded before) -----|  (stays here) |
  +-----------+                                 +---------------+
       |
       |  parse_email(message)
       |  stores headers and body; no network
       v
  +-----------+   header_value, sending_software, received_trail
  |  LOADED   |---+  (answer from the headers; the state does not change)
  |           |<--+
  +-----------+
       |  originating_ip, embedded_urls, mailto_domains, all_domains
       |  network lookups; the answers are stored
       v
  +-----------+
  |  PARTLY   |---+  another of the four lookup methods: more lookups
  |  ANALYSED |<--+  the same method again: stored answer, no network
  +-----------+
       |  risk_assessment, abuse_contacts, form_contacts,
       |  unresolved_contacts, abuse_report_text, report
       |  runs any lookup still missing
       v
  +-----------+
  |  ANALYSED |---+  any method: stored answers, no new lookups
  |           |<--+
  +-----------+

  From LOADED, PARTLY ANALYSED or ANALYSED:
    parse_email(new message)  -> LOADED, with stored answers cleared.
                                 Old body text can survive (see
                                 COMMON PITFALLS), so use new() instead.
    parse_email(empty)        -> the old headers and body stay.

C<provider_abuse_for_host()>, C<provider_abuse_for_network()> and
C<is_referral_address()> work in every state and change nothing.

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Nigel Horne.

This program is released under the GNU General Public License, version 2
(gpl_2), as in the F<LICENSE> file.

=cut

1;
