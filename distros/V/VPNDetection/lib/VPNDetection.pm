package VPNDetection;

use strict;
use warnings;

use Carp ();
use Exporter 'import';
use Mojo::IOLoop;
use Mojo::JSON ();
use Mojo::Promise;
use Mojo::URL;
use Mojo::UserAgent;
use Mojo::Util ();
use Scalar::Util ();
use overload ();

use VPNDetection::Bogon ();
use VPNDetection::Cache;
use VPNDetection::Database;
use VPNDetection::Error;
use VPNDetection::Oauth;
use VPNDetection::Result;

our $VERSION = '4.3.2';
our @EXPORT_OK = ('is_bogon');

use constant DEFAULT_BASE_URL => 'https://api.vpndetection.io';

# The most addresses POST /batch takes in one call; a larger batch is sent in
# chunks of this size.
use constant BATCH_MAX => 1000;

# The longest body POST /batch reads: a longer one is refused whole, with a 413.
use constant BATCH_MAX_BYTES => 3 * 1024 * 1024;

# A batch's body before any address is in it.
use constant BATCH_ENVELOPE => '{"ips":[],"user_agents":{}}';

# The most bytes of a JSON answer the client reads, inflated bytes included: the
# largest the API serves is a batch of 1000 full answers, about 3.4 MB (one
# address's every field is 2 to 3.5 KB, measured 2026-12-15).
use constant MAX_ANSWER => 16 * 1024 * 1024;

# Seconds before the first retry; each later one waits twice the one before.
use constant BACKOFF_BASE => 0.25;

# The longest Retry-After honored, in seconds: 2**31 - 1 ms, about 24.8 days,
# the same bound as the .NET SDK's.
use constant LONGEST_WAIT => 2_147_483.647;

my %OPTIONS = map { $_ => 1 } qw(
    api_key base_url cache_size cache_ttl concurrency retries timeout ua
);

# The shapes of the answers, from the pinned spec's schemas: a member it requires
# and never sends as null is required, a nullable or optional one may be absent,
# and every one present has the spec's type at every depth, a `date` or
# `date-time` RFC 3339's on a day that exists. A detail is as optional as the plan
# makes it, so `{}` is one. A field's third element is 1 for a member that is
# required. A shape marked NO_NULLS, a lookup's answer, refuses a served null in
# any member at any depth: read as absent, or as false, it would say something
# the API never said. The other shapes read a null in an optional member as an
# absent one.
use constant NO_NULLS => 1;

my $VPN_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name confidence)), [last_seen => ['date']],
]];
my $CLASS_DETAIL = [fields => [(map { [$_ => ['string']] } qw(provider provider_name confidence)), [last_seen => ['date']]]];
# Shared by the three proxy kinds, as the spec has it: the API puts `match` on the
# residential and mobile ones only, and may extend its values, so a string.
my $PROXY_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(match provider provider_name)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)),
    (map { [$_ => ['integer']] } qw(hits hits_days_pct providers_num)),
]];
my $ISPPROXY_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name confidence)), (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
my $BOT_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name)), (map { [$_ => [list => ['string']]] } qw(agents categories)),
    [verified => ['boolean']], (map { [$_ => ['string']] } qw(identity verified_by confidence)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
my $PUBPROXY_DETAIL = [fields => [
    [entry => ['boolean']], [exit => ['boolean']], [protocols => [list => ['string']]],
    [num_ports => ['integer']], [num_proxies => ['integer']], [last_seen => ['date']],
    [last_usable => ['string']],
]];
my $CARRIER_DETAIL = [fields => [map { [$_ => ['string']] } qw(name mcc mnc country confidence)]];
my $SATELLITE_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name orbit segment country confidence)),
    [asn => ['integer']],
]];
my $SSH_DETAIL = [fields => [
    [port => ['integer']], (map { [$_ => ['string']] } qw(banner host_key_fp)), (map { [$_ => ['date']] } qw(first_seen last_seen)),
    [session_ok => ['boolean']],
]];
my $SMTP_DETAIL = [fields => [
    [port => ['integer']], [banner => ['string']], (map { [$_ => ['date']] } qw(first_seen last_seen)),
    [session_ok => ['boolean']],
]];
my $WEB_ROW = [fields => [
    (map { [$_ => ['integer'], 1] } qw(port status_code)),
    (map { [$_ => ['boolean'], 1] } qw(tls_ok session_ok cert_browser_trusted)),
    (map { [$_ => ['string'], 1] } qw(
        server location title cert_subject_cn cert_subject_o cert_issuer_dn tls_version
    )),
    (map { [$_ => ['date'], 1] } qw(first_seen last_seen)),
]];
my $DNS_RESOLVER_DETAIL = [fields => [
    (map { [$_ => ['integer']] } qw(port rcode)), (map { [$_ => ['boolean']] } qw(recursion_available answer_correct)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
my $BITTORRENT_DETAIL = [fields => [
    (map { [$_ => ['boolean']] } qw(verified id_matches_ip indexer)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)), [last_reachable => ['string']],
    (map { [$_ => ['integer']] } qw(days_seen num_ports peak_num_ports)),
    [clients => [list => ['string']]],
]];
# Where the address is and the AS announcing it carry every member whenever they
# are present, bar the ones a plan may leave out.
my $LOCATION = [fields => [
    (map { [$_ => ['string'], 1] } qw(
        continent continent_name country country_name timezone currency_code currency_name
        currency_symbol flag_emoji flag_unicode
    )),
    (map { [$_ => ['string']] } qw(region region_code city postal_code geoname_id dma_code last_changed)),
    (map { [$_ => ['number']] } qw(latitude longitude)), [accuracy_radius => ['integer']],
]];
my $ASN = [fields => [
    [asn => ['integer'], 1], (map { [$_ => ['string'], 1] } qw(name domain prefix country rpki_status)),
    [type => ['string']],
]];
my $COMPANY = [fields => [(map { [$_ => ['string'], 1] } qw(name domain)), (map { [$_ => ['string']] } qw(type country))]];
my $ABUSE = [fields => [
    [email => ['string'], 1], (map { [$_ => ['string']] } qw(name phone address country network unvalidated_since)),
    [validated => ['boolean']],
]];
our $LOOKUP = [fields => [
    [ip => ['string'], 1], [is_vpn => ['boolean']], [is_bogon => ['boolean']],
    (map { [$_ => ['boolean']] } qw(
        is_hosting is_relay is_tor is_cdn is_bot is_resproxy is_dcproxy is_mobproxy is_ispproxy
        is_pubproxy is_anycast is_carrier is_satellite is_ssh is_smtp is_web is_dns_resolver is_bittorrent
        cap_reached
    )),
    [vpn => $VPN_DETAIL],
    (map { [$_ => $CLASS_DETAIL] } qw(hosting relay tor cdn)), [bot => $BOT_DETAIL],
    (map { [$_ => $PROXY_DETAIL] } qw(resproxy dcproxy mobproxy)),
    [ispproxy => $ISPPROXY_DETAIL], [pubproxy => $PUBPROXY_DETAIL],
    [carrier => $CARRIER_DETAIL], [satellite => $SATELLITE_DETAIL],
    [ssh => $SSH_DETAIL], [smtp => $SMTP_DETAIL], [web => [list => $WEB_ROW]],
    [dns_resolver => $DNS_RESOLVER_DETAIL], [bittorrent => $BITTORRENT_DETAIL],
    [location => $LOCATION], [asn => $ASN], [company => $COMPANY],
    [hostname => ['string']], [abuse => $ABUSE],
    [user_agent => [fields => [map { [$_ => ['string'], 1] } qw(agent kind verdict)]]],
], NO_NULLS];
our $BATCH_ERROR = [fields => [[status => ['integer'], 1], [error => ['string'], 1]]];
# Each entry is judged alone, by _lookup_chunk_p.
our $BATCH = [fields => [[results => [map_of => ['any']], 1], [errors => [map_of => ['any']], 1]]];
our $ENTITLEMENT = [fields => [
    [org_id => ['string'], 1],
    [apikey => [fields => [[id => ['string'], 1], [expires => ['date-time'], VPNDetection::Database::SENT], [allowed_cidrs => [list => ['string']], 1]]], 1],
    [plan => [fields => [[key => ['string'], 1], [name => ['string'], 1], [tier => ['string'], 1]]], 1],
    [usage => [fields => [
        [requests => ['integer'], 1], [quota => ['integer'], 1], [hard_limit => ['integer'], VPNDetection::Database::SENT],
        [window_start => ['date-time'], 1], [window_end => ['date-time'], 1],
    ]], 1],
]];

sub new {
    my ($class, %args) = @_;
    my @unknown = grep { !$OPTIONS{$_} } keys %args;
    Carp::croak('VPNDetection->new: unknown option(s): ' . _names(@unknown)) if @unknown;

    my $concurrency = defined $args{concurrency} ? $args{concurrency} : 8;
    my $retries = defined $args{retries} ? $args{retries} : 2;
    my $cache_size = defined $args{cache_size} ? $args{cache_size} : 10_000;
    Carp::croak('VPNDetection->new: concurrency must be a whole number, 1 or more') unless _is_count($concurrency, 1);
    Carp::croak('VPNDetection->new: retries must be a whole number, 0 or more') unless _is_count($retries, 0);
    Carp::croak('VPNDetection->new: cache_size must be a whole number, 0 or more') unless _is_count($cache_size, 0);
    # NaN compares false with any time, so a NaN lifetime never went stale and
    # held every answer for good; a negative or non-numeric one cached nothing.
    my $cache_ttl = defined $args{cache_ttl} ? $args{cache_ttl} : 3600;
    Carp::croak('VPNDetection->new: cache_ttl must be a number of seconds, 0 or more')
        unless !ref $cache_ttl && Scalar::Util::looks_like_number($cache_ttl) && $cache_ttl >= 0;
    # Mojo arms a negative or non-numeric bound as a timer that fires at once, so
    # every call would fail as a network error.
    my $timeout = defined $args{timeout} ? $args{timeout} : 30;
    Carp::croak('VPNDetection->new: timeout must be a number of seconds, 0 or more')
        unless Scalar::Util::looks_like_number($timeout) && $timeout >= 0;

    # Trimmed, so a key read from a file loses its newline, and blanks alone are
    # no key. Mojo refuses a CR or LF in a header with a raw string from every
    # call and sends any other control character, so one left inside is refused
    # here, naming the cause and not the key.
    my $api_key = $args{api_key};
    if (defined $api_key) {
        $api_key =~ s/\A\s+|\s+\z//g;
        $api_key = undef unless length $api_key;
    }
    Carp::croak('VPNDetection->new: api_key holds a control character')
        if defined $api_key && $api_key =~ /[\x00-\x1f\x7f]/;
    # Mojo writes a header as bytes, so a character past U+00FF dies in the
    # reactor and every call fails after its whole timeout with nothing sent.
    Carp::croak('VPNDetection->new: api_key holds a character past U+00FF')
        if defined $api_key && $api_key =~ /[^\x00-\xff]/;

    # Mojo takes a base URL without a scheme and a host for a path of an
    # application inside the user agent: the agent's own, or the one a
    # Mojolicious::Lite process shares. Only a path, `/` included, is meant as one.
    my $ua = $args{ua} || Mojo::UserAgent->new;
    my $base_url = _base_url($args{base_url});
    Carp::croak('VPNDetection->new: base_url must be an http or https URL')
        unless _is_web_url($base_url) || $base_url =~ m{\Ahttp\+unix://[^/?#]}i
        || (_is_path($base_url) && $ua->server->app);
    # The message repeats no part of the URL, which may hold a password.
    Carp::croak('VPNDetection->new: base_url has an @ that cannot be read; write one after the host as %40, '
        . 'and percent-encode an @ / \ ? or # in a password') if _is_misread_login($base_url);

    my $self = bless {
        # Kept out of a dump's sight (see VPNDetection::Hidden). The flights are
        # the addresses with a request in flight, each a promise its waiters take
        # the answer from (see _board).
        hidden => VPNDetection::Hidden->new({
            api_key => $api_key, base_url => $base_url, ua => $ua, flights => {},
        }),
        concurrency => 0 + $concurrency,
        retries => 0 + $retries,
        # Numified: Mojo arms a bound only when it is true, and '0.0', '00', '0e0'
        # and '0 but true' are true strings, each a timer that fires at once.
        timeout => 0 + $timeout,
        cache => $cache_size > 0 ? VPNDetection::Cache->new(max => 0 + $cache_size, ttl => 0 + $cache_ttl) : undef,
    }, $class;

    # Mojo::UserAgent does not follow redirects by default, but MOJO_MAX_REDIRECTS
    # in the environment turns that on for every agent in the process. Setting it
    # here is what stops the database download's 302 being chased into a
    # multi-gigabyte transfer, on a machine whose environment we do not own.
    $ua->max_redirects(0);
    $ua->request_timeout($self->{timeout});
    $ua->transactor->name("vpndetection-perl/$VERSION");
    return $self;
}

# Both a method and an exportable function, so the address is the LAST argument
# either way: is_bogon($ip) and $client->is_bogon($ip) reach the same code.
sub is_bogon {
    my $ip = pop;
    Carp::croak('is_bogon: expected an IP address') if !defined $ip || !_is_text($ip);
    return VPNDetection::Bogon::is_bogon("$ip");
}

# Classify one address. A bogon is answered locally and never reaches the
# network; everything else is served, then cached for this client. An answer
# whose cap_reached is true raises quota_exceeded with that answer as its
# result, fresh or from the cache.
sub lookup {
    my $self = shift;
    $self->_assert_blocking_ok('lookup');
    return $self->_wait($self->lookup_p(@_));
}

sub lookup_p {
    my ($self, $ip, %options) = @_;
    Carp::croak('lookup: expected an IP address') if !defined $ip || !_is_text($ip);
    $self->_check_options('lookup', \%options, 'retries', 'timeout', 'user_agent');
    my $agent = _agent('lookup', $options{user_agent});
    $ip = VPNDetection::Bogon::wire("$ip");

    # Never sent: the address is a path of its own on the API, where other text
    # is another call (`myip` answers for the caller's own address). The message
    # leaves the text out, since a visitor may have written it.
    return Mojo::Promise->reject(
        VPNDetection::Error->new(kind => 'bad_request', message => 'not a valid IP address'),
    ) unless VPNDetection::Bogon::is_address($ip);

    # A bogon is never sent, so it carries no user_agent.
    return Mojo::Promise->resolve(VPNDetection::Bogon::bogon_result($ip))
        if VPNDetection::Bogon::is_bogon($ip);

    # An answer to an agent is cached and shared on the address and that agent,
    # apart from the address's plain answer and from another agent's.
    my $key = _key($ip, $agent);
    if ($self->{cache}) {
        my $hit = $self->{cache}->get($key);
        return _answer_p($hit) if $hit;
        # A miss for an address already in flight, for a lookup or a batch,
        # takes that request's answer rather than sending its own.
        my $flying = $self->_hidden->{flights}{$key};
        return $flying->then(sub { shift }) if $flying;
    }

    my $flight = $self->_board($key);
    # Escaped as its UTF-8 bytes: url_escape writes a character past U+00FF as its
    # code point, which the server reads as another address.
    my $path = '/' . Mojo::Util::url_escape(Mojo::Util::encode('UTF-8', $ip), '^A-Za-z0-9\-._~:');
    my $url = $self->_url($path, _agent_query($agent));
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};
    # Anything that dies before a request is under way lands the flight too, or
    # every later lookup of the address would wait on it forever (3.8.0).
    my $sent = eval { $self->_retry_p($retries, sub { $self->_json_p($url, undef, $options{timeout}, undef, $LOOKUP) }) };
    if (!$sent) {
        my $error = $@;
        $self->_land($key, $flight, 0, $error);
        die $error;
    }
    return $sent->then(
        sub {
            my $result = VPNDetection::Result->from_wire(shift);
            # Only a served answer is cached, and before it lands, so a miss
            # after the flight is gone finds it. Errors never are, and bogons
            # never reach this far. A capped answer is one: the cache holds the
            # answer, so a hit raises again, and the raise happens here, after
            # the retries, which a capped answer never gets.
            $self->{cache}->set($key, $result) if $self->{cache};
            if (my $capped = _capped($result)) {
                $self->_land($key, $flight, 0, $capped);
                die $capped;
            }
            $self->_land($key, $flight, 1, $result);
            return $result;
        },
        sub {
            my $error = shift;
            $self->_land($key, $flight, 0, $error);
            return Mojo::Promise->reject($error);
        },
    );
}

# The error a capped answer raises, or undef for any other: only a true
# cap_reached is capped, so false, absent and a bogon's answer are not.
sub _capped {
    my ($result) = @_;
    return $result->cap_reached ? VPNDetection::Error->capped($result) : undef;
}

# An answer already in hand, as the promise of it: resolved, or rejected with the
# error a capped one raises.
sub _answer_p {
    my ($result) = @_;
    my $capped = _capped($result);
    return $capped ? Mojo::Promise->reject($capped) : Mojo::Promise->resolve($result);
}

# Concurrent misses for one address share ONE request: 3.3.2 sent one per
# caller. The first miss boards the address, and
# every miss after it, a batch's included, waits for that request instead. The
# request runs under the options of the call that led it; a failure reaches
# every waiter and is cached for none. Nothing is shared without a cache, since
# every lookup is then served. A Mojo::Promise cannot be canceled, so no waiter
# is ever left behind by a leader that gave up.
sub _board {
    my ($self, $key) = @_;
    return undef unless $self->{cache};
    my $flight = Mojo::Promise->new;
    # Handled even when no waiter joined, so a failure is not warned about.
    $flight->catch(sub { });
    return $self->_hidden->{flights}{$key} = $flight;
}

# Takes an address off the board and settles its flight for every waiter.
sub _land {
    my ($self, $key, $flight, $ok, $value) = @_;
    return unless $flight;
    my $flights = $self->_hidden->{flights};
    delete $flights->{$key} if $flights->{$key} && $flights->{$key} == $flight;
    return $ok ? $flight->resolve($value) : $flight->reject($value);
}

# Whether a value reads as an address's text: a string, or an object that prints
# as one. Any other reference would be sent under the name Perl prints for it.
sub _is_text {
    my ($value) = @_;
    return !ref $value || defined overload::Method($value, '""');
}

# The cache and flight key of an address and the agent sent with it. A NUL can
# be in neither an address the API answers nor a header, so no pair reads as
# another.
sub _key {
    my ($ip, $agent) = @_;
    return defined $agent ? "$ip\0$agent" : $ip;
}

# The user agent a call sends: undef for none, an empty one included, as the API
# reads `user_agent=`. One longer than the spec's 1024 characters is sent whole,
# since the API cuts it there and answers.
sub _agent {
    my ($method, $agent) = @_;
    return undef unless defined $agent;
    Carp::croak("VPNDetection::$method: user_agent must be a string") if ref $agent;
    return length $agent ? "$agent" : undef;
}

# The query a lookup sends its agent in. Mojo percent-encodes every byte but
# letters, digits and `*-._`, a `+` included, and writes a space as `+`.
sub _agent_query {
    my ($agent) = @_;
    return defined $agent ? (user_agent => $agent) : ();
}

# The address our edge observed this client calling from. Deliberately not
# cached: the cache is keyed by address, and which address this is IS the
# question.
sub my_ip {
    my $self = shift;
    $self->_assert_blocking_ok('my_ip');
    return $self->_wait($self->my_ip_p(@_));
}

sub my_ip_p {
    my ($self, %options) = @_;
    $self->_check_options('my_ip', \%options, 'retries', 'timeout', 'user_agent');

    my $url = $self->_url('/myip', _agent_query(_agent('my_ip', $options{user_agent})));
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};
    return $self->_retry_p($retries, sub { $self->_json_p($url, undef, $options{timeout}, undef, $LOOKUP) })
        ->then(sub { _answer_p(VPNDetection::Result->from_wire(shift)) });
}

# What this key is entitled to and what it has spent. Deliberately not cached:
# the whole point is the number, and a cached one is wrong within seconds.
sub my_entitlement {
    my $self = shift;
    $self->_assert_blocking_ok('my_entitlement');
    return $self->_wait($self->my_entitlement_p(@_));
}

sub my_entitlement_p {
    my ($self, %options) = @_;
    $self->_check_options('my_entitlement', \%options, 'retries', 'timeout');

    my $url = $self->_url('/api/v1/entitlement');
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};
    return $self->_retry_p($retries, sub { $self->_json_p($url, undef, $options{timeout}, undef, $ENTITLEMENT) });
}

# Classify many addresses concurrently, keyed by address rather than positional,
# so duplicates collapse to one request and the caller never lines two lists up.
sub lookup_batch {
    my $self = shift;
    $self->_assert_blocking_ok('lookup_batch');
    return $self->_wait($self->lookup_batch_p(@_));
}

sub lookup_batch_p {
    my ($self, $ips, %options) = @_;
    Carp::croak('lookup_batch: expected an array reference of addresses')
        if ref $ips ne 'ARRAY';
    $self->_check_options('lookup_batch', \%options, 'retries', 'concurrency', 'timeout', 'user_agents');
    my $wanted = $options{user_agents};
    Carp::croak('VPNDetection::lookup_batch: user_agents must be a hash reference of address to agent')
        if defined $wanted && ref $wanted ne 'HASH';

    my $limit = defined $options{concurrency} ? $options{concurrency} : $self->{concurrency};
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};

    # Bogons are answered locally and cached answers are reused; everything else
    # goes to the batch endpoint in chunks of up to 1000 addresses and 3 MB of
    # body, with at most `limit` chunks in flight. Keyed by address rather than positional, so
    # duplicates in the input collapse to a single entry and the caller never has
    # to line two lists up.
    # An IPv4-mapped address is sent as the address it carries, and any other
    # IPv6 address in its canonical text, once however many of its spellings
    # were asked, and answered under each one asked.
    my @asked = grep { defined && length } @$ips;
    Carp::croak('lookup_batch: expected an IP address') if grep { !_is_text($_) } @asked;
    @asked = map {"$_"} @asked;
    # Each address's agent, keyed by the address as sent: where two spellings of
    # one address carry different agents, the first listed is sent.
    my %agents;
    for my $ip (@asked) {
        my $agent = _agent('lookup_batch', $wanted ? $wanted->{$ip} : undef);
        $agents{ VPNDetection::Bogon::wire($ip) } //= $agent if defined $agent;
    }
    my %seen;
    my @unique = grep { !$seen{$_}++ } map { VPNDetection::Bogon::wire($_) } @asked;
    my %answers;
    my @pending;
    my %joined;
    for my $ip (@unique) {
        if (VPNDetection::Bogon::is_bogon($ip)) {
            $answers{$ip} = VPNDetection::Bogon::bogon_result($ip);
            next;
        }
        # Text that is no address is still sent, for the API's error under it,
        # but never touches the cache or the flights: `8.8.8.8\0curl` is the key
        # of 8.8.8.8 asked with the agent `curl`.
        if (!VPNDetection::Bogon::is_address($ip)) {
            push @pending, $ip;
            next;
        }
        my $key = _key($ip, $agents{$ip});
        my $hit = $self->{cache} ? $self->{cache}->get($key) : undef;
        if ($hit) {
            $answers{$ip} = _capped($hit) || $hit;
            next;
        }
        # Already in flight with the same agent, for a lookup or another batch:
        # this batch takes that request's answer rather than sending it again.
        if ($self->{cache} && $self->_hidden->{flights}{$key}) {
            $joined{$ip} = $self->_hidden->{flights}{$key};
            next;
        }
        push @pending, $ip;
    }
    # Boarded before any chunk is built, so a lookup of one of these arriving
    # meanwhile waits for this batch's answer.
    my %boarded = map { ($_ => $self->_board(_key($_, $agents{$_}))) }
        grep { VPNDetection::Bogon::is_address($_) } @pending;
    my @queue = _batch_chunks(\@pending, \%agents);

    my $batch = {
        queue => \@queue, answers => \%answers, active => 0, limit => $limit,
        retries => $retries, timeout => $options{timeout}, promise => Mojo::Promise->new,
        boarded => \%boarded, agents => \%agents,
    };
    $self->_dispatch($batch);
    my $done = %joined ? Mojo::Promise->all(
        $batch->{promise},
        map {
            my $ip = $_;
            $joined{$ip}->then(
                sub { $answers{$ip} = shift },
                sub { $answers{$ip} = VPNDetection::Error->wrap(shift) },
            );
        } sort keys %joined,
    ) : $batch->{promise};
    return $done->then(sub {
        return { map { ($_ => $answers{ VPNDetection::Bogon::wire($_) }) } @asked };
    });
}

# The requests a batch is sent in, each of at most BATCH_MAX addresses and a body
# the API reads, so over-long lines never take the others down with them. One too
# long on its own is sent alone, and the API's 413 is its error. Measured entry by
# entry, since many enormous lines together are more than need be held at once.
sub _batch_chunks {
    my ($ips, $agents) = @_;
    my (@chunks, @chunk);
    my $bytes = length BATCH_ENVELOPE;
    for my $ip (@$ips) {
        my $agent = $agents->{$ip};
        # Its text and a comma in `ips`, and the text again beside its agent in `user_agents`.
        my $text = _json_size($ip);
        my $entry = $text + 1 + (defined $agent ? $text + _json_size($agent) + 2 : 0);
        if (@chunk == BATCH_MAX || (@chunk && $bytes + $entry > BATCH_MAX_BYTES)) {
            push @chunks, [splice @chunk];
            $bytes = length BATCH_ENVELOPE;
        }
        push @chunk, $ip;
        $bytes += $entry;
    }
    push @chunks, \@chunk if @chunk;
    return @chunks;
}

# A string as a request's body writes it: what has no UTF-8 form, a lone surrogate
# say, is U+FFFD, as in a single lookup. Cpanel::JSON::XS, which Mojo::JSON uses
# when it is installed, dies on one instead.
sub _written {
    my ($text) = @_;
    return Mojo::Util::decode('UTF-8', Mojo::Util::encode('UTF-8', $text));
}

# The bytes a string takes in a request's body, by the encoder that writes it. One
# longer than any body is not encoded, and one the encoder dies on is counted at
# its longest: sizing a batch must not fail it.
sub _json_size {
    my ($text) = @_;
    return length $text if length $text > BATCH_MAX_BYTES;
    return eval { length Mojo::JSON::encode_json($text) } // 6 * length($text) + 2;
}

# The licensed dataset downloads. Built per call rather than held, so the client
# and its sub-API never form a reference cycle.
sub database {
    my ($self) = @_;
    return VPNDetection::Database->_new($self);
}

# The OAuth sign-in, built per call for the same reason.
sub oauth {
    my ($self) = @_;
    return VPNDetection::Oauth->_new($self);
}

# Keeps exactly `limit` chunks in flight: every answer starts the next one, so a
# per-call concurrency is a real ceiling rather than an option that was accepted
# and ignored. A failing address carries its error as its value, so one bad
# entry cannot lose the rest of the answers: the API reports a per-entry failure
# with the status the single lookup would have answered, and a chunk that fails
# as a whole marks every address in it.
sub _dispatch {
    my ($self, $batch) = @_;
    if (!@{$batch->{queue}} && !$batch->{active}) {
        $batch->{promise}->resolve($batch->{answers});
        return;
    }
    while ($batch->{active} < $batch->{limit} && @{$batch->{queue}}) {
        my $chunk = shift @{$batch->{queue}};
        $batch->{active}++;
        $self->_lookup_chunk_p($chunk, $batch->{agents}, $batch->{retries}, $batch->{timeout})->then(sub {
            my $answers = shift;
            for my $ip (keys %$answers) {
                my $answer = $answers->{$ip};
                $batch->{answers}{$ip} = $answer;
                my $failed = Scalar::Util::blessed($answer) && $answer->isa('VPNDetection::Error');
                $self->_land(_key($ip, $batch->{agents}{$ip}), $batch->{boarded}{$ip}, !$failed, $answer);
            }
            $self->_settled($batch);
        });
    }
}

# One POST /batch, mapped back onto the addresses it was asked about. A
# chunk-level failure - the call refused, the transport failing, the retries
# exhausted - becomes every address's error, exactly as it would have been had
# each been looked up alone. Never rejects: the failure is the value.
sub _lookup_chunk_p {
    my ($self, $chunk, $agents, $retries, $timeout) = @_;
    my $url = $self->_url('/batch');
    # Each address as the body writes it, which is what its answer comes under.
    my %as = map { ($_ => _written($_)) } @$chunk;
    # Sent only when an address of this chunk carries an agent, never as {}.
    my %sent = map { ($as{$_} => _written($agents->{$_})) } grep { defined $agents->{$_} } @$chunk;
    my $body = { ips => [@as{@$chunk}], %sent ? (user_agents => \%sent) : () };
    # Anything that dies before the request is under way is the chunk's error, as a
    # failed request is, or every later lookup of its addresses would wait forever.
    my $answered = eval {
        $self->_retry_p($retries, sub { $self->_json_p($url, $body, $timeout, undef, $BATCH) });
    } // Mojo::Promise->reject($@);
    return $answered->then(
        sub {
            my $body = shift;
            my $results = $body->{results};
            my $errors = $body->{errors};
            my %answers;
            # An entry is judged alone: one that is not an answer is that
            # address's error, and the rest of the chunk keeps its answers.
            for my $ip (@$chunk) {
                my ($found, $refused) = ($results->{ $as{$ip} }, $errors->{ $as{$ip} });
                if (defined $found && !defined _nonconforming($LOOKUP, $found, [])) {
                    my $result = VPNDetection::Result->from_wire($found);
                    # Not kept for an address written as other text, which two asked can share.
                    $self->{cache}->set(_key($ip, $agents->{$ip}), $result)
                        if $self->{cache} && VPNDetection::Bogon::is_address($ip) && $as{$ip} eq $ip;
                    # A capped entry is its error, as a failing address's is, and
                    # the batch returns with the others answered.
                    $answers{$ip} = _capped($result) || $result;
                }
                elsif (defined $refused && !defined _nonconforming($BATCH_ERROR, $refused, [])) {
                    $answers{$ip} = VPNDetection::Error->from_entry($refused->{status}, $refused->{error});
                }
                else {
                    $answers{$ip} = VPNDetection::Error->new(
                        kind => 'server_error', status => 200,
                        message => "the batch answer did not include $ip",
                    );
                }
            }
            return \%answers;
        },
        sub {
            my $error = VPNDetection::Error->wrap(shift);
            return { map { $_ => $error } @$chunk };
        },
    );
}

# Releasing the slot happens in the SAME handler that records the answer. A
# second `then` would leave a gap in which a dying handler strands the slot, and
# a batch that never releases one never finishes.
sub _settled {
    my ($self, $batch) = @_;
    $batch->{active}--;
    $self->_dispatch($batch);
}

# Recurses through $self rather than through a self-referential closure, which
# in Perl would be a reference cycle the interpreter never collects. $may_retry,
# when given, can veto a retry the error alone would allow; $tries counts the
# retries already made.
sub _retry_p {
    my ($self, $left, $attempt, $may_retry, $tries) = @_;
    $tries //= 0;
    return $attempt->()->catch(sub {
        my $error = VPNDetection::Error->wrap(shift);
        die $error if $left <= 0 || !$error->retryable || ($may_retry && !$may_retry->());
        # The wait is a TIMER, never a sleep: this promise shares an event loop
        # with every other request in the batch, and sleeping here would stall
        # all of them.
        return Mojo::Promise->timer(_retry_delay($error->retry_after, $tries))
            ->then(sub { $self->_retry_p($left - 1, $attempt, $may_retry, $tries + 1) });
    });
}

# The server's Retry-After when it gave a usable one, otherwise the backoff:
# 250 ms, doubling per retry, capped from the seventh. A Retry-After past
# LONGEST_WAIT is waited out on the backoff too, still rate_limited, rather than
# holding the call for as long as any server asks.
sub _retry_delay {
    my ($retry_after, $tries) = @_;
    return $retry_after
        if defined $retry_after && $retry_after > 0 && $retry_after <= LONGEST_WAIT;
    return BACKOFF_BASE * 2**($tries < 6 ? $tries : 6);
}

# $timeout is the call's own bound, or undef for the client's. $member, when
# given, is the one member of the answer the call returns; $shape is what the
# whole answer must be (see _nonconforming), members the call never reads
# included. An answer that is
# not fails inside the attempt as a retried server_error, like any other 2xx that
# cannot be read, rather than reaching the caller: through 3.8.0 a lookup's
# `"is_hosting": "yes"`, a version of "3" and a list entry of null came back as
# served, and `{}` as a lookup's answer.
sub _json_p {
    my ($self, $url, $body, $timeout, $member, $shape) = @_;
    my $sent = defined $body ? $self->_post_p($url, $body, $timeout) : $self->_get_p($url, $timeout);
    return $sent->then(sub {
        my $res = shift->res;
        die VPNDetection::Error->from_response($res->code, $res->headers, $res->json)
            unless $res->is_success;
        my $decoded = $res->json;
        my $unreadable = sub {
            die VPNDetection::Error->new(kind => 'server_error', status => $res->code, message => shift);
        };
        $unreadable->('the API did not answer with a JSON object') unless ref $decoded eq 'HASH';
        return $decoded unless $shape;
        my $wrong = _nonconforming($shape, $decoded, []);
        $unreadable->($wrong) if defined $wrong;
        return defined $member ? $decoded->{$member} : $decoded;
    });
}

# undef when the value has the shape, else what the API answered wrong, naming
# the member by its path. A string is told from a number by the scalar Mojo::JSON
# decoded it into, as VPNDetection::Oauth does, since nothing else in Perl tells
# `"7"` from `7`. No list entry or map value may be null, bar a batch entry.
sub _nonconforming {
    my ($shape, $value, $at, $no_nulls) = @_;
    my ($kind, $inner, $marked) = @$shape;
    $no_nulls ||= $marked;
    my $wrong = sub { 'the API answered ' . (@$at ? join('.', @$at) : 'the answer') . ' of the wrong type' };
    # A batch entry, a null one included, is judged by _lookup_chunk_p.
    return undef if $kind eq 'any';
    return $wrong->() unless defined $value;
    if ($kind eq 'string') {
        return VPNDetection::Oauth::_is_string($value) ? undef : $wrong->();
    }
    if ($kind eq 'date' || $kind eq 'date-time') {
        return VPNDetection::Oauth::_is_string($value) && _is_rfc3339($kind, $value) ? undef
            : 'the API answered ' . join('.', @$at) . ' that is no RFC 3339 ' . $kind;
    }
    if ($kind eq 'integer') {
        return !ref $value && !VPNDetection::Oauth::_is_string($value) && $value =~ /\A-?[0-9]+\z/
            ? undef : $wrong->();
    }
    if ($kind eq 'number') {
        return !ref $value && !VPNDetection::Oauth::_is_string($value)
            && Scalar::Util::looks_like_number($value) ? undef : $wrong->();
    }
    if ($kind eq 'boolean') {
        return Scalar::Util::blessed($value) && $value->isa('JSON::PP::Boolean') ? undef : $wrong->();
    }
    if ($kind eq 'object') {
        return ref $value eq 'HASH' ? undef : $wrong->();
    }
    if ($kind eq 'list') {
        return $wrong->() unless ref $value eq 'ARRAY';
        for my $i (0 .. $#$value) {
            my $w = _nonconforming($inner, $value->[$i], [@$at, $i], $no_nulls);
            return $w if defined $w;
        }
        return undef;
    }
    if ($kind eq 'map_of') {
        return $wrong->() unless ref $value eq 'HASH';
        for my $key (sort keys %$value) {
            my $w = _nonconforming($inner, $value->{$key}, [@$at, $key], $no_nulls);
            return $w if defined $w;
        }
        return undef;
    }
    return $wrong->() unless ref $value eq 'HASH';
    for my $field (@$inner) {
        my ($name, $member_shape, $required) = @$field;
        if (!defined $value->{$name}) {
            my $there = exists $value->{$name};
            my $refused = $no_nulls && $there ? 1
                : !$required ? 0
                : $required == VPNDetection::Database::SENT ? !$there
                : 1;
            return 'the API answered with no ' . join('.', @$at, $name) if $refused;
            next;
        }
        my $w = _nonconforming($member_shape, $value->{$name}, [@$at, $name], $no_nulls);
        return $w if defined $w;
    }
    return undef;
}

# RFC 3339's `full-date`, or its `date-time` with the `T` and `Z` in either case,
# an hour below 24, a minute and second below 60 and an offset of at most 23:59,
# on a day its month has. ASCII digits and `\z`, since Perl's `\d` takes any
# script's digits and `$` a trailing newline.
my $FULL_DATE = qr/\A([0-9]{4})-([0-9]{2})-([0-9]{2})\z/;
my $DATE_TIME = qr/\A([0-9]{4})-([0-9]{2})-([0-9]{2})[Tt]([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.[0-9]+)?
    (?:[Zz]|[+-]([0-9]{2}):([0-9]{2}))\z/x;

sub _is_rfc3339 {
    my ($kind, $value) = @_;
    if ($kind eq 'date') {
        my @date = $value =~ $FULL_DATE or return 0;
        return _is_day(@date);
    }
    my ($year, $month, $day, $hour, $minute, $second, $off_hour, $off_minute) = $value =~ $DATE_TIME
        or return 0;
    return _is_day($year, $month, $day) && $hour < 24 && $minute < 60 && $second < 60
        && (!defined $off_hour || ($off_hour < 24 && $off_minute < 60));
}

sub _is_day {
    my ($year, $month, $day) = @_;
    return 0 if $month < 1 || $month > 12 || $day < 1;
    my $leap = ($year % 4 == 0 && $year % 100 != 0) || $year % 400 == 0;
    return $day <= (31, $leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)[$month - 1];
}

sub _get_p {
    my ($self, $url, $timeout) = @_;
    return $self->_bounded_p($self->_hidden->{ua}->build_tx(GET => $url => $self->_headers), $timeout);
}

# The one request with a body: the batch. Mojo encodes the JSON and sets the
# content type.
sub _post_p {
    my ($self, $url, $body, $timeout) = @_;
    my $tx = $self->_hidden->{ua}->build_tx(POST => $url => $self->_headers => json => $body);
    return $self->_bounded_p($tx, $timeout);
}

# _start_p for a request whose answer is read as JSON, held to MAX_ANSWER bytes.
# From Mojolicious 9.55 the limit counts a gzipped answer's inflated bytes, and
# Mojo's own is 2 GiB. Set on the transaction, since the agent's max_response_size
# would reach the dataset transfer too; a lower one from the environment or the
# caller's agent stays.
sub _bounded_p {
    my ($self, $tx, $timeout) = @_;
    my $held = $tx->res->max_message_size;
    $tx->res->max_message_size(MAX_ANSWER) unless $held && $held < MAX_ANSWER;
    return $self->_start_p($tx, $timeout)->catch(sub {
        my $error = shift;
        my $limit = $tx->res->error;
        die $error unless $limit && ($limit->{message} // '') eq 'Maximum message size exceeded';
        # An answer the client refuses to read is unreadable like any other, so
        # it is retried like one.
        die VPNDetection::Error->new(
            kind => 'server_error', status => $tx->res->code,
            message => "the API's answer is larger than " . $tx->res->max_message_size
                . ' bytes, counting its inflated size',
        );
    });
}

# One dataset transfer. Every chunk is handed to $on_chunk and none is kept, so a
# body costs the same in memory however large it is. Resolves with the number of
# bytes handed over.
sub _stream_p {
    my ($self, $url, $on_chunk) = @_;
    # Built here rather than through _get_p, which is the only place the API key
    # is ever attached: the presigned link authorizes itself, so carrying the key
    # would hand it to a host with no business holding it.
    my $tx = $self->_hidden->{ua}->build_tx(GET => $url);

    # Mojo asks for gzip on every request it builds. A dataset file is already
    # compressed, so the only thing that would buy is a Content-Length counting
    # bytes that never reach the sink, and that length is the only evidence the
    # transfer arrived whole.
    $tx->req->headers->remove('Accept-Encoding');
    # Mojo aborts a response past max_message_size, counting every byte it parses
    # whether or not it keeps any of them. The default is 2 GiB, which the
    # catalog is already within an order of magnitude of, and
    # MOJO_MAX_MESSAGE_SIZE lowers it for every response in the process, on a
    # machine whose environment we do not own.
    $tx->res->max_message_size(0);

    my $received = 0;
    my $stopped;
    # Unsubscribing Mojo's own reader is what stops the body being collected into
    # the message. The subscriber hangs off the transaction, so holding the
    # transaction strongly inside it would be a cycle the interpreter never
    # collects; the user agent keeps it alive for as long as bytes are arriving.
    my $weak = $tx;
    Scalar::Util::weaken($weak);
    $tx->res->content->unsubscribe('read')->on(read => sub {
        my (undef, $bytes) = @_;
        # An error body is neither written out nor held: the status is what
        # separates a lapsed link from a refused one, and nothing bounds the size
        # of what a storage host puts in the body of a refusal.
        return if defined $stopped || !($weak && ($weak->res->code || 0) == 200);
        $received += length $bytes;
        return if eval { $on_chunk->($bytes); 1 };
        # A die out of here is only warned about by Mojo's reactor, and the
        # transfer then ends, late, as a network error that does not name the
        # cause. So it is kept for the call to fail with, and the connection
        # closed.
        $stopped = $@;
        Mojo::IOLoop->next_tick(sub {
            my $stream = $weak && !$weak->is_finished && Mojo::IOLoop->stream($weak->connection);
            $stream->close if $stream;
        });
    });

    return $self->_start_p($tx, 0)->then(sub {
        die $stopped if defined $stopped;
        my $res = shift->res;
        # A 2xx that is not the file, a 204 say, is the server failing, as an
        # unreadable answer is, so it is retried like a 5xx.
        die VPNDetection::Error->new(
            kind => 'server_error', status => $res->code,
            message => 'object storage answered the download link with status ' . $res->code . ', not the file',
        ) if $res->is_success && $res->code != 200;
        die VPNDetection::Error->from_response($res->code, $res->headers, {
            error => 'object storage refused the download link with status ' . $res->code,
        }) unless $res->code == 200;

        # Before Mojolicious 9.54 a body that stops early reaches Perl as an
        # ordinary end of stream: the status was 200 and Mojo reports no error,
        # so without this a half transfer is a short file nobody notices.
        my $short = _short_transfer($res, $received);
        die $short if $short;
        return $received;
    }, sub {
        my $error = shift;
        die $stopped if defined $stopped;
        # From 9.54 the same body rejects as `Premature connection close`, which
        # says nothing of how far it got, so the lengths are added to it.
        my $short = _short_transfer($tx->res, $received, $error);
        die $short // $error;
    });
}

# The error for a 200 whose body stopped short of the length it declared, or
# undef when it did not. $cause is what Mojo rejected it with, when it did.
sub _short_transfer {
    my ($res, $received, $cause) = @_;
    my $declared = $res->headers->content_length;
    return undef
        unless ($res->code || 0) == 200 && defined $declared && length $declared && $declared != $received;
    my $message = "the transfer ended after $received of $declared bytes";
    $message .= ': ' . (ref $cause ? $cause->message : $cause) if defined $cause;
    return VPNDetection::Error->new(kind => 'network', message => $message);
}

# request_timeout bounds the WHOLE response and Mojo::UserAgent has no
# per-transaction form of it, yet a call may bring its own bound and a transfer
# must have none (0): 30 seconds is right for a lookup and wrong for a gigabyte.
# So it is set only across the hand-over, where start_p arms the timer
# synchronously - and set EXPLICITLY each time, because Mojo runs a loop tick
# inside start_p when the loop is idle, and a retry started in that tick would
# otherwise inherit this call's bound.
#
# A rejection is a plain string when the request never got far enough to have a
# status, which is exactly the transport failure the retry rule treats as worth
# another attempt.
sub _start_p {
    my ($self, $tx, $timeout) = @_;
    my $ua = $self->_hidden->{ua};
    my $bound = $ua->request_timeout;
    # A number, for the reason new gives: a per-call '0.0' is otherwise a timer
    # that fires at once.
    my $limit = defined $timeout ? 0 + $timeout : $self->{timeout};
    my $watch = _bound_tunnel($ua, $tx, $limit);
    $ua->request_timeout($limit);
    my $promise = eval { $ua->start_p($tx) };
    my $failed = $@;
    $ua->request_timeout($bound);
    $ua->unsubscribe(start => $watch);
    die VPNDetection::Error->wrap($failed) unless $promise;
    return $promise->catch(sub {
        die VPNDetection::Error->new(kind => 'network', message => "$_[0]");
    });
}

# From Mojolicious 9.56 a request sent through an HTTPS proxy is given a second
# time limit once the proxy has answered CONNECT, taken from the agent's
# request_timeout, which _start_p has put back by then: a transfer was cut off at
# the client's timeout, and a call's own was replaced by it. Mojo has no public
# way to set that limit, so on the tick after CONNECT finishes, and before the TLS
# handshake ends, the timer of this request's connection is replaced, where Mojo
# keeps it, by one ending at the call's own deadline, or by none. Should Mojo move
# it, nothing is done. Returns the handler to unsubscribe once the request is
# handed over, which is when its CONNECT has started.
sub _bound_tunnel {
    my ($ua, $tx, $limit) = @_;
    my $deadline = Mojo::Util::steady_time() + $limit;
    Scalar::Util::weaken($ua);
    Scalar::Util::weaken($tx);
    my $rebound = sub {
        return unless $ua && $tx && ref $ua->{connections} eq 'HASH';
        for my $id (keys %{ $ua->{connections} }) {
            my $held = $ua->{connections}{$id};
            next unless ref $held eq 'HASH' && $held->{ioloop} && ref $held->{tx} && $held->{tx} == $tx;
            $held->{ioloop}->remove(delete $held->{timeout}) if $held->{timeout};
            next unless $limit;
            my $left = $deadline - Mojo::Util::steady_time();
            $held->{timeout} = $held->{ioloop}->timer(($left > 0 ? $left : 0) => sub {
                $ua->_error($id, 'Request timeout') if $ua;
            });
        }
    };
    return $ua->on(start => sub {
        my (undef, $started) = @_;
        return unless uc $started->req->method eq 'CONNECT';
        $started->on(finish => sub { Mojo::IOLoop->next_tick($rebound) });
    });
}

sub _hidden {
    my ($self) = @_;
    return $self->{hidden}->value;
}

sub _headers {
    my ($self) = @_;
    my $api_key = $self->_hidden->{api_key};
    my %headers = (Accept => 'application/json');
    # One scheme, though the API offers three. Sending the same key as a bearer
    # token, a header and a query parameter at once is three times the exposure
    # for one credential, and query strings end up in logs. A blank key is none
    # at all (see new).
    $headers{Authorization} = "Bearer $api_key" if defined $api_key;
    return \%headers;
}

sub _url {
    my ($self, $path, %query) = @_;
    my $url = Mojo::URL->new($self->_hidden->{base_url} . $path);
    $url->query(%query) if %query;
    return $url;
}

sub _wait {
    my ($self, $promise) = @_;
    my ($value, $error, $failed);
    $promise->then(sub { $value = shift }, sub { ($error, $failed) = (shift, 1) })->wait;
    die $error if $failed;
    return $value;
}

# Checked BEFORE the promise is built, not after: Mojo::UserAgent starts a
# transaction as soon as it is created, so croaking later would still have spent
# a request from the caller's quota.
sub _assert_blocking_ok {
    my ($self, $method) = @_;
    return unless Mojo::IOLoop->is_running;
    Carp::croak(
        "VPNDetection::$method cannot block inside a running Mojo::IOLoop; "
        . "call ${method}_p instead, which returns a Mojo::Promise"
    );
}

sub _check_options {
    my ($self, $method, $options, @allowed) = @_;
    my %allowed = map { $_ => 1 } @allowed;
    my @unknown = grep { !$allowed{$_} } keys %$options;
    Carp::croak("VPNDetection::$method: unknown option(s): " . _names(@unknown)) if @unknown;
    # A negative or non-numeric bound would fire at once and fail the very call
    # it was meant to protect.
    my $timeout = $options->{timeout};
    Carp::croak("VPNDetection::$method: timeout must be a number of seconds, 0 or more")
        if defined $timeout && !(Scalar::Util::looks_like_number($timeout) && $timeout >= 0);
    Carp::croak("VPNDetection::$method: retries must be a whole number, 0 or more")
        if defined $options->{retries} && !_is_count($options->{retries}, 0);
    Carp::croak("VPNDetection::$method: concurrency must be a whole number, 1 or more")
        if defined $options->{concurrency} && !_is_count($options->{concurrency}, 1);
}

# Unknown options as a refusal names them. Only what reads as a name is repeated: a
# value passed without one, an API key among them, lands where a name goes.
sub _names {
    return join ' ', map { /\A[A-Za-z_]{1,32}\z/ ? $_ : '(not an option name)' } sort @_;
}

# A whole number from $least, or Inf for no limit. NaN compares false with
# anything, so a NaN count retried a failing call for good and a NaN concurrency
# put no chunk in flight, spinning the loop forever; a word reads as 0, and 1.5
# as two retries.
sub _is_count {
    my ($n, $least) = @_;
    return !ref $n && Scalar::Util::looks_like_number($n) && $n >= $least && $n == int $n;
}

sub _base_url {
    my ($url) = @_;
    $url = DEFAULT_BASE_URL unless defined $url && length $url;
    $url =~ s{/+\z}{};
    return $url;
}

# Whether a string is a whole http or https URL, with a host. A port past 65535 is
# refused, since a connection is made to that number modulo 65536, and one in
# another script's digits, which Mojo::URL reads as a port and Perl compares as 0.
sub _is_web_url {
    my $url = Mojo::URL->new(shift);
    my $port = $url->port // '';
    return $url->protocol =~ /\Ahttps?\z/ && length($url->host // '')
        && $port =~ /\A[0-9]*\z/ && ($port || 0) <= 65535 ? 1 : 0;
}

# Whether a base URL holds an `@` that may belong to a password. A `/`, `\`, `?` or
# `#` written as itself there ends the host early: `https://alice:123/456@host`
# names the host `alice`, and the API key would go there. So no `@` is taken after
# the host, nor one left in what names it, as `bob:p@ss@host` leaves.
sub _is_misread_login {
    my ($base) = @_;
    return 1 if $base =~ m{\A(?:https?|http\+unix)://[^/\\?#]*[/\\?#].*\@}is;
    return 0 unless index($base, '@') >= 0 && $base =~ m{\Ahttps?://}i;
    my $host = Mojo::URL->new($base)->host // '';
    # Only a whole bracketed address has colons of its own: a `[` in a password
    # can open a host too.
    return $host =~ /\@/ || ($host =~ /:/ && $host !~ /\A\[[^\[\]]*\]\z/) ? 1 : 0;
}

# Whether a base URL or a link is a path, the empty one that `/` trims to
# included, which only an application inside the user agent serves.
sub _is_path {
    my ($url) = @_;
    return $url =~ m{\A(?:/(?!/)|\z)} ? 1 : 0;
}

# What a dump of the client must not show: the API key, the base URL with any
# login in it, and the user agent, whose connections hold each request under way
# with its Authorization header. They are held in a closure, which Data::Dumper
# writes as `sub { "DUMMY" }`, or as its source with Deparse on, and never as its
# value. Threads and Clone copy a closure as it is; Storable, which cannot, takes
# what it holds and closes over it again.
package    # not for CPAN's index
    VPNDetection::Hidden {

    sub new {
        my ($class, $value) = @_;
        return bless { read => _close_over($value) }, $class;
    }

    sub _close_over {
        my ($value) = @_;
        return sub { $value };
    }

    sub value {
        my ($self) = @_;
        return $self->{read}->();
    }

    sub STORABLE_freeze {
        my ($self) = @_;
        return ('', [$self->value]);
    }

    sub STORABLE_thaw {
        my ($self, undef, undef, $held) = @_;
        $self->{read} = _close_over($held->[0]);
        return;
    }
}

1;

__END__

=head1 NAME

VPNDetection - the official Perl client for the VPNDetection API

=head1 SYNOPSIS

    use VPNDetection;

    my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY});
    my $result = $client->lookup('45.83.91.1');

    say 'VPN' if $result->is_vpn;

=head1 DESCRIPTION

Classifies an IP address as VPN infrastructure, a residential, datacenter or
mobile proxy, a Tor node, a hosting provider, a CDN or a privacy relay.

Which fields come back is decided by the plan behind your key: a free key
answers the core answer on its organization's quota, and a paid plan answers
more fields. An absent field means "not in your plan" and is B<not> the same as
false; see L<VPNDetection::Result/ABSENT IS NOT FALSE>, which is the one thing to
read before writing an C<if>.

=head1 METHODS

=head2 new

    my $client = VPNDetection->new(%options);

=over 4

=item api_key

Your API key, from the L<console|https://app.vpndetection.io>. A free key
answers the core answer on its organization's quota: C<ip>, C<is_vpn>, the Tor
and relay members, C<is_anycast>, C<hostname>, country-level C<location> and
C<asn>. Past the quota, each lookup raises C<quota_exceeded> until the quota
resets. A paid plan answers more fields, and a batch needs a paid plan. An
empty or blank key sends no C<Authorization> header. The key is trimmed, so one
read from a file with its newline works; a key still holding a control
character, or a character past U+00FF, croaks here.

=item base_url

Defaults to C<https://api.vpndetection.io>. An C<http>, C<https> or
C<http+unix> URL with a host; anything else croaks here. A path, C</> included,
is taken only where an application serves it, C<ua>'s own or a
L<Mojolicious::Lite> one.

A user and password in it are sent as Basic authentication where no API key is,
and are left out of L<VPNDetection::Oauth/authorization_url($client_id, $redirect_uri, $code_challenge, %options)>
and of a dump of the client. Percent-encode a C<@>, C</>, C<\>, C<?> or C<#> in them.
Written as itself one can end the host early, so C<new> croaks on any C<@> after
the host: write one in a path, query or fragment as C<%40>.

=item cache_size

Addresses held in this client's cache, a whole number from 0. Defaults to 10000;
B<0 disables caching>.

=item cache_ttl

How long an answer stays fresh, in seconds, a number from 0. Defaults to 3600; at
0 nothing stays.

=item concurrency

Requests in flight during a batch, a whole number from 1. Defaults to 8, and is
overridable per call.

=item retries

Attempts after a retryable failure, a whole number from 0. Defaults to 2, and is
overridable per call. Each retry waits the server's C<Retry-After> when it sent
one, otherwise a backoff of 250 ms that doubles per retry, up to 16 seconds. A
C<Retry-After> longer than about 24.8 days is waited out on that backoff instead.

=item timeout

Per-request timeout in seconds. Defaults to 30, and is overridable per call. It
bounds each attempt, so a retried call can take longer in total, and it is
lifted for a dataset transfer.

=item ua

Your own L<Mojo::UserAgent>, for a proxy or custom TLS settings. The client sets
C<max_redirects> to 0 on whichever agent it is given: the database download
endpoint answers C<302> and that redirect is the answer, so following it would
pull a multi-gigabyte dataset into memory.

=back

The cache belongs to the client instance and is never shared. Two clients
holding different keys are on different plans and entitled to different fields,
so a shared cache would serve one of them the other's shape.

=head2 lookup

    my $result = $client->lookup($ip, %options);

Returns a L<VPNDetection::Result>, or dies with a L<VPNDetection::Error>.
C<retries> and C<timeout> are the per-call options, as they are on C<my_ip> and
C<my_entitlement>.

C<$ip> is a string, or an object that prints as one. C<undef> or any other
reference croaks, and so does such a reference in C<lookup_batch>'s list. Text
that is no IPv4 or IPv6 address, the empty string included, dies with a
C<bad_request> L<VPNDetection::Error> that has no status, and nothing is sent. A
zone, as in C<fe80::1%eth0>, is taken on an IPv6 address.

C<user_agent> is the C<User-Agent> header of the request you are deciding on:

    my $result = $client->lookup($ip, user_agent => $ua_header);
    ($result->user_agent // {})->{verdict};   # verified, spoofed, unverifiable or not_bot

On a plan that answers it, the answer then carries
L<VPNDetection::Result/user_agent>: the agent it names, and whether this address
bears that out. An empty one is none, and one longer than 1024 characters is sent
whole, since the API reads its first 1024. An answer to an agent is cached apart
from the address's plain answer and from another agent's. A bogon is still
answered locally, with no C<user_agent>.

=head2 my_ip

    my $me = $client->my_ip(%options);

Classifies the address this client is calling from, returning a
L<VPNDetection::Result>. It takes C<retries>, C<timeout> and C<user_agent>, as
C<lookup> does.

The same answer C<lookup> would give for that address, at the same cost against
your organization's quota. The address is the one our edge observed, so a call
made through a proxy or a VPN reports the exit it left through - usually the
point of asking.

Deliberately B<not cached>. The cache is keyed by address, and which address this
is IS the question: a machine that moves between networks would otherwise be told
where it used to be.

=head2 my_entitlement

    my $ent = $client->my_entitlement;
    printf "%d of %d\n", $ent->{usage}{requests}, $ent->{usage}{quota};

What this client's API key is entitled to, and how much of it has been used, as a
hash reference with C<org_id>, C<apikey>, C<plan> and C<usage> keys. Show
C<< $ent->{plan}{name} >> and compare against C<< $ent->{plan}{key} >>: a plan's name
can change, and its key never does.

Named for what it answers rather than C<me>, which sits one letter from C<my_ip>
and means something quite different: one is which address you are calling FROM,
the other is what the key you are calling WITH may spend.

This call needs an API key: without one it dies with an C<unauthorized> error.

Usage counts against your organization's quota, from C<window_start> to
C<window_end>, and it is the same number a lookup is gated on. C<hard_limit> is
where answers stop (on the free plan, the quota); C<undef> means never, the
normal state of a paid plan with no overage cap, which is not the same as a
limit of zero.

Deliberately B<not cached>: the whole point is what has been spent, and a cached
answer is a wrong one within seconds of the next request.

=head2 lookup_batch

    my $answers = $client->lookup_batch(\@ips, %options);

Returns a hash reference keyed by address. Duplicates in C<@ips> collapse to one
request, bogons never reach the network, and an address that failed carries its
L<VPNDetection::Error> as its value instead of failing the batch. C<retries>,
C<concurrency> and C<timeout> are the per-call options, and the timeout bounds
each chunk.

C<user_agents> is a hash reference of address to the C<User-Agent> to send with
it, keyed by the address as it appears in C<@ips>, as C<lookup>'s C<user_agent>
for each one:

    my $answers = $client->lookup_batch(\@ips, user_agents => { '66.249.66.1' => $ua_header });

An address with none, or an empty one, is looked up plainly. Where two spellings
of one IPv4-mapped address carry different agents, the first listed is sent.

One call takes any number of addresses: everything not answered locally goes
out in chunks of up to 1000 addresses and 3 MB, the most one request carries, so
over-long lines in a list never fail the addresses sent with them. The batch
endpoint needs a paid plan: a free-plan key's request of two or more addresses gives each
a C<bad_request> L<VPNDetection::Error> (HTTP 402). A request of one address is
answered as its lookup would be.

Perl hashes have no insertion order, so iterate your own list if order matters:

    for my $ip (@ips) {
        my $answer = $answers->{$ip};
    }

=head2 is_bogon

    $client->is_bogon('10.0.0.1');    # 1

Also exportable, for code with no client to hand:

    use VPNDetection 'is_bogon';
    is_bogon('10.0.0.1');

=head2 database

    my $databases = $client->database->list;

The licensed dataset downloads. See L<VPNDetection::Database>.

=head2 oauth

    my $device = $client->oauth->device_authorization('your-client-id');

Signs a person in with OAuth. The device flow, above, is only for a client
VPNDetection registered, which is handed one of their API keys; any other app
uses the authorization code flow. See L<VPNDetection::Oauth>.

=head1 NON-BLOCKING USE

Every call has a C<_p> twin returning a L<Mojo::Promise>: C<lookup_p>,
C<lookup_batch_p>, and the same on L<VPNDetection::Database> and
L<VPNDetection::Oauth>. The blocking forms
are those promises plus a C<wait>, so nothing is duplicated and both paths retry,
cache and short-circuit identically.

    $client->lookup_p('45.83.91.1')
        ->then(sub { say shift->is_vpn })
        ->catch(sub { warn shift })
        ->wait;

Inside an already running L<Mojo::IOLoop> - a Mojolicious application, say - the
blocking forms cannot work and croak saying so. Use the C<_p> forms there.

=head1 SEE ALSO

L<VPNDetection::Result>, L<VPNDetection::Error>, L<VPNDetection::Database>,
L<VPNDetection::Oauth>.

=head1 LICENSE

MIT. Copyright Mslm Dev.

=cut
