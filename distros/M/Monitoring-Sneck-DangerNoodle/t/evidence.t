#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use utf8;
use Test::More;
use JSON;
use Encode      qw(decode);
use Digest::SHA qw(sha256_hex);
use Monitoring::Sneck::DangerNoodle::Evidence
  qw(render content_hash pack_content unpack_content file_name);

my %document = (
    version        => 1,
    id             => 12,
    label          => undef,
    created        => '2026-11-01 12:00:00+00',
    created_by     => 'nss:jdoe',
    server_version => '0.0.1',
    filter         => { groups => ['web'] },
    since          => '2026-10-02 12:00:00+00',
    sections       =>
      [qw(instance inventory drift vulns compliance waivers jobs trust)],
    waivers => [
        {
            id          => 3,
            description => 'ssh on a jump host',
            checks      => ['ssh_root'],
            instances   => ['www:web:web-01']
        }
    ],
    vuln_exceptions => [],
    instances       => [
        {
            full_name => 'www:web:web-01',
            instance  => {
                os     => 'Debian',
                paused => JSON::false(),
                groups => [ 'web', 'dmz' ]
            },
            inventory => {
                system   => { hostname => 'web-01', os => 'Debian' },
                packages => [
                    { name => 'lib_curl*', version => '8.9.0' },
                    { name => 'café|pipe', version => '1.0' },
                ],
                users => [],
            },
            drift => {
                system => 'web',
                rows   => [
                    {
                        kind   => 'package',
                        name   => 'curl',
                        status => 'drift',
                        wanted => 'latest',
                        have   => '8.9.0',
                        why    => "two\nlines"
                    }
                ]
            },
            vulns => [
                {
                    package  => 'curl',
                    vuln_id  => 'CVE-2099-0002',
                    severity => 'medium',
                    exposure => 'listening',
                    zz_extra => 1
                }
            ],
            compliance => {
                status  => { ok => 3, failed => 1 },
                results => [
                    {
                        name      => 'ssh_root',
                        state     => 'ok',
                        waived_by => 'central',
                        waiver_id => 3
                    }
                ]
            },
            jobs => [
                {
                    job_id     => 4,
                    task_id    => 9,
                    job_type   => 'shell',
                    created_by => 'nss:jdoe',
                    signed_by  => ['nss:jdoe SHA256:abc'],
                    state      => 'ok'
                }
            ],
            trust => {
                keys => [
                    {
                        source      => 'allowed_signers',
                        fingerprint => 'SHA256:abc',
                        status      => 'current'
                    }
                ],
                settings => undef
            },
        },
    ],
);

# JSON
my $json = render( \%document, 'json' );
unlike( $json, qr/[^\x00-\x7f]/, 'json is ASCII only' );
is_deeply(
    JSON->new->decode($json),
    JSON->new->decode( JSON->new->encode( \%document ) ),
    'json round trips'
);
is( render( \%document, 'json' ), $json, 'json renders the same each time' );
like( $json, qr/"created"[^\n]*\n[^\n]*"created_by"/, 'json keys sorted' );

# Markdown
my $markdown_bytes = render( \%document, 'markdown' );
my $markdown       = decode( 'UTF-8', $markdown_bytes );
like(
    $markdown,
qr/\A# Evidence 12\n\n- id :: 12\n- created :: 2026-11-01 12:00:00\+00\n- created by :: nss:jdoe\n/,
    'markdown header'
);
like(
    $markdown,
    qr/^- filter :: \{"groups":\\\["web"\\\]\}$/m,
    'markdown filter as JSON'
);
like( $markdown, qr/^- instances :: 1$/m, 'markdown instance count' );
like(
    $markdown,
qr/^## Compliance waivers\n\n\| id \| description \| checks \| instances \|$/m,
    'markdown waivers table'
);
like(
    $markdown,
    qr/^## Vulnerability exceptions\n\nNone\.$/m,
    'markdown empty table'
);
like( $markdown, qr/^## www:web:web-01$/m,    'markdown instance heading' );
like( $markdown, qr/^- groups :: web, dmz$/m, 'markdown arrays joined' );
like( $markdown, qr/^- paused :: false$/m,    'markdown booleans' );
like(
    $markdown,
qr/^#### packages\n\n\| name \| version \|\n\|---\|---\|\n\| lib\\_curl\\\* \| 8\.9\.0 \|$/m,
    'markdown escapes formatting'
);
like(
    $markdown,
    qr/^\| café\\\|pipe \| 1\.0 \|$/m,
    'markdown escapes pipes, keeps UTF-8'
);
like(
    $markdown,
    qr/^#### system\n\n- hostname :: web-01$/m,
    'markdown system as pairs'
);
like( $markdown, qr/^#### users\n\nNone\.$/m, 'markdown empty inventory type' );
like(
    $markdown,
    qr/^\| kind \| name \| status \| wanted \| have \| why \|$/m,
    'markdown drift columns in order'
);
like( $markdown, qr/\| two lines \|$/m, 'markdown line breaks flattened' );
like(
    decode(
        'UTF-8',
        render(
            {
                %document,
                vuln_exceptions => [
                    {
                        id          => 4,
                        description => 'no fix yet',
                        state       => 'accepted',
                        vuln_ids    => ['CVE-2099-0002'],
                        cves        => [],
                        packages    => ['curl'],
                        until       => '2099-01-01 23:59:59+00',
                        created_by  => 'nss:asmith',
                        instances   => ['www:web:web-01'],
                        ticket_id   => undef,
                    }
                ]
            },
            'markdown'
        )
    ),
    qr/^\| id \| description \| state \| vuln\\_ids \| cves \| packages \| until \| created\\_by \| instances \| ticket\\_id \|$/m,
    'markdown vuln exception columns in order'
);
like(
    $markdown,
    qr/^\| package \| vuln\\_id \| severity \| exposure \| zz\\_extra \|$/m,
    'markdown other columns after'
);
like(
    $markdown,
    qr/^#### Agent settings\n\nNot reported\.$/m,
    'markdown missing settings'
);
like( $markdown, qr/\n\z/, 'markdown ends in a newline' );

# text
my $text = decode( 'UTF-8', render( \%document, 'text' ) );
like( $text, qr/\AEvidence 12\n===========\n\nid:              12\n/,
    'text header' );
like( $text, qr/^www:web:web-01\n==============$/m, 'text instance heading' );
like( $text, qr/^Inventory\n---------$/m,           'text section heading' );
like(
    $text,
qr/^packages:\n\nname       version\n---------  -------\nlib_curl\*  8\.9\.0\ncafé\|pipe  1\.0$/m,
    'text table lined up'
);
unlike( $text, qr/[ \t]+$/m, 'text has no trailing spaces' );

# only the sections asked for
my %vulns_only = ( %document, sections => ['vulns'] );
my $vulns_text = decode( 'UTF-8', render( \%vulns_only, 'text' ) );
like( $vulns_text, qr/CVE-2099-0002/, 'vulns section' );
unlike( $vulns_text, qr/Inventory|Compliance waivers/, 'without the rest' );

ok( !eval { render( \%document, 'pdf' ); 1 }, 'unknown format refused' );
like( $@, qr/unknown format "pdf"/, 'saying so' );

# hashing, keeping, and naming
is( content_hash($markdown_bytes), sha256_hex($markdown_bytes),
    'content_hash' );
my $packed = pack_content($markdown_bytes);
isnt( $packed, $markdown_bytes, 'pack_content gzips' );
is( unpack_content($packed), $markdown_bytes,
    'unpack_content gives the same bytes' );
is( file_name( 12, undef, 'json' ), 'evidence-12.json', 'file_name' );
is(
    file_name( 13, 'www:web:web-01', 'markdown' ),
    'evidence-13-www_web_web-01.md',
    'file_name with a label'
);
is( file_name( 14, 'web', 'text' ),
    'evidence-14-web.txt', 'file_name for text' );

done_testing;
