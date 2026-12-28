use strict;
use warnings;

use lib 't/lib';

use Mojo::Util qw(b64_encode);
use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# A base URL may hold a login of its own. Beside an API key the key is what every API
# request carries, once; without one the login goes as Basic.

# The Authorization lines of each request, by path.
my %sent;
my $origin;
$origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    my $path = $c->req->url->path->to_string;
    push @{ $sent{$path} }, $c->req->headers->every_header('authorization');
    return $c->render(json => InternetDataTest::Origin::batch_body($c)) if $path eq '/batch';
    return $c->render(json => InternetDataTest::asn()) if $path eq '/asn/9009';
    return $c->render(json => InternetDataTest::domain()) if $path eq '/domain/example.com';
    return $c->render(data => 'the file') if $path eq '/file';
    return $c->render(json => { databases => [] }) if $path eq '/api/v2/database/list';
    if ($path eq '/api/v2/database/download') {
        $c->res->headers->location($origin->url . '/file');
        return $c->rendered(302);
    }
    $c->render(json => InternetDataTest::lookup());
});

(my $base = $origin->url) =~ s{//}{//bob:s3cret\@};

my @calls = (
    ['/9.9.9.9' => sub { $_[0]->lookup('9.9.9.9') }],
    ['/myip' => sub { $_[0]->my_ip }],
    ['/asn/9009' => sub { $_[0]->lookup_asn(9009) }],
    ['/domain/example.com' => sub { $_[0]->lookup_domain('example.com') }],
    ['/batch' => sub { $_[0]->lookup_batch(['1.1.1.1', '8.8.8.8']) }],
    ['/api/v2/database/list' => sub { $_[0]->database->list }],
    ['/api/v2/database/download' => sub { $_[0]->database->download_url('bogon_ip_v1', 'csvgz') }],
);

for my $case (
    ['with an API key', 'Bearer k', api_key => 'k'],
    ['without one', 'Basic ' . b64_encode('bob:s3cret', '')],
) {
    my ($label, $want, %key) = @$case;
    subtest $label => sub {
        my $client = InternetData->new(base_url => $base, retries => 0, cache_size => 0, %key);
        for my $call (@calls) {
            my ($path, $run) = @$call;
            %sent = ();
            ok(eval { $run->($client); 1 }, "$path: answered") or diag("$@");
            is_deeply($sent{$path}, [[$want]], "$path: one Authorization header");
        }
        %sent = ();
        is($client->database->download_bytes('bogon_ip_v1', 'csvgz'), 'the file', 'a download arrives');
        is_deeply($sent{'/file'}, [[]], 'and its transfer carries no Authorization header');
    };
}

done_testing();
