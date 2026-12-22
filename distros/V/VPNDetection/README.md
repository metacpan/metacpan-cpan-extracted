# [<img src="https://s3.vpndetection.io/vpndetection-public/brand/mark.svg" alt="VPNDetection" height="28"/>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl) VPNDetection Perl Client Library

[![CPAN](https://img.shields.io/cpan/v/VPNDetection.svg)](https://metacpan.org/dist/VPNDetection)
[![license](https://img.shields.io/cpan/l/VPNDetection.svg)](LICENSE)

The official Perl client library for the [VPNDetection](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl) API.

It tells you whether an IP address is a VPN, residential proxy, Tor node, relay or hosting server.

## Getting Started

```bash
cpanm VPNDetection
```

Requires Perl 5.22 or newer. [Mojolicious](https://metacpan.org/dist/Mojolicious) is the only runtime dependency, plus `IO::Socket::SSL` for TLS.

## Usage

**Start with a free API key**, no card needed: create one in the [console](https://app.vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl) and pass it in. A free key returns the core fields on its organization's quota: `ip`, `is_vpn`, Tor and relay detection, `is_anycast`, `hostname` (the reverse DNS name), country-level `location` and `asn` with the AS's country and RPKI status. Past the quota, each lookup raises `quota_exceeded` until the quota resets (see [Errors](#errors)). A paid plan answers more fields, at the volume you need ([pricing](https://vpndetection.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl)).

```perl
use VPNDetection;

my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY});

my $result = $client->lookup('45.83.91.1');
print $result->is_vpn;               # 1 for VPN infrastructure, 0 for none
print $result->location->{country};  # the ISO 3166 country code
print $result->asn->{name};          # who runs the announcing network
```

### On a paid plan

A paid plan answers more fields, each plan its own set ([pricing](https://vpndetection.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl)): `is_hosting`, `is_cdn`, `is_bot` (whether an automated client such as a crawler or a monitor uses the address) and the five proxy flags as well (`is_ispproxy` is ISP proxies, proxy servers in datacenters on address space an internet service provider registers or announces, and its `ispproxy` detail carries the provider, `first_seen`, `last_seen` and `confidence`), the AS's `type` (the kind of network it runs), the carrier and satellite flags, the five service flags (SSH, SMTP, web, DNS resolver and BitTorrent), the `bot` detail (whose bot uses the address, the agents it serves, what they do and whether its operator vouches for it), city-level `location`, the `company` and the `abuse` contact, the provider (its ID and its name), confidence and last-seen detail behind each flag, and `user_agent`, the verdict on a user agent you send with a lookup. A lookup raises `quota_exceeded` once a paid key's organization has spent its quota with overage off, or reached its overage cap ([Errors](#errors)). A field your plan does not answer is absent from the answer.

```perl
my $result = $client->lookup('45.83.91.1');
print $result->is_vpn;               # 1
print $result->is_hosting;           # 1, on a plan that answers it
print $result->vpn->{provider};      # nordvpn, on a plan that answers it
```

### Is that crawler who it says it is?

Pass the `User-Agent` of the request you are deciding on, and on a plan that answers it, the answer says whose agent it names and whether this address bears that out:

```perl
my $result = $client->lookup('66.249.66.1', user_agent => $request_user_agent);
print $result->user_agent->{verdict};   # verified
print $result->user_agent->{agent};     # Googlebot

my $answers = $client->lookup_batch(\@ips, user_agents => { '66.249.66.1' => $request_user_agent });
```

`user_agent` is a hashref of `agent`, `kind` and `verdict`. `verdict` is `verified` where the agent's operator vouches for the address, `spoofed` where it does not, `unverifiable` for a bot nothing published can confirm, and `not_bot` for a browser, an app or a script. `my_ip` takes `user_agent` too. A batch's `user_agents` is keyed by each address as you list it, and an address with no agent, or an empty one, is looked up plainly. An answer with an agent is cached apart from the address's plain answer and from another agent's. A free key's answer, a private address's and a lookup that sent none carry no `user_agent` (`undef`, and `has('user_agent')` is 0).

### Your own address

```perl
my $result = $client->my_ip;
print $result->ip;   # the address we saw this call come from
```

Same answer `lookup` would give for that address, and the same cost against your organization's quota, so it raises `quota_exceeded` past the quota as `lookup` does. It is deliberately not cached: which address you are is the whole question, and a machine that moves between networks would otherwise be told where it used to be.

### Your plan and usage

```perl
my $acct = $client->my_entitlement;
print $acct->{plan}{name};         # Free, what to show
print $acct->{plan}{key};          # free, what to compare against
print $acct->{usage}{requests};    # 580
print $acct->{usage}{window_end};  # when the quota resets
```

Usage counts against your organization's quota, from `window_start` to `window_end`: the same number a lookup is gated on. `hard_limit` is where answers stop (on the free plan, the quota); `undef` means never, the normal state of a paid plan with no overage cap, which is not the same as zero.

Show `plan.name` and compare against `plan.key`: a plan's name can change, and its key never does. A value the API adds later to a plan's `tier`, a database's `standing` or `license_type`, a format or a download's `outcome` comes back as the string it served, so check for the values you know rather than assuming the list is complete.

`my_ip` returns a `VPNDetection::Result` like `lookup` does; `my_entitlement` returns the decoded hashref. `my_ip_p` and `my_entitlement_p` are the non-blocking forms.

### Batch lookup

Look up many addresses at once. Bogons and cached answers are handled locally, and everything else goes to the batch endpoint in chunks of up to 1000 addresses, in parallel. The batch endpoint needs a paid plan:

```perl
my $answers = $client->lookup_batch(['45.83.91.1', '8.8.8.8', '1.1.1.1']);

for my $ip (keys %$answers) {
    my $answer = $answers->{$ip};
    if ($answer->isa('VPNDetection::Error')) {
        warn "$ip: $answer";
        next;
    }
    print "$ip: ", $answer->is_vpn, "\n";
}
```

Results are keyed by address, so duplicates in your list collapse into a single entry and one address failing never loses the rest: it carries its error as its value, with the status the API would have given that address on its own. An address the API refuses with a `429` carries its own `quota_exceeded` the same way, and a `429` for a whole request marks every address in it. An entry whose answer carries `cap_reached` true is that error too, with `$answer->result` the answer. Perl hashes carry no insertion order, so iterate your own list when order matters.

Pass as many addresses as you have. How many chunks are in flight at once, how many times a failed chunk is retried, and how long each attempt may take are configurable per call:

```perl
my $answers = $client->lookup_batch(\@many_ips, concurrency => 4, retries => 4, timeout => 10);
```

### Caching

Answers are cached by default, so repeat lookups of the same address are free:

```perl
my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY});

my $result = $client->lookup('45.83.91.1');
print $result->is_vpn;    # 1, API request

my $again = $client->lookup('45.83.91.1');
print $again->is_vpn;     # 1, no API request, result was cached
```

An answer that carries `cap_reached` true is held for a minute at most, and every lookup of it from the cache raises `quota_exceeded` again, so a busy address costs one request a minute rather than one per call.

You can change the default cache variables (max size, TTL in seconds) on initialization, or even disable it:

```perl
my $client = VPNDetection->new(
    api_key => $ENV{VPNDETECTION_API_KEY}, cache_size => 50_000, cache_ttl => 6 * 60 * 60,
);
my $uncached = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY}, cache_size => 0);
```

The cache belongs to the client, never to the process. Two clients holding different keys are on different plans and entitled to different fields, so a shared cache would serve one of them the other's shape.

### Private and reserved addresses

Private, loopback, link-local, documentation and multicast addresses (and their IPv6 equivalents, including the 6to4 and Teredo ranges) can never be VPN or proxy infrastructure. The library answers them locally, so they cost no request and no quota:

```perl
my $result = $client->lookup('192.168.1.1');
$result->is_bogon;    # 1, this answer was computed rather than served
$result->is_vpn;      # 0
```

An IPv6 address with a zone, such as `fe80::1%eth0`, is judged without it, and the answer's `ip` is the text you passed.

The check is available on the client, which is handy when your inputs are addresses anyway:

```perl
$client->is_bogon('10.0.0.1');    # 1
$client->is_bogon('8.8.8.8');     # 0
```

It is also importable on its own, if you want it without a client:

```perl
use VPNDetection 'is_bogon';

is_bogon('10.0.0.1');    # 1
```

### Errors

Failures die with a `VPNDetection::Error` carrying a `kind` and a `retryable` flag. It stringifies to its message, so it reads like an ordinary string exception where you do not care which it is:

```perl
my $result = eval { $client->lookup('1.1.1.1') };
if (my $err = $@) {
    die $err unless ref $err && $err->isa('VPNDetection::Error');
    warn $err->kind, ' ', $err->retryable;
}
```

`kind` is one of `bad_request`, `unauthorized`, `forbidden`, `rate_limited`, `quota_exceeded`, `server_error` or `network`. A JSON answer over 16 MiB, counting its inflated size, is never read: it is a `server_error` carrying the status it came with, retried like any answer the client cannot read.

A key whose organization has spent its quota, or a paid key past its overage cap, is refused with a `429` and no `Retry-After`, which raises `quota_exceeded` and is never retried: it lasts until the quota resets. An answer that carries `cap_reached` true raises `quota_exceeded` too, so an integration never runs on without the fields it was built on. That error has `status` 200, is never retried, says "the organization's quota is used up; this answer has the basics", and carries the answer as `result`, a `VPNDetection::Result`, so catching it is the way to carry on: no option turns it off. Its `is_vpn` and the AS's `type` are absent, not false. A private address, answered locally, never raises either, and a `429` carries no `result`.

```perl
my $result = eval { $client->lookup('1.1.1.1') };
if (my $error = $@) {
    die $error unless ref $error && $error->isa('VPNDetection::Error');
    if ($error->kind eq 'quota_exceeded') {
        warn 'quota spent: ' . $error->message;
        $result = $error->result;     # undef for a 429, the answer for a capped one
    }
}
```

Note that `rate_limited` and `quota_exceeded` both arrive as HTTP 429 and are not the same thing. A rate limit is when the API faces extreme traffic bursts and so retrying later works; but a spent quota needs the quota to reset, or on a paid plan overage turned on or its cap raised. The library retries rate limits for you, but not if your quota is exceeded.

### Timeouts and retries

Each attempt gives up after 30 seconds, and a transient failure is retried twice. Both can be changed for the client, and for a single call:

```perl
my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY}, timeout => 10, retries => 4);

my $result = $client->lookup('45.83.91.1', timeout => 2.5, retries => 0);
```

The timeout is in seconds and applies to each attempt, so a retried call can take longer in total. An attempt that runs out of time fails as a retryable `network` error. A database download isn't bound by it, since a large file takes as long as it takes, so `download` and `download_bytes` refuse a per-call `timeout` rather than quietly ignoring it.

### Non-blocking use

Every call has a `_p` twin returning a [Mojo::Promise](https://metacpan.org/pod/Mojo::Promise), so the library drops into a Mojolicious application without a worker or a thread:

```perl
$client->lookup_p('45.83.91.1')
    ->then(sub { print shift->is_vpn })
    ->catch(sub { warn shift })
    ->wait;
```

The blocking calls are those same promises plus a `wait`, so both paths retry, cache and short-circuit identically. Inside an already running event loop the blocking calls cannot block, and say so rather than returning nothing.

In a Mojolicious app, check the visitor in an `under`:

```perl
use Mojolicious::Lite -signatures;
use VPNDetection;

my $vpn = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY}, timeout => 2, retries => 0);

under sub ($c) {
    $vpn->lookup_p($c->tx->remote_address)->then(sub ($result) {
        return $c->render(text => 'VPN not allowed', status => 403) if $result->is_vpn;
        $c->continue;
    })->catch(sub ($err) {
        $c->app->log->warn("vpndetection: $err");
        $c->continue;
    });
    return undef;
};
```

- **Bound the lookup.** The defaults (30 seconds an attempt, two retries) outlast Mojolicious's own 30-second inactivity timeout, so with the API unreachable the visitor gets an empty reply, or a 502 through a proxy, before the `catch` runs.
- **Return `undef` and call `$c->continue`.** A promise returned from an `under` does not hold the route: it carries on at once, and the 403 then dies with "A response has already been rendered".

### Database downloads

If your key carries the `db.download` scope, the licensed databases are available through `$client->database`. A license covers a database *family*, and the ID you download is the one hanging off its `versions`:

```perl
my $databases = $client->database->list;
my $id = $databases->[0]{versions}[0]{id};    # e.g. vpn_ip_v1
```

There are three ways to fetch one: as a link you transfer yourself, as bytes, or straight to a file.

```perl
my $db = $client->database;

my $url = $db->download_url($id, 'mmdb');                  # a time-limited link
my $bytes = $db->download_bytes('cdn_ip_v1', 'csvgz');     # in memory
my $written = $db->download($id, 'mmdb', "./$id.mmdb");    # streamed to disk
```

`download` holds nothing beyond one chunk however large the database is, writes through a neighboring `.part` file so a transfer that dies half way leaves nothing that reads as a whole database, and raises rather than accepts a body that stops early. `download_bytes` holds the **whole file in memory**, and the catalog runs from `cdn_ip_v1` at 10 KB to `resproxy_ip_90d_v1` at 1.79 GB, so use `download` for anything you have not measured.

From 3.11.0, each of the three takes `build`, the build a `database.updated` webhook names, so the file is the one whose `sha256` the webhook carries rather than whatever is live by the time you ask. Without it you get the live build. A build is kept 7 days, and one pruned since is a `bad_request` with status 410:

```perl
my $data = $event->{data};    # a database.updated webhook's
$db->download($data->{dataset}, 'mmdb', "./$data->{dataset}.mmdb", build => $data->{build});
```

A format is `csvgz` or `mmdb`, and `VPNDetection::Database::FORMATS` lists them. Anything else is refused before a request is made.

### Sign in with OAuth (device flow)

A program running on the person's own machine can let them sign in with a browser and pick one of their API keys, instead of asking them to paste it:

```perl
my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY});

my $device = $client->oauth->device_authorization('your-client-id',
    scope => 'account.read apikeys.read apikeys.reveal');
print "Open $device->{verification_uri} and enter $device->{user_code}\n";

my $token = $client->oauth->poll_device_token('your-client-id', $device);
die "no API key came back: none was picked, or it can't be shown again\n"
    unless defined $token->{apikey};
my $keyed = VPNDetection->new(api_key => $token->{apikey});
```

A denied sign-in dies with `VPNDetection::OauthAccessDeniedError` and a code that ran out with `VPNDetection::OauthExpiredTokenError`. `$client->oauth->revoke('your-client-id', $token->{refresh_token})` signs the machine out again. Only a client we registered, such as our CLI, can use the device flow: an app of your own signs people in with the authorization code flow below.

### Sign in with OAuth (authorization code)

An app that can take a browser redirect signs the person in there instead, with a PKCE pair made for that one sign-in:

```perl
my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY});
my $redirect_uri = 'http://127.0.0.1:8765/callback';
my $pkce = $client->oauth->create_pkce;

my $url = $client->oauth->authorization_url('your-client-id', $redirect_uri, $pkce->{challenge},
    scope => 'apikeys.use', state => 'your-state');
# Open $url in the browser. Its redirect to $redirect_uri carries code and state.
my $token = $client->oauth->exchange_authorization_code('your-client-id', $code,
    $pkce->{verifier}, $redirect_uri);
```

Check that `state` came back as you sent it before you exchange `code`, which works once. The client ID can also be the https URL of a client metadata document your app serves, and such an app is never handed a key, so `$token->{apikey}` stays absent.

### Register a client

An app with no client ID, and no client metadata document to use as one, registers itself, then signs in with the `client_id` it gets back as the client ID for `authorization_url` and `exchange_authorization_code`:

```perl
my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY});
my $registration = $client->oauth->register(
    ['http://127.0.0.1:8765/callback'], client_name => 'Your App');
```

Each redirect URI must be https on a public host name, or http on a loopback address, which then matches any port. Nothing is kept until a person approves the client, so an app with no client ID saved can simply register again.

### Absent is not false

The free plan leaves out `is_hosting`, `is_cdn`, `is_bot`, the five proxy flags (`is_ispproxy` among them), the carrier, satellite and service flags, the AS's `type`, `company` and `abuse`, and of the detail behind each flag it answers only Tor's and relay's. A field your plan does not include is absent, which never means "we checked and found nothing". Perl makes that easy to miss, since `undef` and `0` are both false.

An answer that carries `cap_reached` true reaches you as the error's `result`, and leaves out `is_vpn` and the AS's `type`: `is_vpn` reads `undef` then, and `has('is_vpn')` is `0`, and `$result->asn->{type}` is `undef`. An `undef` means "not in this answer", never "not a VPN".

```perl
if ($result->is_hosting // 0) { ... }     # absent counts as false
if ($result->has('is_hosting')) { ... }   # is this field in my plan? Not on the free plan
if ($result->cap_reached) { ... }         # true only on the answer a capped error carries as its result
```

## Other Libraries

There are official VPNDetection client libraries available for many languages including PHP, Python, Go, Java, Ruby, and many popular frameworks such as Django, Rails, and Laravel. See our GitHub at https://github.com/vpndetection-io for more.

## About VPNDetection

VPN Detection API: Accurate anonymity detection identifying VPNs, residential proxies, hosting servers, Tor nodes, CDNs, relays and more.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.vpndetection.io/vpndetection-public/brand/logo-dark.svg"><img src="https://s3.vpndetection.io/vpndetection-public/brand/logo.svg" alt="VPNDetection" height="40"/></picture>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl)

## License

This project is licensed under the [MIT License](LICENSE).
