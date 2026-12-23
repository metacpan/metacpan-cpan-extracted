package Web::VWF::Allow;

use Web::VWF::Blacklist;
use Web::VWF::Throttle ();
use Web::VWF::Utils;

# Decide if we're going to allow this client to view the website
# Usage:
#	unless(Web::VWF::Allow::allow({info => $info, lingua => $lingua})) {

use strict;
use warnings;

use version; our $VERSION = version->declare('0.005.1');
use Carp;
use Error;
use List::Util qw(first);
use Readonly;

Readonly::Scalar my $DSHIELD_BASE => 'https://secure.dshield.org/api/sources/attacks/100/';
Readonly::Scalar my $DSHIELD_CACHE_TIME => '1 day';
Readonly::Scalar my $STATUS_TTL => 300;	# seconds; lets throttle windows expire
# A request that CGI::IDS scores above this is refused
Readonly::Scalar my $IDS_BLOCK_IMPACT => 30;

# Robots that are not wanted: a part of the user agent, and what to call it
my %blacklist_agents = (
	'Barkrowler' => 'Barkrowler',
	'masscan' => 'Masscan',
	'WBSearchBot' => 'Warebay',
	'MJ12' => 'Majestic',
	'Mozilla/4.0 (compatible; Vagabondo/4.0; webcrawler at wise-guys dot nl; http://webagent.wise-guys.nl/; http://www.wise-guys.nl/)' => 'wise-guys',
	'Mozilla/5.0 zgrab/0.x' => 'zgrab',
	'Mozilla/5.0 (compatible; IODC-Odysseus Survey 21796-100-051215155936-107; +https://iodc.co.uk)' => 'iodc',
	'Mozilla/5.0 (compatible; adscanner/)' => 'adscanner',
	'Mozilla/5.0 (compatible; SemrushBot/6~bl; +http://www.semrush.com/bot.html)' => 'SemrushBot',
	'ZoominfoBot (zoominfobot at zoominfo dot com)' => 'zoominfobot',
);

# Verdict and expiry time for each address already judged by this worker
my %status;

# Purpose: remember the verdict on an address.
# Entry: the address and 1 (allowed) or 0 (refused).
# Exit: nothing useful.
# Side effects: updates %status.
sub _set_status {
	my ($addr, $val) = @_;
	$status{$addr} = [$val, time() + $STATUS_TTL];
}

# Purpose: refuse a client.
# Entry: the address, the message to throw, and optionally what to log, the
# logger, and an HTTP status to record in CGI::Info.
# Exit: never returns; throws Error::Simple.
# Side effects: remembers the refusal, so later requests are answered quickly.
sub _refuse {
	my %args = @_;

	$args{'logger'}->warn($args{'log'}) if($args{'logger'} && defined($args{'log'}));
	_set_status($args{'addr'}, 0);
	$args{'info'}->status($args{'status'}) if($args{'status'});
	throw Error::Simple($args{'error'});
}

sub allow {
	my $addr = $ENV{'REMOTE_ADDR'};

	# Not running as a CGI
	return 1 unless(defined($addr));

	my %args = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;
	my $logger = $args{'logger'};

	# An address judged recently is not judged again
	if(defined($status{$addr})) {
		my ($val, $expires) = @{$status{$addr}};
		if(time() < $expires) {
			$logger->debug("$addr: cached value $val") if($logger);
			return $val;
		}
		delete $status{$addr};
	}

	$logger->trace('In ', __PACKAGE__) if($logger);

	_check_user_agent($addr, $logger);

	my $info = $args{'info'};
	if(!defined($info)) {
		if($logger) {
			$logger->warn('Info not given');
		} else {
			carp('Info not given');
		}
		_set_status($addr, 1);
		return 1;
	}

	# Search engines are let off the checks that a crawler would trip
	unless($info->is_search_engine()) {
		_check_throttle($addr, $info, $logger, $args{'config'});
		_check_country($addr, $info, $logger, $args{'lingua'}, $args{'config'});
		return 0 unless(_check_parameters($addr, $info, $logger));
		_check_referer($addr, $logger);
		_check_script_uri($addr, $logger);
	}

	_check_dshield($addr, $logger, $args{'cache'}, $args{'config'});

	# A cookie that one kind of scanner sets
	if($info->get_cookie(cookie_name => 'mycustomtrackid')) {
		_refuse(addr => $addr, logger => $logger, log => 'Blocking possible jqic', error => 'Blocking possible jqic');
	}

	$logger->trace("Allowing connexion from $addr") if($logger);
	_set_status($addr, 1);
	return 1;
}

# Purpose: refuse the robots listed in %blacklist_agents.
# Entry: the address and the optional logger.
# Exit: returns if the user agent is acceptable, else throws.
# Side effects: those of _refuse().
sub _check_user_agent {
	my ($addr, $logger) = @_;

	my $agent = $ENV{'HTTP_USER_AGENT'};
	return unless($agent);

	# A real user agent has a version and a URL around the robot's name
	my $match = first { index($agent, $_) >= 0 } sort keys %blacklist_agents;
	return unless(defined($match));

	my $blocked = $blacklist_agents{$match};
	$logger->info("$blocked blacklisted") if($logger);
	_refuse(addr => $addr, error => "$addr: $blocked is blacklisted");
}

# Purpose: refuse an address that asks too often.
# Entry: the address, CGI::Info, the optional logger and configuration.
# Exit: returns if under the limit, else throws.
# Side effects: counts the request; sets status 429 when refusing.
sub _check_throttle {
	my ($addr, $info, $logger, $config) = @_;

	if(Web::VWF::Throttle::over_limit(config => $config, info => $info, logger => $logger, key => $addr)) {
		_refuse(addr => $addr, logger => $logger, log => "$addr has been throttled",
			info => $info, status => 429, error => "$addr has been throttled");
	}
}

# Purpose: refuse the blacklisted countries.
# Entry: the address, CGI::Info, and the optional logger, CGI::Lingua and configuration.
# Exit: returns if allowed, else throws.
# Side effects: sets status 403 when refusing.
sub _check_country {
	my ($addr, $info, $logger, $lingua, $config) = @_;

	# The local network has no country, and Baidu is wanted though it is in China
	return if(($addr =~ /^192\.168\./) || $info->baidu() || !defined($lingua));

	my $countries = $config ? $config->{'blacklist_countries'} : undef;
	if(Web::VWF::Blacklist->new(countries => $countries)->is_blocked($lingua->country())) {
		my $country = $lingua->country();
		_refuse(addr => $addr, logger => $logger, log => "$addr blocked connexion from $country",
			info => $info, status => 403, error => "$addr: blocked connexion from $country");
	}
}

# Purpose: run CGI::IDS over the parameters of a GET.
# Entry: the address, CGI::Info and the optional logger.
# Exit: 0 for a request for /etc/passwd, 1 if acceptable; throws for an attack.
# Side effects: removes fbclid from the parameters; sets status 403 when refusing.
sub _check_parameters {
	my ($addr, $info, $logger) = @_;

	return 1 unless(($ENV{'REQUEST_METHOD'} // '') eq 'GET');

	my $params = $info->params();
	return 1 unless(defined($params) && scalar(%{$params}));

	require CGI::IDS;
	CGI::IDS->import();

	my $ids = CGI::IDS->new();
	$ids->set_scan_keys(scan_keys => 1);
	delete($params->{'fbclid'});	# Facebook key is OK
	my $impact = $ids->detect_attacks(request => $params);

	# Anything suspicious is logged, but only a high score is refused
	if(($impact > 0) && $logger) {
		$logger->warn("$addr: IDS blocked connexion for ", $info->as_string(), " impact = $impact");
		require Data::Dumper;
		$logger->warn(Data::Dumper->new([$ids->get_attacks()])->Dump());
	}
	if($impact > $IDS_BLOCK_IMPACT) {
		_refuse(addr => $addr, info => $info, status => 403, error => "$addr: IDS blocked connexion for " . $info->as_string());
	}

	# Refused whatever CGI::IDS makes of it
	if(grep { $_ eq '/etc/passwd' } values %{$params}) {
		$logger->warn("$addr: blocked connexion attempt for /etc/passwd from ", $info->as_string()) if($logger);
		_set_status($addr, 0);
		$info->status(403);
		return 0;
	}
	return 1;
}

# Purpose: refuse known trawlers and Shellshock attempts in the Referer.
# Entry: the address and the optional logger.
# Exit: returns if acceptable, else throws.
# Side effects: those of _refuse().
sub _check_referer {
	my ($addr, $logger) = @_;

	my $referer = $ENV{'HTTP_REFERER'};
	return unless($referer);

	$referer =~ tr/ /+/;	# Some clients send a space where a + was meant, which would fail the URL check

	if($referer =~ m{^http://(?:keywords-monitoring-your-success\.com/try\.php|www\.tcsindustry\.com/|free-video-tool\.com/)}) {
		_refuse(addr => $addr, logger => $logger, log => "$addr: Blocked trawler", error => "$addr: Blocked trawler");
	}

	# Protect against Shellshocker
	require Data::Validate::URI;
	Data::Validate::URI->import();

	unless(Data::Validate::URI->new()->is_uri($referer)) {
		_refuse(addr => $addr, logger => $logger, log => "$addr: Blocked shellshocker for $referer",
			error => "$addr: Blocked shellshocker for $referer");
	}
}

# Purpose: refuse requests for scripts that only an attacker looks for.
# Entry: the address and the optional logger.
# Exit: returns if acceptable, else throws.
# Side effects: those of _refuse().
sub _check_script_uri {
	my ($addr, $logger) = @_;

	if(($ENV{'SCRIPT_URI'} // '') =~ /\/(?:shell|cmd)\.php$/) {
		_refuse(addr => $addr, logger => $logger, log => "$addr: Blocked attacker from $addr",
			error => "$addr: Blocked attacker for $addr");
	}
}

# Purpose: refuse the addresses that DShield lists as attacking.
# Entry: the address, the optional logger, and a cache or a configuration.
# Exit: returns if not listed, else throws; throws without a cache or configuration.
# Side effects: may download the list and cache it.
sub _check_dshield {
	my ($addr, $logger, $cache, $config) = @_;

	if(!defined($cache)) {
		throw Error::Simple('Either cache or config must be given') unless($config);
		$cache = Web::VWF::Utils::create_memory_cache(config => $config, namespace => __PACKAGE__, logger => $logger);
	}

	# Both sides are normalised, or 001.002.003.004 would not match 1.2.3.4
	my $wanted = _normalise_ip($addr);
	if(grep { $_ eq $wanted } @{_dshield_list($cache, $logger)}) {
		_refuse(addr => $addr, logger => $logger, log => "Dshield blocked connexion from $addr",
			error => "Dshield blocked connexion from $addr");
	}
}

# Purpose: today's list of attacking addresses.
# Entry: the cache to keep it in and the optional logger.
# Exit: a reference to the list, empty if it cannot be had.
# Side effects: downloads and caches the list when the cache has none.
sub _dshield_list {
	my ($cache, $logger) = @_;

	require DateTime;
	DateTime->import();
	my $today = DateTime->today()->ymd();

	if(my $cached = $cache->get($today)) {
		$logger->debug("read from cache $cached") if($logger);
		my @ips = split(/,/, $cached);
		return \@ips if(@ips);

		$logger->info("DShield cache for $today is empty, deleting to force reread") if($logger);
		$cache->remove($today);
	} elsif($logger) {
		$logger->debug("Can't find $today in the cache");
	}

	require LWP::Simple::WithCache;
	LWP::Simple::WithCache->import();
	require XML::LibXML;
	XML::LibXML->import();

	$logger->trace('Downloading DShield signatures') if($logger);

	# A download that fails or cannot be parsed must not take the site down
	my @ips;
	eval {
		my $url = $DSHIELD_BASE . $today;
		if(my $string = LWP::Simple::WithCache::get($url)) {
			my $xml = XML::LibXML->load_xml(string => $string);
			foreach my $source ($xml->findnodes('/sources/data')) {
				push @ips, _normalise_ip($source->findnodes('./ip')->to_literal());
			}
		} elsif($logger) {
			$logger->warn("Couldn't download $url");
		} else {
			warn "Couldn't download $url\n";
		}
	};

	if(@ips) {
		my $list = join(',', @ips);
		$logger->info("Setting DShield cache for $today to $list") if($logger);
		$cache->set($today, $list, $DSHIELD_CACHE_TIME);
	}
	return \@ips;
}

# Purpose: write an IPv4 address without leading zeros, which Perl and others
# would read as octal.  DShield pads them: 010.000.000.001.
# Entry: an address.
# Exit: the normalised address; anything that is not dotted digits is unchanged.
# Side effects: none.
sub _normalise_ip {
	my $ip = q{} . shift;	# may be an XML::LibXML object

	$ip =~ s/0*(\d+)/$1/g if($ip =~ /\A[\d.]+\z/);
	return $ip;
}

1;

=encoding utf8

=head1 NAME

Web::VWF::Allow - The last access check a request must pass

=head1 VERSION

Version 0.005.1

=head1 SYNOPSIS

	unless(Web::VWF::Allow::allow({ info => $info, lingua => $lingua, config => $config, logger => $logger })) {
		# refused
	}

=head1 DESCRIPTION

Decides whether a client may be shown the site.  It checks, in this order, the
user agent for the name of an unwelcome robot, the per-address L<Data::Throttler>
limit (the C<throttle> settings, see L<Web::VWF/CONFIGURATION>), the country
against the C<blacklist_countries> setting, L<CGI::IDS>, a few known attack
signatures in the Referer and URL, the DShield list of attacking addresses, and a
cookie set by one kind of scanner.

Search engines are not throttled.  The verdict for an address is remembered for
five minutes.

=head1 FUNCTIONS

=head2 allow

Takes a hash or a hash reference: C<info> (a L<CGI::Info>, required in practice),
C<lingua> (a L<CGI::Lingua>), C<logger>, C<config> and C<cache>.  One of
C<cache> and C<config> is needed for the DShield list.

Returns true when the client is allowed, which is always so when C<REMOTE_ADDR>
is not set (the script is being run from a command line), and when C<info> is
not given, which is logged.  A client that is refused makes it throw an
L<Error::Simple>, and the next calls for the same address in the following five
minutes return false instead of throwing.  C<info-E<gt>status> is set to 429 for
a throttled address.

=head3 API SPECIFICATION

=head4 INPUT

	{
		info => { type => 'object', optional => 1 },
		lingua => { type => 'object', optional => 1 },
		logger => { type => 'object', optional => 1 },
		config => { type => 'object', optional => 1 },
		cache => { type => 'object', optional => 1 },
	}

=head4 OUTPUT

	{ type => 'boolean' }

and throws L<Error::Simple> when the client is refused.

=head1 LIMITATIONS

=over 4

=item * Search engines, which are recognised by what the client says about
itself, skip the throttle, country, IDS and Referer checks.

=item * The IDS threshold here is fixed at 30; C<security.ids_threshold> is only
used by L<Web::VWF::Display>.

=item * When the DShield list cannot be downloaded, every new address tries again
and waits for it.

=item * A remembered verdict is only forgotten when the same address returns, so
a long-lived worker's memory grows with the number of addresses seen.

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
