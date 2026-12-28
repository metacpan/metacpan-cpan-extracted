# [<img src="https://s3.vpndetection.io/vpndetection-public/brand/mark.svg" alt="VPNDetection" height="28"/>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl) VPNDetection Perl Client Library

[![CPAN](https://img.shields.io/cpan/v/VPNDetection.svg)](https://metacpan.org/dist/VPNDetection)
[![license](https://img.shields.io/cpan/l/VPNDetection.svg)](LICENSE)

Look IP addresses up from Perl, in a script over last night's log or a mail filter: a VPN, a proxy, Tor, a relay or a server. It is the official module of [VPNDetection](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl), an API that says what an address hides, and it needs little more than Mojolicious.

## Getting Started

```bash
cpanm VPNDetection
```

It runs on Perl 5.22 and newer. TLS comes from `IO::Socket::SSL`, which wants a C compiler unless you take it from your system first (`apt-get install libio-socket-ssl-perl`). The scripts here read an API key from `VPNDETECTION_API_KEY`, and [you can have one](https://app.vpndetection.io/auth/signup?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl) for nothing, with no card.

Postfix can ask a script about every message before it takes it. It writes `name=value` lines and an empty one, and the script prints what to do. This one refuses mail that arrives over Tor, and marks mail from a VPN for the spam filter to look at twice:

```perl
#!/usr/bin/env perl
use strict;
use warnings;
use Sys::Syslog;
use VPNDetection;

my $client = VPNDetection->new(
    api_key => $ENV{VPNDETECTION_API_KEY}, timeout => 3, retries => 0,
);
my %reply = (
    allow => 'DUNNO',
    record => 'DUNNO',
    ask => 'PREPEND X-Sent-Through: VPN',
    refuse => 'REJECT We take no mail from Tor',
);

sub decide {
    my ($address) = @_;
    my $answer = eval { $client->lookup($address) };
    if (!$answer) {
        syslog('err', '%s not checked: %s', $address, $@);
        return 'record';
    }
    return 'allow' if $answer->is_relay;
    return 'refuse' if $answer->is_tor;
    return $answer->is_vpn ? 'ask' : 'allow';
}

openlog('vpn-policy', 'pid', 'mail');
$| = 1;
my %mail;
while (my $line = <STDIN>) {
    chomp $line;
    if ($line =~ /^(\w+)=(.*)/) {
        $mail{$1} = $2;
        next;
    }
    print "action=$reply{ decide($mail{client_address}) }\n\n";
    %mail = ();
}
```

Save it as `/usr/local/bin/vpn-policy`, make it executable, and be Postfix for a moment. The address is a Mullvad server in Amsterdam:

```bash
printf 'client_address=185.65.134.1\n\n' | vpn-policy
```

```text
action=PREPEND X-Sent-Through: VPN
```

`DUNNO` is Postfix's word for "no objection, ask the next rule". If no answer comes, the message goes on and the mail log says why. The script leaves `is_hosting` alone on purpose, since nearly every real mail server runs on a hosting network.

## Give it to Postfix

```text
# /etc/postfix/master.cf
vpn-policy unix - n n - 0 spawn user=nobody argv=/usr/local/bin/vpn-policy
```

```text
# /etc/postfix/main.cf
export_environment = TZ MAIL_CONFIG LANG VPNDETECTION_API_KEY=YOUR_API_KEY
smtpd_policy_service_default_action = DUNNO
smtpd_recipient_restrictions = permit_mynetworks, permit_sasl_authenticated,
    reject_unauth_destination, check_policy_service unix:private/vpn-policy
```

Postfix gives the programs it starts almost none of its environment, so `export_environment` has to name the key. The default action is for the day the script can't start, after a Perl upgrade for instance. **Without it, Postfix then puts off all incoming mail** with a `451`. Put whatever else you refuse mail for in front of `check_policy_service`. Postfix stops at the first refusal, so that mail costs no lookup.

Anyone with an account on the machine can read `main.cf`. So make a key for this script alone, with only the **IP lookup** permission, and list your server under **Allowed source addresses**. `perl -MVPNDetection -E 'say VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY})->my_ip->ip'` prints the address to put there. And log with `syslog`, as above. Postfix connects standard error to the same socket as the reply, so a `warn` in this script is never seen again.

## `undef` is not a no

With a free key you learn whether an address is a VPN, Tor or a relay, and in which country and network it is. Proxies and servers take [a paid plan](https://vpndetection.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl). A field that your plan leaves out is `undef`, which every `if` takes for a no, under `use warnings` as well:

```perl
$answer->is_resproxy;                      # undef on a free key: nobody checked
$answer->has('is_resproxy');               # 0 there, and 1 on a plan with the field
($answer->vpn // {})->{provider_name};     # undef there, "Mullvad" on a paid plan
```

Where your plan answers the proxy objects, `resproxy` and `mobproxy` also say in `match` how the address matched. `address` means this very address was in the proxy network; `block`, on IPv6 alone, means another address in the same home's or phone's /64 was, in the last 7 days, so ask for more rather than refuse.

Ask `has` once, when the script starts, if a rule depends on the field ([which plan has what](https://docs.vpndetection.io/get-started/plans-and-fields?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl#a-missing-field-is-not-false)). Without the `// {}`, the last line dies on a free key with `Can't use an undefined value as a HASH reference`. Call the methods and leave the hash inside alone, because `$answer->is_vpnn` dies and names the typo where `$answer->{is_vpnn}` is a silent `undef`.

## Read last night's sign-ins

A stolen mailbox password is often tried from an address that hides somebody. This script goes through Postfix's log and prints who signed in from one:

```perl
#!/usr/bin/env perl
use strict;
use warnings;
use VPNDetection;

my %mailboxes;
while (<>) {
    $mailboxes{$1}{$2}++ if /client=\S+\[([\da-f.:]+)\].* sasl_username=(\S+)/;
}

my $client = VPNDetection->new(api_key => $ENV{VPNDETECTION_API_KEY});
my $answers = $client->lookup_batch([keys %mailboxes]);

for my $address (sort keys %$answers) {
    my $answer = $answers->{$address};
    my $behind = $answer->isa('VPNDetection::Error') ? 'no answer, ' . $answer->kind
        : $answer->is_relay ? ''
        : $answer->is_tor ? 'Tor'
        : $answer->is_vpn ? ($answer->vpn // {})->{provider_name} || 'a VPN'
        : '';
    print join("\t", $address, $behind, sort keys %{ $mailboxes{$address} }), "\n" if $behind;
}
```

```bash
perl sign-ins.pl /var/log/mail.log.1
```

```text
109.70.100.1	Tor	ann@example.org	cleo@example.org
185.65.134.1	Mullvad	ann@example.org
```

Two mailboxes from one Tor node in one night is worth a phone call. Ann's VPN by itself may be how she always reads her mail.

`lookup_batch` sends up to 1,000 addresses and 3 MB in a request, several requests side by side, and returns a hash reference from each address to its answer. **An address that failed has a `VPNDetection::Error` there**, so ask `isa` before you read a flag. Batches need a paid plan, and without one two addresses or more are a `bad_request`. This line does the same with a free key, one address after another:

```perl
my $answers = { map { $_ => eval { $client->lookup($_) } || $@ } keys %mailboxes };
```

## In Mojolicious, use the promises

Every call that goes over the network has a twin ending in `_p`, which returns a [Mojo::Promise](https://metacpan.org/pod/Mojo::Promise). Inside a running event loop you have to use it, because `lookup` would stop every other visitor, and dies there with a message that says so. A webmail that asks for a code when the visitor hides:

```perl
use Mojolicious::Lite -signatures;
use VPNDetection;

my $vpn = VPNDetection->new(
    api_key => $ENV{VPNDETECTION_API_KEY}, timeout => 2, retries => 0,
);

under '/webmail' => sub ($c) {
    $vpn->lookup_p($c->tx->remote_address)->then(sub ($visitor) {
        my $hides = !$visitor->is_relay && ($visitor->is_tor || $visitor->is_vpn);
        $c->stash(outcome => $hides ? 'ask' : 'allow');
    })->catch(sub ($err) {
        $c->app->log->error("sign-in not checked: $err");
        $c->stash(outcome => 'record');
    })->finally(sub { $c->continue });
    return undef;
};

post '/sign-in' => sub ($c) {
    # Once the password is right:
    return $c->render(text => 'Enter the code we sent you') if $c->stash('outcome') eq 'ask';
    $c->render(text => 'Welcome back');
};

app->start;
```

- **Return `undef`, and call `$c->continue` when the answer is in.** An `under` that returns the promise lets the request through at once.
- **Set a short `timeout`.** With the module's own 30 seconds and two retries, Mojolicious closes an idle connection before your `catch` runs, and the visitor sees an empty page.
- **Behind nginx, start the app with `MOJO_REVERSE_PROXY=1`**, or `remote_address` is nginx's and nobody ever hides. Leave it off where visitors connect directly, since it makes the app believe their `X-Forwarded-For` ([the visitor's address](https://docs.vpndetection.io/get-started/visitor-address?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl)).

## What `$@` can hold

A failed lookup dies with a `VPNDetection::Error`, which prints as its message, so `"$@"` reads well in a log. Ask it for its `kind` when what you do next depends on it:

| `$err->kind` | Why | In a mail filter |
| --- | --- | --- |
| `network`, `server_error` | nothing came back in time, or we failed | let the message pass |
| `rate_limited` | too many requests at once | the same; a script waits `$err->retry_after` seconds |
| `quota_exceeded` | your organization has used its quota, or a paid plan its overage cap | the same, until [the reset](https://docs.vpndetection.io/get-started/sdks?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl#when-your-quota-is-used) |
| `unauthorized`, `forbidden` | the key was mistyped or revoked, or isn't allowed to do this from here | the same, and tell a person |
| `bad_request` | it isn't an IP address, or a free key sent a batch | look at what you pass in |

`$err->retryable` is true in the first two rows. Unless you set `retries`, the client has then tried three times in all. `$err->status` is the HTTP status. An answer marked `cap_reached`, should one ever come, dies as `quota_exceeded` with the answer in `$err->result`. An unknown option is an ordinary `die` with a string, so test with `ref $@` before you call a method on it.

The usual cause of a `bad_request` in a script is a line that wasn't chomped: `"185.65.134.1\n"` isn't an IP address, and neither is `[185.65.134.1]` as mail servers write it.

## Is that Googlebot in your access log?

Any script can sign its requests as Googlebot. Send the agent along with the address, and the answer says whether Google vouches for the two together:

```perl
my $agent = 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)';
my $answer = $client->lookup('66.249.66.1', user_agent => $agent);
print $answer->user_agent->{verdict}, "\n" if $answer->has('user_agent'); # verified
```

From `185.65.134.1` the same agent is `spoofed`. The other verdicts are `not_bot`, and `unverifiable` where the bot's owner gives nobody a way to check. A plan that doesn't answer it sends no `user_agent` at all. A batch takes `user_agents`, a hash reference from address to agent. There is [a guide to acting on it](https://docs.vpndetection.io/guides/verify-crawlers?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl).

## What `new` takes

| Option | Default | |
| --- | --- | --- |
| `cache_size` | 10,000 | addresses remembered; `0` remembers none |
| `cache_ttl` | 3,600 | seconds that an answer is kept |
| `timeout` | 30 | seconds for one try |
| `retries` | 2 | tries after the first |
| `concurrency` | 8 | requests of a batch on their way together |
| `ua` | its own | a `Mojo::UserAgent` of yours |

`timeout` and `retries` can also follow the address in a call. The cache lives as long as the object, so a program that runs once per message has none, and Postfix starts `vpn-policy` afresh after 1,000 seconds at the latest. A private address such as `10.0.0.1` is answered without a request or any quota, and `use VPNDetection 'is_bogon'` gives you that test alone.

Mojolicious doesn't look at `HTTPS_PROXY` by itself, so neither does this module. If your mail server only gets out through a proxy, call `$ua->proxy->detect` on a `Mojo::UserAgent` and pass it in as `ua`.

## Before a long log, see what is left

A year of sign-ins may be more addresses than your quota has room for. In `sign-ins.pl`, this goes before the batch:

```perl
my $mine = $client->my_entitlement;
my $limit = $mine->{usage}{hard_limit}; # undef: answers don't stop
die "Not enough left before $mine->{usage}{window_end}\n"
    if defined $limit && $limit - $mine->{usage}{requests} < keys %mailboxes;
```

The count runs a few seconds behind. `$mine->{plan}{name}` is for showing and `$mine->{plan}{key}` for comparing.

## Keep Tor's addresses on the mail server

A file needs no network and uses no quota, which suits a busy mail server. Every organization may have Tor IP, so a cron job can fetch it with any key that has the **Download databases** permission:

```perl
use Digest::SHA;

my $path = '/var/lib/vpn-policy/tor_ip_v1.mmdb';
my $newest = $client->database->checksums('tor_ip_v1', 'mmdb')->{sha256};
my $have = -e $path ? Digest::SHA->new(256)->addfile($path, 'b')->hexdigest : '';
$client->database->download('tor_ip_v1', 'mmdb', $path) if $have ne $newest;
```

The file gets its name only once all of it has arrived, so a filter never opens half of one. `IP::Geolocation::MMDB` reads it: `->new(file => $path)->record_for_address($address)` finds nothing for an address that isn't part of Tor.

`database->list` names every database with its IDs under `versions`, and `metadata` describes one. `download_url` returns a link that expires soon, `download_bytes` the contents, and `downloads` your organization's recent fetches. A webhook names a build, which `download` takes as `build` and which we keep for 7 days. [Fetching files by API](https://docs.vpndetection.io/integrations/database-api?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl) has the details. If you have no license for the one you need, [write to us](https://vpndetection.io/contact?purpose=evaluation&subject=Evaluation+license&utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl) about an evaluation.

## For apps that sign people in

A web app of yours can work on its users' own VPNDetection accounts. They approve it in the browser and choose an API key for it, and you never see that key. What you get is a token for our [MCP server](https://docs.vpndetection.io/integrations/mcp?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl), which spends their quota; `lookup` accepts a key and nothing else. The scopes you can ask for are under [Keys and sign-in](https://docs.vpndetection.io/api/auth?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl#oauth-tokens). None of these calls sends an API key.

### Sign in with OAuth (device flow)

On a server there is no browser, so the program prints a code and the person types it in on their phone:

```perl
my $signin = VPNDetection->new;
my $device = $signin->oauth->device_authorization('your-client-id',
    scope => 'account.read apikeys.read apikeys.reveal');
print "Open $device->{verification_uri} and enter $device->{user_code}\n";

my $token = $signin->oauth->poll_device_token('your-client-id', $device);
die "No API key was picked\n" unless defined $token->{apikey};
my $client = VPNDetection->new(api_key => $token->{apikey});
```

Only our own registered clients can do this, the CLI among them, and only they receive the key. The poll dies with a `VPNDetection::OauthAccessDeniedError` when the person says no, and with a `VPNDetection::OauthExpiredTokenError` when they take too long. `$signin->oauth->revoke('your-client-id', $token->{refresh_token})` ends it.

### Sign in with OAuth (authorization code)

Your own app sends the browser to us and gets it back with a code. Until then the PKCE pair and the `state` belong in the session:

```perl
my $signin = VPNDetection->new;
my $redirect_uri = 'http://127.0.0.1:8765/callback';
my $pkce = $signin->oauth->create_pkce;
my $url = $signin->oauth->authorization_url('your-client-id', $redirect_uri, $pkce->{challenge},
    scope => 'apikeys.use', state => 'your-state');

# Back at $redirect_uri, with $code, and a state that is the one you sent:
my $token = $signin->oauth->exchange_authorization_code('your-client-id', $code,
    $pkce->{verifier}, $redirect_uri);
```

The code works once. Of the token, `access_token` and `refresh_token` are yours to keep, and there is no `apikey`. Before the first runs out, `exchange_refresh_token('your-client-id', $token->{refresh_token})` gives you two new ones, and the old refresh token is spent. An app that publishes a client metadata document can use the https address of the document as its client ID.

### Register a client

Otherwise the app asks for an ID the first time it runs:

```perl
my $registration = $signin->oauth->register(['http://127.0.0.1:8765/callback'], client_name => 'Your App');
print $registration->{client_id}, "\n";
```

For the callback we take https with a public host name, or plain http to the person's own machine, on whatever port is free. Until somebody approves the app we keep nothing about it, so an app that has lost its ID can register again.

## Other Libraries

There are official VPNDetection client libraries available for many languages including PHP, Python, Go, Java, Ruby, and many popular frameworks such as Django, Rails, and Laravel. See our GitHub at https://github.com/vpndetection-io for more.

## About VPNDetection

VPN Detection API: Accurate anonymity detection identifying VPNs, residential proxies, hosting servers, Tor nodes, CDNs, relays and more.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.vpndetection.io/vpndetection-public/brand/logo-dark.svg"><img src="https://s3.vpndetection.io/vpndetection-public/brand/logo.svg" alt="VPNDetection" height="40"/></picture>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-perl)

## License

This project is licensed under the [MIT License](LICENSE).
