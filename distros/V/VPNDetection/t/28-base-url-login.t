use strict;
use warnings;

use lib 't/lib';

use Mojo::Util qw(b64_encode);
use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# A base URL may hold a login of its own. Beside an API key the key is what every
# API request carries, once; without one the login goes as Basic. Neither goes to
# the host a download link names.

# The Authorization lines of each request, by path.
my %sent;
# Storage is another origin, with a list of its own.
my @stored;
my $storage = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    push @stored, $c->req->headers->every_header('authorization');
    $c->render(data => 'the file');
});
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    my $path = $c->req->url->path->to_string;
    push @{ $sent{$path} }, $c->req->headers->every_header('authorization');
    if ($path eq '/batch') {
        my %results = map { ($_ => { ip => $_, is_vpn => \0 }) } @{ $c->req->json->{ips} };
        return $c->render(json => { results => \%results, errors => {} });
    }
    return $c->render(json => { databases => [] }) if $path eq '/api/v1/database/list';
    if ($path eq '/api/v1/database/download') {
        $c->res->headers->location($storage->url . '/file');
        return $c->rendered(302);
    }
    $c->render(json => { ip => '9.9.9.9', is_vpn => \0 });
});

(my $base = $origin->url) =~ s{//}{//bob:s3cret\@};

my @calls = (
    ['/9.9.9.9' => sub { $_[0]->lookup('9.9.9.9') }],
    ['/myip' => sub { $_[0]->my_ip }],
    ['/batch' => sub { $_[0]->lookup_batch(['1.1.1.1', '8.8.8.8']) }],
    ['/api/v1/database/list' => sub { $_[0]->database->list }],
    ['/api/v1/database/download' => sub { $_[0]->database->download_url('cdn_ip_v1', 'csvgz') }],
);

for my $case (
    ['with an API key', 'Bearer k', api_key => 'k'],
    ['without one', 'Basic ' . b64_encode('bob:s3cret', '')],
) {
    my ($label, $want, %key) = @$case;
    subtest $label => sub {
        my $client = VPNDetection->new(base_url => $base, retries => 0, cache_size => 0, %key);
        for my $call (@calls) {
            my ($path, $run) = @$call;
            %sent = ();
            ok(eval { $run->($client); 1 }, "$path: answered") or diag("$@");
            is_deeply($sent{$path}, [[$want]], "$path: one Authorization header");
        }
        @stored = ();
        is($client->database->download_bytes('cdn_ip_v1', 'csvgz'), 'the file', 'a download arrives');
        is_deeply(\@stored, [[]], 'and its transfer carries no Authorization header');
    };
}

done_testing;
