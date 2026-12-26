use strict;
use warnings;

use lib 't/lib';

use Mojo::JSON qw(encode_json false true);
use Storable ();
use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# An address's, an AS's and a domain's answer serve no null but a place's two
# coordinates, so a null anywhere else makes the answer unreadable: read as absent,
# or as false, it would say something the API never said.

my $body;
my $origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    return $c->render(json => { results => { '9.9.9.1' => $body }, errors => {} }) if $c->req->method eq 'POST';
    $c->render(json => $body);
});
my $client = InternetData->new(base_url => $origin->url, retries => 0, cache_size => 0, timeout => 5);

# Every place in a body a null could stand: each member and list entry, at any depth.
sub paths {
    my ($value, @at) = @_;
    my @inner = ref $value eq 'HASH' ? sort keys %$value : ref $value eq 'ARRAY' ? (0 .. $#$value) : ();
    return map {
        my $next = ref $value eq 'HASH' ? $value->{$_} : $value->[$_];
        ([@at, $_], paths($next, @at, $_));
    } @inner;
}

# A copy of a body with a null at one path.
sub nulled {
    my ($value, @path) = @_;
    my $copy = Storable::dclone({ body => $value })->{body};
    my $at = $copy;
    for my $key (@path[0 .. $#path - 1]) {
        $at = ref $at eq 'HASH' ? $at->{$key} : $at->[$key];
    }
    if (ref $at eq 'HASH') { $at->{ $path[-1] } = undef }
    else { $at->[$path[-1]] = undef }
    return $copy;
}

# What a call read: its answer, a capped one's included, or undef.
sub read_by {
    my ($call) = @_;
    my $answer = eval { $call->() };
    my $error = $@;
    return $answer if defined $answer;
    return ref $error ? $error->result : undef;
}

# The paths of $full whose null was not refused, or was refused where it may be one.
sub wrongly_read {
    my ($call, $full) = @_;
    my @wrong;
    for my $path (paths($full)) {
        my $name = join '.', @$path;
        my $nullable = $name =~ /\Aplace\.(?:latitude|longitude)\z/;
        $body = nulled($full, @$path);
        my $answer = read_by($call);
        eval { $call->() } unless defined $answer;
        my $error = $@;
        my $refused = !defined $answer && ref $error && $error->kind eq 'server_error' && $error->status == 200;
        push @wrong, $name unless $nullable ? defined $answer : $refused;
    }
    return \@wrong;
}

my %seen = (first_seen => '2026-09-05', last_seen => '2026-11-20');
my $network = {
    asn => 9009, name => 'M247', domain => 'm247.com', type => 'hosting', prefix => '9.9.9.0/24',
    country => 'RO', rpki_status => 'valid',
};

subtest 'every member of every answer in the shared cases' => sub {
    my %method = (lookup => 'lookup', lookupAsn => 'lookup_asn', lookupDomain => 'lookup_domain');
    my @cases = @{ InternetDataTest::corpus()->{lookup} };
    ok(@cases, 'the cases are there');
    for my $case (@cases) {
        my $method = $method{ $case->{call} };
        my $call = sub { $client->$method($case->{target}) };
        $body = $case->{body};
        ok(read_by($call), "$case->{name}: answered as served");
        is_deeply(wrongly_read($call, $case->{body}), [], "$case->{name}: no null read but a place's point");
    }
};

subtest 'every member of an AS answer' => sub {
    my $full = InternetDataTest::asn(
        type => 'hosting', (map { ($_ => 1) } qw(num_ips num_prefixes4 num_prefixes6 rpki_valid rpki_invalid
            rpki_not_found rank num_upstreams num_peers num_downstreams)),
        tier1 => false, cap_reached => false, whois => { handle => 'AS9009' },
        prefixes => [{ prefix => '9.9.9.0/24', peer_count => 1, rpki_status => 'valid', first_seen => '2026-09-05',
            country => 'RO', size => 256, other_origins => [64512] }],
        upstreams => [174], peers => [6939], downstreams => [64512],
        reverse_asn => { total => 1, domains => ['example.com'] },
        hosted_domains => { total => 1, domains => ['example.com'] },
    );
    $body = $full;
    ok(eval { $client->lookup_asn(9009) }, 'answered as served') or diag("$@");
    is_deeply(wrongly_read(sub { $client->lookup_asn(9009) }, $full), [], 'no null is read');
};

subtest 'every member of a domain answer' => sub {
    my $listed = { total => 1, domains => ['example.net'] };
    my $reverse = { ip => '9.9.9.9', %$listed };
    my $full = InternetDataTest::domain(
        is_disposable => true, cap_reached => false,
        dns => {
            a => [{ ip => '9.9.9.9', last_seen => '2026-11-20' }],
            aaaa => [{ ip => '2620:fe::9', last_seen => '2026-11-20' }],
            mx => [{ priority => 10, host => 'mx.example.com', last_seen => '2026-11-20' }],
            ns => [{ host => 'ns.example.com', last_seen => '2026-11-20' }],
            cname => [{ target => 'example.net', last_seen => '2026-11-20' }],
        },
        hosting => [{ ip => '9.9.9.9', asn => $network }],
        reverse_ip => $reverse, cohosted_domains => $reverse, reverse_ns => $listed, reverse_mx => $listed,
        company => { name => 'M247', domain => 'm247.com', type => 'hosting', country => 'RO' },
        ip_ranges => {
            domain => 'example.com', redirects_to => '', total => 1, ipv4 => 256,
            domains => [{ domain => 'example.com', total => 1, ipv4 => 256 }],
            ranges => [{ range => '9.9.9.0/24', name => 'NET', country => 'RO', domain => 'example.com' }],
        },
        disposable => { confidence => 'high', providers => ['p'], %seen },
        web => { url => 'https://example.com', title => 't', description => 'd', last_seen => '2026-11-20',
            links => { total => 1, hosts => ['example.net'] } },
        redirects => $listed, backlinks => $listed,
    );
    $body = $full;
    ok(eval { $client->lookup_domain('example.com') }, 'answered as served') or diag("$@");
    is_deeply(wrongly_read(sub { $client->lookup_domain('example.com') }, $full), [], 'no null is read');
};

subtest 'in my_ip and a batch entry too' => sub {
    for my $member (qw(is_vpn hostname)) {
        $body = InternetDataTest::lookup(ip => '9.9.9.1', $member => undef);
        ok(!eval { $client->my_ip; 1 }, "my_ip: a null $member is refused");
        my $entry = $client->lookup_batch(['9.9.9.1'])->{'9.9.9.1'};
        is(ref $entry && $entry->isa('InternetData::Error') && $entry->kind, 'server_error',
            "a batch entry: a null $member is that address's error");
    }
};

subtest 'a member this release does not know may be anything, null included' => sub {
    $body = InternetDataTest::lookup(added_later => undef);
    ok(eval { $client->lookup('9.9.9.9') }, 'answered') or diag("$@");
};

done_testing();
