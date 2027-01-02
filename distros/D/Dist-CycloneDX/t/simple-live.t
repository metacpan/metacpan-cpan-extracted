#!perl

use Test2::V0;
use Test2::Require::Internet qw( fastapi.metacpan.org 443 );

use Dist::CycloneDX;

use Devel::PPPort ();
use Module::CoreList ();

use version;

subtest "dist + version" => sub {

    my $cdx = Dist::CycloneDX->new(
        name => 'Moo',
        version => '2.000000',
    );

    ok $cdx;

    is $cdx->component->type, 'library';

    note $cdx->component->to_string;

};

subtest "dist" => sub {

    my $cdx = Dist::CycloneDX->new(
        name => 'Moo',
    );

    ok $cdx;

    is $cdx->component->type, 'library';

    note $cdx->component->to_string;

};

subtest "dist with type override" => sub {

    my $cdx = Dist::CycloneDX->new(
        name => 'Moo',
        type => 'framework',
    );

    ok $cdx;

    is $cdx->component->type, 'framework';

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

    is $cdx->component->type, 'library';

    note $cdx->component->to_string;

};


subtest "dist for unauthorised release" => sub {

    my $cdx = Dist::CycloneDX->new(
        name    => 'Net-IDN-Encode',
        version => '2.501',
        author  => 'ETHER',
    );

    ok $cdx;

    is $cdx->component->purl, 'pkg:cpan/ETHER/Net-IDN-Encode@2.501?repository_url=cpan.metacpan.org';

    is $cdx->component->type, 'library';

    note $cdx->component->to_string;

};

subtest "alternative extension" => sub {

    my $cdx = Dist::CycloneDX->new(
        name    => 'Term-Gnuplot',
        version => '0.90380906',
        author  => 'ILYAZ',
    );

    ok $cdx;

    is $cdx->component->purl, 'pkg:cpan/ILYAZ/Term-Gnuplot@0.90380906?ext=zip&repository_url=cpan.metacpan.org',

    is $cdx->component->type, 'library';

    note $cdx->component->to_string;

};

subtest "dual life module" => sub {

    my $cdx = Dist::CycloneDX->new(
        name   => 'Devel-PPPort',
        repository_url => 'www.cpan.org',
    );

    ok $cdx;

    my $ver = version->parse($])->normal;
    my $mod = Devel::PPPort->VERSION;

    my $core = Module::CoreList->find_version($]);
    if ( version->parse($mod) > version->parse( $core->{"Devel::PPPort"} ) ) {
        is $cdx->comonent->purl, "pkg:cpan/Devel-PPPort\@${mod}";
    }
    else {
        like $cdx->component->purl, qr/\A pkg:cpan\/perl\@${ver}#(cpan|dist)\/Devel-PPPort \z/ax;
    }

    is $cdx->component->type, 'platform';

    note $cdx->component->to_string;

};

done_testing;
