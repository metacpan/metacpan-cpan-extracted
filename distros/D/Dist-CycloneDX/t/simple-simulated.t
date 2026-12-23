#!perl

use v5.20;

use Test2::V0;

use Digest::SHA qw( sha256_hex );
use HTTP::Response;
use HTTP::Status qw( HTTP_OK );
use Path::Tiny qw( path );
use Test::LWP::UserAgent;

use Dist::CycloneDX;

use experimental qw( signatures );

my $ua = Test::LWP::UserAgent->new;

$ua->map_response(
    qr{api\.metacpan\.org} => sub($req) {
        my $file = path( "t/data/", substr( sha256_hex( $req->uri->as_string ), 0, 16 ) . ".json" );
        return HTTP::Response->new( HTTP_OK, 'OK', [ 'Content-Type' => 'application/json' ], $file->slurp_raw );
    }
);

subtest "dist + version (simulated)" => sub {

    my $cdx = Dist::CycloneDX->new(
        user_agent => $ua,
        name => 'URI-PackageURL',
        version => '2.26',
    );

    ok $cdx;

    is $cdx->component->purl, 'pkg:cpan/URI-PackageURL@2.26?repository_url=cpan.metacpan.org';

    note $cdx->component->to_string;

};

subtest "dist + version (simulated)" => sub {

    my $cdx = Dist::CycloneDX->new(
        user_agent => $ua,
        name => 'URI-PackageURL',
        version => '2.26',
        repository_url => 'www.cpan.org',
    );

    ok $cdx;

    is $cdx->component->purl, 'pkg:cpan/URI-PackageURL@2.26';

    note $cdx->component->to_string;

};

done_testing;
