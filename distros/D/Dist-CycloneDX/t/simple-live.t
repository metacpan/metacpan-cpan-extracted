#!perl

use Test2::V0;
use Test2::Require::Internet qw( fastapi.metacpan.org 443 );

use Dist::CycloneDX;

subtest "dist + version" => sub {

    my $cdx = Dist::CycloneDX->new(
        name => 'Moo',
        version => '2.000000',
    );

    ok $cdx;

    note $cdx->component->to_string;

};

subtest "dist" => sub {

    my $cdx = Dist::CycloneDX->new(
        name => 'Moo',
    );

    ok $cdx;

    note $cdx->component->to_string;

};

subtest "dist with module" => sub {

    my $cdx = Dist::CycloneDX->new(
        name   => 'Moo',
        module => 'Moo::Role',
    );

    ok $cdx;

    note $cdx->component->to_string;

};

subtest "dist + version with security_contact" => sub {

    my $cdx = Dist::CycloneDX->new(
        name => 'Dist-CycloneDX',
        version => 'v0.1.0',
    );

    ok $cdx;

    note $cdx->component->to_string;

};


subtest "dist for unauthorised release" => sub {

    my $cdx = Dist::CycloneDX->new(
        name    => 'Net-IDN-Encode',
        version => '2.501',
        author  => 'ETHER',
    );

    ok $cdx;

    is $cdx->component->purl, "pkg:cpan/Net-IDN-Encode@2.501?author=ETHER&repository_url=cpan.metacpan.org";

    note $cdx->component->to_string;

};

subtest "alternative extension" => sub {

    my $cdx = Dist::CycloneDX->new(
        name    => 'Term-Gnuplot',
        version => '0.90380906',
        author  => 'ILYAZ',
    );

    ok $cdx;

    is $cdx->component->purl, "pkg:cpan/Term-Gnuplot@0.90380906?author=ILYAZ&ext=zip&repository_url=cpan.metacpan.org",

    note $cdx->component->to_string;

};


done_testing;
