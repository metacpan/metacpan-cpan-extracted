package InternetData;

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
use Storable ();
use overload ();

use InternetData::AsnResult;
use InternetData::Bogon ();
use InternetData::Cache;
use InternetData::Database;
use InternetData::DomainResult;
use InternetData::Error;
use InternetData::Oauth;
use InternetData::Result;

our $VERSION = '2.6.2';
our @EXPORT_OK = ('is_bogon');

use constant DEFAULT_BASE_URL => 'https://api.internetdata.io';

# The most addresses POST /batch takes in one call; a larger batch is sent in
# chunks of this size.
use constant BATCH_MAX => 1000;

# The longest body POST /batch reads: a longer one is refused whole, with a 413.
use constant BATCH_MAX_BYTES => 512 * 1024;

# A batch's body before any address is in it.
use constant BATCH_ENVELOPE => '{"ips":[],"user_agents":{}}';

# The most bytes of a JSON answer the client reads, inflated bytes included: the
# largest the API serves is about 5 MB (an AS announcing 23,000 prefixes), and a
# batch of 1000 full answers about 3.4 MB.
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
# and never sends as null is required, any other may be absent, and every one
# present has the spec's type at every depth. A detail requires no member, so `{}`,
# its answer under a false flag, is one. A `format: date` member, a seen day among
# them, is `date`: RFC 3339's full-date on a day that exists.
# A field's third element is 1 for a member that is required, NULLABLE for one the
# spec lets be null, and InternetData::Database::SENT for one that is both. A shape
# marked NO_NULLS, an address's, an AS's or a domain's answer, refuses a served
# null in any other member at any depth: read as absent, or as false, it would say
# something the API never said. The other shapes read a null in an optional member
# as an absent one.
use constant NULLABLE => 2;
use constant NO_NULLS => 1;

my $CLASS_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name confidence)), [last_seen => ['date']],
]];
# Shared by the three proxy kinds; the API puts `match` on the residential and mobile
# ones only, and may extend its values, so a string.
my $PROXY_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(match provider provider_name)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)),
    (map { [$_ => ['integer']] } qw(hits hits_days_pct providers_num)),
]];
# An ISP proxy's detail: no hit counts, and a confidence the API may extend, so a string.
my $ISPPROXY_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name confidence)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
my $PUBPROXY_DETAIL = [fields => [
    [entry => ['boolean']], [exit => ['boolean']], [protocols => [list => ['string']]],
    [num_ports => ['integer']], [num_proxies => ['integer']],
    [last_seen => ['date']], [last_usable => ['string']],
]];
my $CARRIER_DETAIL = [fields => [map { [$_ => ['string']] } qw(name mcc mnc country confidence)]];
my $SATELLITE_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name orbit segment country)),
    [asn => ['integer']], [confidence => ['string']],
]];
# Whose bot uses the address, what its bots do and whether the operator vouches for it.
my $BOT_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(provider provider_name)),
    (map { [$_ => [list => ['string']]] } qw(agents categories)), [verified => ['boolean']],
    (map { [$_ => ['string']] } qw(identity verified_by confidence)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
# The place the address's range serves. Its point is the one nullable pair in an address's answer: a
# null reads undef, and a string is still refused.
my $PLACE_DETAIL = [fields => [
    (map { [$_ => ['string']] } qw(category name brand city region country iata confidence coord_precision)),
    (map { [$_ => ['number'], NULLABLE] } qw(latitude longitude)),
]];
my $SSH_DETAIL = [fields => [
    [port => ['integer']], (map { [$_ => ['string']] } qw(banner host_key_fp)),
    [session_ok => ['boolean']], (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
my $SMTP_DETAIL = [fields => [
    [port => ['integer']], [banner => ['string']], [session_ok => ['boolean']],
    (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
# Web IP's detail is a list of the web servers found, each one whole.
my $WEB_SERVER = [fields => [
    [port => ['integer'], 1], (map { [$_ => ['boolean'], 1] } qw(tls_ok session_ok)),
    [status_code => ['integer'], 1],
    (map { [$_ => ['string'], 1] } qw(server location title cert_subject_cn cert_subject_o cert_issuer_dn)),
    [cert_browser_trusted => ['boolean'], 1],
    [tls_version => ['string'], 1], (map { [$_ => ['date'], 1] } qw(first_seen last_seen)),
]];
my $DNS_RESOLVER_DETAIL = [fields => [
    [port => ['integer']], [recursion_available => ['boolean']], [rcode => ['integer']],
    [answer_correct => ['boolean']], (map { [$_ => ['date']] } qw(first_seen last_seen)),
]];
my $BITTORRENT_DETAIL = [fields => [
    (map { [$_ => ['boolean']] } qw(verified id_matches_ip)),
    (map { [$_ => ['date']] } qw(first_seen last_seen)), [last_reachable => ['string']],
    (map { [$_ => ['integer']] } qw(days_seen num_ports peak_num_ports)),
    [indexer => ['boolean']], [clients => [list => ['string']]],
]];
# The shared objects, whose members past the required ones are paid.
my $LOCATION = [fields => [
    (map { [$_ => ['string'], 1] } qw(
        continent continent_name country country_name timezone currency_code currency_name
        currency_symbol flag_emoji flag_unicode
    )),
    (map { [$_ => ['string']] } qw(region region_code city postal_code)),
    (map { [$_ => ['number']] } qw(latitude longitude)), [accuracy_radius => ['integer']],
    (map { [$_ => ['string']] } qw(geoname_id dma_code last_changed)),
]];
my $ASN = [fields => [
    [asn => ['integer'], 1], (map { [$_ => ['string'], 1] } qw(name domain prefix country rpki_status)),
    [type => ['string']],
]];
my $COMPANY = [fields => [
    (map { [$_ => ['string'], 1] } qw(name domain)), (map { [$_ => ['string']] } qw(type country)),
]];
my $ABUSE = [fields => [
    [email => ['string'], 1], (map { [$_ => ['string']] } qw(name phone address country network)),
    [validated => ['boolean']], [unvalidated_since => ['string']],
]];
my $WHOIS = [fields => [
    (map { [$_ => ['string'], 1] } qw(id name org country status source domain abuse_email)),
    [asn => ['integer'], 1],
]];
my $RWHOIS = [fields => [map { [$_ => ['string'], 1] } qw(id name country source domain abuse_email)]];
# An address's and an AS's reverse lookup, hosted_domains (deprecated) the same.
my $REVERSE = [fields => [[total => ['integer'], 1], [domains => [list => ['string']]]]];
our $LOOKUP = [fields => [
    [ip => ['string'], 1], [is_bogon => ['boolean'], 1], [is_vpn => ['boolean']],
    (map { [$_ => ['boolean'], 1] } qw(is_tor is_relay)),
    (map { [$_ => ['boolean']] } qw(is_resproxy is_dcproxy is_mobproxy is_pubproxy is_hosting is_cdn)),
    [is_anycast => ['boolean'], 1],
    (map { [$_ => ['boolean']] } qw(
        is_bot is_carrier is_satellite is_ssh is_smtp is_web is_dns_resolver is_bittorrent is_ispproxy is_place
    )),
    [vpn => $CLASS_DETAIL], (map { [$_ => $CLASS_DETAIL, 1] } qw(tor relay)),
    (map { [$_ => $PROXY_DETAIL] } qw(resproxy dcproxy mobproxy)), [pubproxy => $PUBPROXY_DETAIL],
    (map { [$_ => $CLASS_DETAIL] } qw(hosting cdn)), [bot => $BOT_DETAIL], [carrier => $CARRIER_DETAIL],
    [ispproxy => $ISPPROXY_DETAIL], [place => $PLACE_DETAIL],
    [satellite => $SATELLITE_DETAIL], [ssh => $SSH_DETAIL], [smtp => $SMTP_DETAIL],
    [web => [list => $WEB_SERVER]], [dns_resolver => $DNS_RESOLVER_DETAIL], [bittorrent => $BITTORRENT_DETAIL],
    [location => $LOCATION, 1], [asn => $ASN, 1], [company => $COMPANY], [hostname => ['string'], 1],
    [abuse => $ABUSE], [whois => $WHOIS], [rwhois => $RWHOIS],
    [reverse_ip => $REVERSE],
    [hosted_domains => $REVERSE],
    [user_agent => [fields => [map { [$_ => ['string'], 1] } qw(agent kind verdict)]]],
    [cap_reached => ['boolean']],
], NO_NULLS];
my $AS_PREFIX = [fields => [
    [prefix => ['string'], 1], [peer_count => ['integer'], 1],
    [rpki_status => ['string'], 1], [first_seen => ['date'], 1], [country => ['string'], 1],
    [size => ['integer'], 1], [other_origins => [list => ['integer']], 1],
]];
our $ASN_LOOKUP = [fields => [
    [asn => ['integer'], 1], (map { [$_ => ['string'], 1] } qw(name country registry allocated domain)),
    [type => ['string']],
    (map { [$_ => ['integer']] } qw(num_ips num_prefixes4 num_prefixes6 rpki_valid rpki_invalid rpki_not_found)),
    [whois => [map_of => ['string']]], [prefixes => [list => $AS_PREFIX]],
    [rank => ['integer']], [tier1 => ['boolean']],
    (map { (["num_$_" => ['integer']], [$_ => [list => ['integer']]]) } qw(upstreams peers downstreams)),
    [reverse_asn => $REVERSE],
    [hosted_domains => $REVERSE],
    [cap_reached => ['boolean']],
], NO_NULLS];
my $DNS_ADDRESS = [fields => [[ip => ['string'], 1], [last_seen => ['date'], 1]]];
my $DOMAIN_DNS = [fields => [
    (map { [$_ => [list => $DNS_ADDRESS], 1] } qw(a aaaa)),
    [mx => [list => [fields => [
        [priority => ['integer'], 1], [host => ['string'], 1], [last_seen => ['date'], 1],
    ]]], 1],
    [ns => [list => [fields => [[host => ['string'], 1], [last_seen => ['date'], 1]]]], 1],
    [cname => [list => [fields => [[target => ['string'], 1], [last_seen => ['date'], 1]]]], 1],
]];
my $DOMAIN_IP_RANGES = [fields => [
    (map { [$_ => ['string'], 1] } qw(domain redirects_to)), (map { [$_ => ['integer'], 1] } qw(total ipv4)),
    [domains => [list => [fields => [
        [domain => ['string'], 1], (map { [$_ => ['integer'], 1] } qw(total ipv4)),
    ]]]],
    [ranges => [list => [fields => [
        (map { [$_ => ['string'], 1] } qw(range name country)), [domain => ['string']],
    ]]], 1],
]];
# Each address the domain resolves to, with the address answer's asn.
my $DOMAIN_HOST = [fields => [[ip => ['string'], 1], [asn => $ASN, 1]]];
# A domain's reverse IP, and cohosted_domains (deprecated), which is the same.
my $DOMAIN_REVERSE_IP = [fields => [
    [ip => ['string'], 1], [total => ['integer'], 1], [domains => [list => ['string']], 1],
]];
# The registered domains using the domain as their nameserver or their mail server.
my $DOMAIN_REVERSE_LIST = [fields => [[total => ['integer'], 1], [domains => [list => ['string']], 1]]];
my $DOMAIN_COMPANY = [fields => [map { [$_ => ['string'], 1] } qw(name domain type country)]];
my $DOMAIN_WEB = [fields => [
    (map { [$_ => ['string'], 1] } qw(url title description last_seen)),
    [links => [fields => [[total => ['integer'], 1], [hosts => [list => ['string']], 1]]], 1],
]];
# Redirects and backlinks share it.
my $DOMAIN_REFERRERS = [fields => [[total => ['integer'], 1], [domains => [list => ['string']], 1]]];
our $DOMAIN_LOOKUP = [fields => [
    [domain => ['string'], 1], [is_registered => ['boolean'], 1], [is_disposable => ['boolean']],
    (map { [$_ => ['boolean'], 1] } qw(has_a has_aaaa has_mx has_ns has_cname)),
    [dns => $DOMAIN_DNS], [hosting => [list => $DOMAIN_HOST]], [reverse_ip => $DOMAIN_REVERSE_IP],
    [cohosted_domains => $DOMAIN_REVERSE_IP], (map { [$_ => $DOMAIN_REVERSE_LIST] } qw(reverse_ns reverse_mx)),
    [company => $DOMAIN_COMPANY], [ip_ranges => $DOMAIN_IP_RANGES],
    [disposable => [fields => [
        [confidence => ['string']], [providers => [list => ['string']]],
        (map { [$_ => ['date']] } qw(first_seen last_seen)),
    ]]],
    [web => $DOMAIN_WEB], (map { [$_ => $DOMAIN_REFERRERS] } qw(redirects backlinks)),
    [cap_reached => ['boolean']],
], NO_NULLS];
our $BATCH_ERROR = [fields => [[status => ['integer'], 1], [error => ['string'], 1]]];
# Each entry is judged alone, by _lookup_chunk_p.
our $BATCH = [fields => [[results => [map_of => ['any']], 1], [errors => [map_of => ['any']], 1]]];
our $ENTITLEMENT = [fields => [
    [org_id => ['string'], 1],
    [apikey => [fields => [
        [id => ['string'], 1], [expires => ['date-time'], InternetData::Database::SENT],
        [allowed_cidrs => [list => ['string']], 1],
    ]], 1],
    [plan => [fields => [[key => ['string'], 1], [name => ['string'], 1], [tier => ['string'], 1]]], 1],
    [usage => [fields => [
        [requests => ['integer'], 1], [quota => ['integer'], 1],
        [hard_limit => ['integer'], InternetData::Database::SENT],
        [window_start => ['date-time'], 1], [window_end => ['date-time'], 1],
    ]], 1],
]];

sub new {
    my ($class, %args) = @_;
    my @unknown = grep { !$OPTIONS{$_} } keys %args;
    Carp::croak('InternetData->new: unknown option(s): ' . _names(@unknown)) if @unknown;

    my $concurrency = defined $args{concurrency} ? $args{concurrency} : 8;
    my $retries = defined $args{retries} ? $args{retries} : 2;
    my $cache_size = defined $args{cache_size} ? $args{cache_size} : 10_000;
    Carp::croak('InternetData->new: concurrency must be a whole number, 1 or more') unless _is_count($concurrency, 1);
    Carp::croak('InternetData->new: retries must be a whole number, 0 or more') unless _is_count($retries, 0);
    Carp::croak('InternetData->new: cache_size must be a whole number, 0 or more') unless _is_count($cache_size, 0);
    # NaN compares false with any time, so a NaN lifetime never went stale and
    # held every answer for good; a negative or non-numeric one cached nothing.
    my $cache_ttl = defined $args{cache_ttl} ? $args{cache_ttl} : 3600;
    Carp::croak('InternetData->new: cache_ttl must be a number of seconds, 0 or more')
        unless !ref $cache_ttl && Scalar::Util::looks_like_number($cache_ttl) && $cache_ttl >= 0;
    # Mojo arms a negative or non-numeric bound as a timer that fires at once, so
    # every call would fail as a network error after reaching the server.
    my $timeout = defined $args{timeout} ? $args{timeout} : 30;
    Carp::croak('InternetData->new: timeout must be a number of seconds, 0 or more')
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
    Carp::croak('InternetData->new: api_key holds a control character')
        if defined $api_key && $api_key =~ /[\x00-\x1f\x7f]/;
    # Mojo writes a header as bytes, so a character past U+00FF dies in the
    # reactor and every call fails after its whole timeout with nothing sent.
    Carp::croak('InternetData->new: api_key holds a character past U+00FF')
        if defined $api_key && $api_key =~ /[^\x00-\xff]/;

    # Mojo takes a base URL without a scheme and a host for a path of an
    # application inside the user agent: the agent's own, or the one a
    # Mojolicious::Lite process shares. Only a path, `/` included, is meant as one.
    my $ua = $args{ua} || Mojo::UserAgent->new;
    my $base_url = _base_url($args{base_url});
    Carp::croak('InternetData->new: base_url must be an http or https URL')
        unless _is_web_url($base_url) || (_is_path($base_url) && $ua->server->app);
    # A call of such a URL fails or goes to another host, and the sign-in link
    # would carry the password.
    Carp::croak('InternetData->new: base_url holds an @ outside its login, or a login that cannot be read; '
        . q{percent-encode the login's @ / \ ? and #, and write a literal @ as %40}) if _is_misread_login($base_url);
    Carp::croak("InternetData->new: base_url's port must be a number from 1 to 65535")
        if _has_bad_port($base_url);

    my $self = bless {
        # Kept out of a dump's sight (see InternetData::Hidden). The flights are the
        # addresses with a request under way, each a promise its waiters take the
        # answer from (see _board).
        hidden => InternetData::Hidden->new({
            api_key => $api_key, base_url => $base_url, login => _login($base_url), ua => $ua, flights => {},
        }),
        concurrency => 0 + $concurrency,
        retries => 0 + $retries,
        # Held as a number: Mojo tests the bound for truth before arming it, and a
        # string such as '0.0' is true, so it would be a timer that fires at once
        # rather than no bound.
        timeout => 0 + $timeout,
        cache => $cache_size > 0 ? InternetData::Cache->new(max => 0 + $cache_size, ttl => 0 + $cache_ttl) : undef,
    }, $class;

    # Mojo::UserAgent does not follow redirects by default, but MOJO_MAX_REDIRECTS
    # in the environment turns that on for every agent in the process. Setting it
    # here is what stops a download's 302 being chased into a multi-gigabyte
    # transfer, on a machine whose environment we do not own.
    $ua->max_redirects(0);
    $ua->request_timeout($self->{timeout});
    $ua->transactor->name("internetdata-perl/$VERSION");
    return $self;
}

# Both a method and an exportable function, so the address is the LAST argument
# either way: is_bogon($ip) and $client->is_bogon($ip) reach the same code.
sub is_bogon {
    my $ip = pop;
    Carp::croak('is_bogon: expected an IP address') if !defined $ip || !_is_text($ip);
    return InternetData::Bogon::is_bogon("$ip");
}

# What every database says about one address. A bogon is answered locally and
# never reaches the network; everything else is served, then cached for this
# client.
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
    $ip = InternetData::Bogon::wire("$ip");
    # This API answers an AS, a domain or the caller's own address at the same path,
    # so other text is another call: a domain sent here would come back as three
    # retried server_errors. The message leaves the text out, since a visitor may
    # have written it.
    return Mojo::Promise->reject(InternetData::Error->new(
        kind => 'bad_request',
        message => 'not an IP address: look up an AS with lookup_asn, and a domain with lookup_domain',
    )) unless InternetData::Bogon::is_ip($ip);

    # A bogon is never sent, so it carries no user_agent.
    return Mojo::Promise->resolve(InternetData::Bogon::bogon_result($ip))
        if InternetData::Bogon::is_bogon($ip);

    # An answer to an agent is cached and shared on the address and that agent,
    # apart from the address's plain answer and from another agent's.
    my $key = _key($ip, $agent);
    if ($self->{cache}) {
        my $hit = $self->{cache}->get($key);
        return _answer_p(_own($hit)) if $hit;
        # A miss for an address already in flight, for a lookup or a batch,
        # takes that request's answer rather than sending its own.
        my $flying = $self->_hidden->{flights}{$key};
        return $flying->then(sub { _answer_p(_own(shift)) }) if $flying;
    }

    my $flight = $self->_board($key);
    # Escaped as its UTF-8 bytes: url_escape writes a character past U+00FF as its
    # code point, which the server reads as other text.
    my $path = '/' . Mojo::Util::url_escape(Mojo::Util::encode('UTF-8', $ip), '^A-Za-z0-9\-._~:');
    my $url = $self->_url($path, _agent_query($agent));
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};
    # Anything that dies before a request is under way lands the flight too, or
    # every later lookup of the address would wait on it forever.
    my $sent = eval { $self->_retry_p($retries, sub { $self->_json_p($url, undef, $options{timeout}, undef, $LOOKUP) }) };
    if (!$sent) {
        my $error = $@;
        $self->_land($key, $flight, 0, $error);
        die $error;
    }
    return $sent->then(
        sub {
            my $result = InternetData::Result->from_wire(shift);
            # Only a served answer is cached, and before it lands, so a miss
            # after the flight is gone finds it. Errors never are, and bogons
            # never reach this far.
            $self->{cache}->set($key, $result) if $self->{cache};
            $self->_land($key, $flight, 1, $result);
            return _answer_p($self->{cache} ? _own($result) : $result);
        },
        sub {
            my $error = shift;
            $self->_land($key, $flight, 0, $error);
            return Mojo::Promise->reject($error);
        },
    );
}

# A copy of an answer for one caller. An answer holds hashes and lists, so an edit of the
# one the cache holds would reach every later caller of the address. The copy keeps what
# the result and its raw body share. A program may tell Storable not to bless what it
# reads, which would leave a copy with no methods. An error is returned as it is.
sub _own {
    my ($answer) = @_;
    return $answer unless Scalar::Util::blessed($answer) && $answer->isa('InternetData::Result');
    local $Storable::flags = 6;
    return Storable::dclone($answer);
}

# A capped answer, one carrying `cap_reached`, is a failed call: it raises a
# quota_exceeded that holds the answer. The answer is still what the cache keeps and
# the flights carry, so each caller, fresh, cached or joined, raises for itself.
sub _capped {
    my ($answer) = @_;
    return undef unless Scalar::Util::blessed($answer) && $answer->can('cap_reached') && $answer->cap_reached;
    return InternetData::Error->capped($answer);
}

# The answer as a promise: resolved, or rejected when it is capped.
sub _answer_p {
    my ($answer) = @_;
    my $capped = _capped($answer);
    return $capped ? Mojo::Promise->reject($capped) : Mojo::Promise->resolve($answer);
}

# Concurrent misses for one address share ONE request. The first miss boards the
# address, and every miss after it, a batch's included, waits for that request
# instead. The request runs under the options of the call that led it; a failure
# reaches every waiter and is cached for none. Nothing is shared without a cache,
# since every lookup is then served. A Mojo::Promise cannot be canceled, so no
# waiter is ever left behind by a leader that gave up.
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
    Carp::croak("InternetData::$method: user_agent must be a string") if ref $agent;
    return length $agent ? "$agent" : undef;
}

# The query a lookup sends its agent in. Mojo percent-encodes every byte but
# letters, digits and `*-._`, a `+` included, and writes a space as `+`.
sub _agent_query {
    my ($agent) = @_;
    return defined $agent ? (user_agent => $agent) : ();
}

# What every database says about one AS. Not cached and not batched: only an
# address is.
sub lookup_asn {
    my $self = shift;
    $self->_assert_blocking_ok('lookup_asn');
    return $self->_wait($self->lookup_asn_p(@_));
}

sub lookup_asn_p {
    my ($self, $asn, %options) = @_;
    Carp::croak('lookup_asn: expected an AS number') if !defined $asn || !length $asn;
    $self->_check_options('lookup_asn', \%options, 'retries', 'timeout');

    my $url = $self->_url('/asn/' . _path_segment($asn));
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};
    return $self->_retry_p($retries, sub { $self->_json_p($url, undef, $options{timeout}, undef, $ASN_LOOKUP) })
        ->then(sub { _answer_p(InternetData::AsnResult->from_wire(shift)) });
}

# What every database says about one domain, neither cached nor batched.
sub lookup_domain {
    my $self = shift;
    $self->_assert_blocking_ok('lookup_domain');
    return $self->_wait($self->lookup_domain_p(@_));
}

sub lookup_domain_p {
    my ($self, $domain, %options) = @_;
    Carp::croak('lookup_domain: expected a domain') if !defined $domain || !length $domain;
    $self->_check_options('lookup_domain', \%options, 'retries', 'timeout');

    my $url = $self->_url('/domain/' . _path_segment($domain));
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};
    return $self->_retry_p($retries, sub { $self->_json_p($url, undef, $options{timeout}, undef, $DOMAIN_LOOKUP) })
        ->then(sub { _answer_p(InternetData::DomainResult->from_wire(shift)) });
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
        ->then(sub { _answer_p(InternetData::Result->from_wire(shift)) });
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

# Look up many addresses concurrently, keyed by address rather than positional,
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
    Carp::croak('InternetData::lookup_batch: user_agents must be a hash reference of address to agent')
        if defined $wanted && ref $wanted ne 'HASH';

    my $limit = defined $options{concurrency} ? $options{concurrency} : $self->{concurrency};
    my $retries = defined $options{retries} ? $options{retries} : $self->{retries};

    # Bogons are answered locally and cached answers are reused; everything else
    # goes to the batch endpoint in chunks of up to 1000 addresses and 512 KB of
    # body, with at most `limit` chunks in flight. An IPv4-mapped address is sent as the address it
    # carries, and any other IPv6 address in its canonical text, once however many
    # of its spellings were asked, and answered under each one asked.
    my @asked = grep { defined && length } @$ips;
    Carp::croak('lookup_batch: expected an IP address') if grep { !_is_text($_) } @asked;
    @asked = map {"$_"} @asked;
    # Each address's agent, keyed by the address as sent: where two spellings of
    # one address carry different agents, the first listed is sent.
    my %agents;
    for my $ip (@asked) {
        my $agent = _agent('lookup_batch', $wanted ? $wanted->{$ip} : undef);
        $agents{ InternetData::Bogon::wire($ip) } //= $agent if defined $agent;
    }
    my %seen;
    my @unique = grep { !$seen{$_}++ } map { InternetData::Bogon::wire($_) } @asked;
    my %answers;
    my @pending;
    my %joined;
    for my $ip (@unique) {
        if (InternetData::Bogon::is_bogon($ip)) {
            $answers{$ip} = InternetData::Bogon::bogon_result($ip);
            next;
        }
        # Text that is no address is still sent, for the API's error under it, but
        # never touches the cache or the flights: `8.8.8.8\0curl` is the key of
        # 8.8.8.8 asked with the agent `curl`.
        if (!InternetData::Bogon::is_ip($ip)) {
            push @pending, $ip;
            next;
        }
        my $key = _key($ip, $agents{$ip});
        my $hit = $self->{cache} ? $self->{cache}->get($key) : undef;
        if ($hit) {
            $answers{$ip} = $hit;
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
        grep { InternetData::Bogon::is_ip($_) } @pending;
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
                sub { $answers{$ip} = InternetData::Error->wrap(shift) },
            );
        } sort keys %joined,
    ) : $batch->{promise};
    # A capped answer, fresh, cached or joined, is that address's quota_exceeded.
    return $done->then(sub {
        return { map {
            my $answer = $answers{ InternetData::Bogon::wire($_) };
            # The cache and the flights may hold it too.
            $answer = _own($answer) if $self->{cache};
            ($_ => _capped($answer) || $answer);
        } @asked };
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

# The licensed database downloads. Built per call rather than held, so the
# client and its sub-API never form a reference cycle.
sub database {
    my ($self) = @_;
    return InternetData::Database->_new($self);
}

# The OAuth device-flow sign-in, built per call for the same reason.
sub oauth {
    my ($self) = @_;
    return InternetData::Oauth->_new($self);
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
                my $failed = Scalar::Util::blessed($answer) && $answer->isa('InternetData::Error');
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
                    my $result = InternetData::Result->from_wire($found);
                    # Not kept for an address written as other text, which two asked can share.
                    $self->{cache}->set(_key($ip, $agents->{$ip}), $result)
                        if $self->{cache} && InternetData::Bogon::is_ip($ip) && $as{$ip} eq $ip;
                    $answers{$ip} = $result;
                }
                elsif (defined $refused && !defined _nonconforming($BATCH_ERROR, $refused, [])) {
                    $answers{$ip} = InternetData::Error->from_entry($refused->{status}, $refused->{error});
                }
                else {
                    $answers{$ip} = InternetData::Error->new(
                        kind => 'server_error', status => 200,
                        message => "the batch answer did not include $ip",
                    );
                }
            }
            return \%answers;
        },
        sub {
            my $error = InternetData::Error->wrap(shift);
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

# One file transfer. Every chunk is handed to $on_chunk and none is kept, so a
# body costs the same in memory whether it is 264 bytes or 5.34 GiB. Resolves
# with the number of bytes handed over.
sub _stream_p {
    my ($self, $url, $on_chunk) = @_;
    # Built here rather than through _get_p, which is the only place the API key
    # is ever attached: the presigned link authorizes itself, so carrying the key
    # would hand it to a host with no business holding it. Object storage answers
    # 400 to a presigned GET that also carries an Authorization header, so this
    # is not merely a leak - it breaks the download too.
    my $tx = $self->_hidden->{ua}->build_tx(GET => $url);

    # Mojo asks for gzip on every request it builds. A published file is already
    # compressed, so the only thing that would buy is a Content-Length counting
    # bytes that never reach the sink, and that length is the only evidence the
    # transfer arrived whole.
    $tx->req->headers->remove('Accept-Encoding');
    # Mojo aborts a response past max_message_size, counting every byte it parses
    # whether or not it keeps any of them. Mojo::Message::Response defaults to
    # 2 GiB, which the catalog is already past, and MOJO_MAX_MESSAGE_SIZE lowers
    # it for every response in the process, on a machine whose environment we do
    # not own.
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
        # transfer then ends, late or never, without naming the cause. So it is
        # kept for the call to fail with, and the connection closed.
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
        die InternetData::Error->new(
            kind => 'server_error', status => $res->code,
            message => 'object storage answered the download link with status ' . $res->code . ', not the file',
        ) if $res->is_success && $res->code != 200;
        # No body to read: the handler above kept nothing that was not a 200,
        # because nothing bounds the size of what a storage host puts in a
        # refusal. So the message names where the refusal came from, and the
        # status still decides the kind - which is what says whether the link
        # lapsed or was never good.
        die InternetData::Error->from_response(
            $res->code, $res->headers, undef,
            'object storage refused the download link with status ' . $res->code,
        ) unless $res->code == 200;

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
    return InternetData::Error->new(kind => 'network', message => $message);
}

# request_timeout bounds the WHOLE response and Mojo::UserAgent has no
# per-transaction form of it, yet a call may bring its own bound and a transfer
# must have none (0): 30 seconds is right for a metadata call and wrong for a
# gigabyte. So it is set only across the hand-over, where start_p arms the timer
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
    die InternetData::Error->wrap($failed) unless $promise;
    return $promise->catch(sub {
        die InternetData::Error->new(kind => 'network', message => "$_[0]");
    });
}

# From Mojolicious 9.56 a request sent through an HTTPS proxy is given a second
# time limit once the proxy has answered CONNECT, taken from the agent's
# request_timeout, which _start_p has put back by then: a download was cut off at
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

# Recurses through $self rather than through a self-referential closure, which
# in Perl would be a reference cycle the interpreter never collects. $tries
# counts the retries already made.
sub _retry_p {
    my ($self, $left, $attempt, $may_retry, $tries) = @_;
    $tries //= 0;
    return $attempt->()->catch(sub {
        my $error = InternetData::Error->wrap(shift);
        # $may_retry, when given, can veto a retry the error alone would allow.
        die $error if $left <= 0 || !$error->retryable || ($may_retry && !$may_retry->());
        # The wait is a TIMER, never a sleep: this promise may share an event
        # loop with a Mojolicious application, and sleeping here would stall
        # every other thing on it.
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

# $body, when given, is POSTed as JSON, and $timeout is the call's own bound, or
# undef for the client's. $shape is the whole answer's, and $member, when given,
# the one member of it the call returns. An answer without the shape is no answer
# at all, so it fails inside the attempt as a retried server_error, like any
# other 2xx that cannot be read, rather than reaching the caller as undef.
sub _json_p {
    my ($self, $url, $body, $timeout, $member, $shape) = @_;
    my $sent = defined $body ? $self->_post_p($url, $body, $timeout) : $self->_get_p($url, $timeout);
    return $sent->then(sub {
        my $res = shift->res;
        die InternetData::Error->from_response($res->code, $res->headers, $res->json)
            unless $res->is_success;
        my $decoded = $res->json;
        my $unreadable = sub {
            die InternetData::Error->new(kind => 'server_error', status => $res->code, message => shift);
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
# decoded it into, as InternetData::Oauth does, since nothing else in Perl tells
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
        return InternetData::Oauth::_is_string($value) ? undef : $wrong->();
    }
    if ($kind eq 'date' || $kind eq 'date-time') {
        return InternetData::Oauth::_is_string($value) && _is_rfc3339($kind, $value) ? undef
            : 'the API answered ' . join('.', @$at) . ' that is no RFC 3339 ' . $kind;
    }
    if ($kind eq 'integer') {
        return !ref $value && !InternetData::Oauth::_is_string($value) && $value =~ /\A-?[0-9]+\z/
            ? undef : $wrong->();
    }
    if ($kind eq 'number') {
        return !ref $value && !InternetData::Oauth::_is_string($value) && Scalar::Util::looks_like_number($value)
            ? undef : $wrong->();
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
        my ($name, $member_shape, $mark) = @$field;
        $mark //= 0;
        if (!defined $value->{$name}) {
            my $there = exists $value->{$name};
            return 'the API answered with no ' . join('.', @$at, $name)
                if $mark == 1
                || ($mark == InternetData::Database::SENT ? !$there : $no_nulls && $mark != NULLABLE && $there);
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
        die InternetData::Error->new(
            kind => 'server_error', status => $tx->res->code,
            message => "the API's answer is larger than " . $tx->res->max_message_size
                . ' bytes, counting its inflated size',
        );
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
    # One scheme. The v1 endpoints on this same host take `?apikey=` with a
    # different key vocabulary, so sending a v2 key that way would make it look
    # plausible on the version it does not belong to, and query strings end up in
    # logs. A blank key is none at all (see new): that is what an unset
    # `${{ secrets.X }}` interpolates to, and `Bearer ` is a worse answer than no
    # header.
    $headers{Authorization} = "Bearer $api_key" if defined $api_key;
    return \%headers;
}

sub _url {
    my ($self, $path, %query) = @_;
    my $url = $self->_with_login(Mojo::URL->new($self->_hidden->{base_url} . $path));
    $url->query(%query) if %query;
    return $url;
}

# Gives a URL built on the base URL the login it sends, as bytes (see _login).
sub _with_login {
    my ($self, $url) = @_;
    my $login = $self->_hidden->{login};
    $url->userinfo($login) if defined $login;
    return $url;
}

# One path segment as given: its UTF-8 bytes, everything but the unreserved
# characters escaped, so a `/`, `?` or `#` in it cannot reach another route.
sub _path_segment {
    my ($value) = @_;
    return Mojo::Util::url_escape(Mojo::Util::encode('UTF-8', $value), '^A-Za-z0-9\-._~');
}

sub _wait {
    my ($self, $promise) = @_;
    my ($value, $error, $failed);
    $promise->then(sub { $value = shift }, sub { ($error, $failed) = (shift, 1) })->wait;
    die $error if $failed;
    return $value;
}

# Checked BEFORE the promise is built, not after: Mojo::UserAgent starts a
# transaction as soon as one is created, so croaking later would still have spent
# a request from the caller's quota.
sub _assert_blocking_ok {
    my ($self, $method) = @_;
    return unless Mojo::IOLoop->is_running;
    Carp::croak(
        "InternetData::$method cannot block inside a running Mojo::IOLoop; "
        . "call ${method}_p instead, which returns a Mojo::Promise"
    );
}

sub _check_options {
    my ($self, $method, $options, @allowed) = @_;
    my %allowed = map { $_ => 1 } @allowed;
    my @unknown = grep { !$allowed{$_} } keys %$options;
    Carp::croak("InternetData::$method: unknown option(s): " . _names(@unknown)) if @unknown;
    # A negative or non-numeric bound would fire at once and fail the very call
    # it was meant to protect.
    my $timeout = $options->{timeout};
    Carp::croak("InternetData::$method: timeout must be a number of seconds, 0 or more")
        if defined $timeout && !(Scalar::Util::looks_like_number($timeout) && $timeout >= 0);
    Carp::croak("InternetData::$method: retries must be a whole number, 0 or more")
        if defined $options->{retries} && !_is_count($options->{retries}, 0);
    Carp::croak("InternetData::$method: concurrency must be a whole number, 1 or more")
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

# The user and password of a base URL as the bytes to send, or undef for none. Mojo passes
# what it parsed to a Base64 encoder that dies on a character past U+00FF, so they are
# made bytes here: a character past ASCII as its UTF-8, unless the string holds those
# bytes already, and a percent-encoded byte as itself.
sub _login {
    my ($base) = @_;
    my ($login) = $base =~ m{\A[^:/?#]+://([^/\\?#\@]+)\@} or return undef;
    $login = Mojo::Util::encode('UTF-8', $login) unless defined Mojo::Util::decode('UTF-8', $login);
    return Mojo::Util::url_unescape($login);
}

# Whether a string is a whole URL Mojo::UserAgent can request: a scheme it speaks
# and a host, or a port alone, which Mojo takes for this machine.
sub _is_web_url {
    my $url = Mojo::URL->new(shift);
    return 0 unless $url->protocol =~ /\A(?:https?|http\+unix)\z/;
    return length($url->host // '') || defined $url->port ? 1 : 0;
}

# Whether a base URL holds a `@` anywhere but before its one host. A `/`, `\`, `?` or `#`
# written as itself in a login ends the host early and leaves the rest of the login, its
# `@` included, in the path, query or fragment, so no `@` there is taken, whatever the URL
# looks like. Both patterns cut a URL where Mojo::URL does.
sub _is_misread_login {
    my ($base) = @_;
    # One past the end of the host, or a second one before it.
    return 1 if $base =~ m{\A[^:/?#]+://[^/\\?#]*[/\\?#].*\@}s;
    return 1 if $base =~ m{\A[^:/?#]+://[^/\\?#]*\@[^/\\?#]*\@};
    # One percent-encoded in a host name. A socket's path may hold one.
    my $url = Mojo::URL->new($base);
    return $url->protocol =~ /\Ahttps?\z/ && ($url->host // '') =~ /\@/ ? 1 : 0;
}

# Whether a base URL names a port that is no number from 1 to 65535. The system keeps only
# the low 16 bits of a larger one, so the request, API key and all, would go to another.
# Text that is no digits stays in the host, where Mojo::UserAgent fails every call.
sub _has_bad_port {
    my $url = Mojo::URL->new(shift);
    my $port = $url->port;
    return 1 if defined $port && !($port =~ /\A[0-9]+\z/ && $port >= 1 && $port <= 65535);
    return 0 unless $url->protocol =~ /\Ahttps?\z/;
    # A `:` or `]` outside a bracketed IPv6 address has such text beside it.
    return ($url->host // '') =~ /\A(?!\[[^\]]*\]\z).*[:\]]/s ? 1 : 0;
}

# Whether a base URL is a path, the empty one that `/` trims to included, which
# only an application inside the user agent serves.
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
    InternetData::Hidden {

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

InternetData - the official Perl client for the InternetData API

=head1 SYNOPSIS

    use InternetData;

    my $client = InternetData->new(api_key => $ENV{INTERNETDATA_API_KEY});
    my $result = $client->lookup('146.70.116.130');

    say $result->asn->{name};
    say 'anycast' if $result->is_anycast;

=head1 DESCRIPTION

Answers what every InternetData database says about an IP address, an AS or a
domain, and downloads the databases your organization is licensed for.

Which fields a lookup answers is decided by the plan behind your key. An absent
field means "not in your plan" and is B<not> the same as false; see
L<InternetData::Result/ABSENT IS NOT FALSE>, which is the one thing to read
before writing an C<if>.

=head1 METHODS

=head2 new

    my $client = InternetData->new(%options);

=over 4

=item api_key

Your API key: create a free one in the L<console|https://app.internetdata.io>. A
free key answers the basics on its organization's quota, and past the quota each
lookup raises C<quota_exceeded> (see L</lookup>). A paid plan answers more, and a
batch needs one. The database calls need a key carrying the
C<db.download> scope, and keys are default-deny, so an existing key reaches them
only once the scope is added to it.
The key is trimmed, so one read from a file with its newline works; a key still
holding a control character, or a character past U+00FF, croaks here.

=item base_url

Defaults to C<https://api.internetdata.io>, where the lookups and the database
calls both answer. L</oauth> signs in at the apex, C<https://internetdata.io>.

It is an C<http>, C<https> or C<http+unix> URL, and anything else croaks here, a
host name without its scheme included. A path, C</> included, is taken only where
an application serves it: C<ua>'s own, or a L<Mojolicious::Lite> one.

A user and password in it are sent as Basic authentication where no API key is,
as UTF-8 where they hold characters past ASCII,
and are left out of L<InternetData::Oauth/authorization_url($client_id, $redirect_uri, $code_challenge, %options)>
and of a dump of the client. Percent-encode a C<@>, C</>, C<\>, C<?> or C<#> in
them: written as itself it ends the host early. So C<new> croaks on any C<@> past
the host, in the path, query or fragment: write a literal one there as C<%40>.
A port that is no number from 1 to 65535 croaks too.

=item cache_size

Addresses held in this client's cache, a whole number from 0. Defaults to 10000;
B<0 disables caching>.

=item cache_ttl

How long an answer stays fresh, in seconds, a number from 0. Defaults to 3600; at
0 nothing stays. An answer whose C<cap_reached> is true (none is today) stays a
minute at most, and each call it answers raises again.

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
lifted for a file transfer, which is not a request whose duration a caller can
predict.

=item ua

Your own L<Mojo::UserAgent>, for a proxy or custom TLS settings. The client sets
C<max_redirects> to 0 on whichever agent it is given: the download endpoint
answers C<302> and that redirect is the answer, so following it would pull a
multi-gigabyte file into memory.

=back

The cache belongs to the client instance and is never shared. Two clients
holding different keys are on different plans and entitled to different fields,
so a shared cache would serve one of them the other's shape.

=head2 lookup

    my $result = $client->lookup($ip, %options);

Returns an L<InternetData::Result>, or dies with an L<InternetData::Error>.
C<retries> and C<timeout> are the per-call options, as they are on C<lookup_asn>,
C<lookup_domain>, C<my_ip> and C<my_entitlement>.

The API answers a spent quota with a C<429> without C<Retry-After>, and the call
dies with a C<quota_exceeded> L<InternetData::Error> that is never retried. An
answer with C<cap_reached> true (none is today) dies with the same kind and a
C<result>, the answer itself, so a lookup never runs on without the fields it was
built on unnoticed. Catching the error is the one way to carry on, and no option
turns it off. A bogon never raises either.

    my $result = eval { $client->lookup($ip) };
    if (my $err = $@) {
        die $err unless ref $err && $err->isa('InternetData::Error') && $err->kind eq 'quota_exceeded';
        $result = $err->result if $err->result;     # an answer with cap_reached 1
    }

C<$ip> is an IPv4 or IPv6 address, as a string or an object that prints as one.
C<undef> or any other reference croaks, and so does such a reference in
C<lookup_batch>'s list. Text that is no IPv4 or IPv6 address, the empty string
included, dies with a C<bad_request> L<InternetData::Error> that has no status,
and nothing is sent. The message names C<lookup_asn> and C<lookup_domain> and
never holds the text, which a visitor may have written. A zone, as in
C<fe80::1%eth0>, is taken on an IPv6 address.

C<user_agent> is the C<User-Agent> header of the request you are deciding on:

    my $result = $client->lookup($ip, user_agent => $ua_header);
    $result->user_agent->{verdict};   # verified, spoofed, unverifiable or not_bot

On a paid plan that includes it the answer then carries
L<InternetData::Result/user_agent>: the agent it names, and whether this address
bears that out. An empty one is none, and one longer than 1024 characters is sent
whole, since the API reads its first 1024. An answer to an agent is cached apart
from the address's plain answer and from another agent's. A bogon is still
answered locally, with no C<user_agent>.

=head2 lookup_asn

    my $as = $client->lookup_asn(9009);

What every database says about one AS, as an L<InternetData::AsnResult>. The AS
number is sent as given, so C<'AS9009'> works too. Not cached and not batched. A
spent quota, and an answer with C<cap_reached> true, die as a lookup's do, the
latter with the answer as the error's C<result>.

=head2 lookup_domain

    my $domain = $client->lookup_domain('example.com');

What every database says about one domain, as an L<InternetData::DomainResult>.
Not cached and not batched. A spent quota, and an answer with C<cap_reached>
true, die as a lookup's do, the latter with the answer as the error's C<result>.

=head2 my_ip

    my $me = $client->my_ip(%options);

Looks up the address this client is calling from, returning an
L<InternetData::Result>. It takes C<retries>, C<timeout> and C<user_agent>, as
C<lookup> does, and dies as it does on a spent quota or an answer with
C<cap_reached> true.

The same answer C<lookup> would give for that address, at the same cost against
your organization's quota. The address is the one our edge observed, so a call made through
a proxy or a VPN reports the exit it left through - usually the point of asking.

Deliberately B<not cached>. The cache is keyed by address, and which address this
is IS the question: a machine that moves between networks would otherwise be told
where it used to be.

=head2 my_entitlement

    my $ent = $client->my_entitlement;
    printf "%d of %d\n", $ent->{usage}{requests}, $ent->{usage}{quota};

What this client's API key is entitled to, and how much of it has been used, as a
hash reference with C<org_id>, C<apikey>, C<plan> and C<usage> keys.

Named for what it answers rather than C<me>, which sits one letter from C<my_ip>
and means something quite different: one is which address you are calling FROM,
the other is what the key you are calling WITH may spend.

This call needs an API key: it is about the key's own organization.

Usage counts against your organization's quota, from C<window_start> to
C<window_end>, and it is the same number a lookup is gated on. C<hard_limit> is
where the plan's answers stop (on the free plan, the quota); C<undef> means never,
the normal state of a paid plan with no overage cap, which is not the same as
zero.

Deliberately B<not cached>: the whole point is what has been spent, and a cached
answer is a wrong one within seconds of the next request.

=head2 lookup_batch

    my $answers = $client->lookup_batch(\@ips, %options);

Returns a hash reference keyed by address. Duplicates in C<@ips> collapse to one
request, bogons never reach the network, and an address that failed carries its
L<InternetData::Error> as its value instead of failing the batch. A C<429>
without C<Retry-After> is a spent quota: an entry the API refused with one is a
C<quota_exceeded> error, and a chunk it refused as a whole marks every address in
it the same way. So does an answer with C<cap_reached> true (none is today), whose
error carries the answer as its C<result>, and the batch still returns. C<retries>,
C<concurrency> and C<timeout> are the per-call options, and the timeout bounds
each chunk.

C<user_agents> is a hash reference of address to the C<User-Agent> to send with
it, keyed by the address as it appears in C<@ips>, as C<lookup>'s C<user_agent>
for each one:

    my $answers = $client->lookup_batch(\@ips, user_agents => { '66.249.66.1' => $ua_header });

An address with none, or an empty one, is looked up plainly. Two spellings of one
address, an IPv4-mapped one and the IPv4 address it carries included, are sent as
one: where they carry different agents, the first listed is sent, and each
spelling is answered with its verdict.

One call takes any number of addresses: everything not answered locally goes out
in chunks of up to 1000 addresses and 512 KB, the most one request carries, so
over-long lines in a list never fail the addresses sent with them. The batch
endpoint needs a paid plan: a free key's request of two or more addresses is a
C<bad_request> L<InternetData::Error> for each (HTTP 402). A request of one
address is answered as its lookup would be.

Perl hashes have no insertion order, so iterate your own list if order matters:

    for my $ip (@ips) {
        my $answer = $answers->{$ip};
    }

=head2 is_bogon

    $client->is_bogon('10.0.0.1');    # 1

Also exportable, for code with no client to hand:

    use InternetData 'is_bogon';
    is_bogon('10.0.0.1');

=head2 database

    my $databases = $client->database->list;

The licensed database downloads. Each of the seven calls takes a per-call
C<retries> option, and all but the two transfers a per-call C<timeout>. See
L<InternetData::Database>.

=head2 oauth

    my $device = $client->oauth->device_authorization('your-client-id');

Signs a person in on their own machine with the OAuth device flow, so a program
can be handed one of their API keys instead of asking for it. See
L<InternetData::Oauth>.

=head1 NON-BLOCKING USE

Every call has a C<_p> twin returning a L<Mojo::Promise>: C<lookup_p>,
C<lookup_asn_p>, C<lookup_domain_p>, C<lookup_batch_p>, and the same on
L<InternetData::Database> and L<InternetData::Oauth>. The blocking forms are
those promises plus a C<wait>, so nothing is duplicated and both paths retry,
cache and short-circuit identically.

    $client->lookup_p('146.70.116.130')
        ->then(sub { say shift->asn->{name} })
        ->catch(sub { warn shift })
        ->wait;

Inside an already running L<Mojo::IOLoop> - a Mojolicious application, say - the
blocking forms cannot work and croak saying so. Use the C<_p> forms there.

=head1 SEE ALSO

L<InternetData::Result>, L<InternetData::AsnResult>, L<InternetData::DomainResult>,
L<InternetData::Error>, L<InternetData::Database>, L<InternetData::Oauth>.

=head1 LICENSE

MIT. Copyright Mslm Dev.

=cut
