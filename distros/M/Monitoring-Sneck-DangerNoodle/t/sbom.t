#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use JSON;
use Monitoring::Sneck::DangerNoodle::SBOM;
use Monitoring::Sneck::DangerNoodle::App;

# What a call died with, or '' if it did not.
my $error_of = sub {
    my ($code) = @_;
    my $error = '';
    if ( !eval { $code->(); 1 } ) {
        $error = $EVAL_ERROR;
    }
    return $error;
};

my $sbom = 'Monitoring::Sneck::DangerNoodle::SBOM';
my $purl = $sbom->can('purl');

my $debian = { os_release => 'Debian GNU/Linux 13 (trixie)' };
is(
    $purl->(
        {
            name    => 'libssl3',
            version => '3.5.1-1',
            arch    => 'amd64',
            origin  => 'openssl',
            manager => 'dpkg'
        },
        $debian
    ),
    'pkg:deb/debian/libssl3@3.5.1-1?arch=amd64&upstream=openssl',
    'deb purl'
);
is(
    $purl->(
        {
            name    => 'openssl',
            version => '3.5.1-1',
            arch    => 'amd64',
            origin  => 'openssl',
            manager => 'dpkg'
        },
        $debian
    ),
    'pkg:deb/debian/openssl@3.5.1-1?arch=amd64',
    'deb purl without a different upstream'
);
is(
    $purl->(
        { name => 'libstdc++6', version => '1:14.2-1', manager => 'dpkg' },
        { os_release => 'Ubuntu 24.04.1 LTS' }
    ),
    'pkg:deb/ubuntu/libstdc%2B%2B6@1%3A14.2-1',
    'deb purl encoded, Ubuntu'
);
is(
    $purl->(
        {
            name    => 'bash',
            version => '0:5.1.8-9.el9',
            arch    => 'x86_64',
            manager => 'rpm'
        },
        { os_release => 'Rocky Linux 9.4 (Blue Onyx)' }
    ),
    'pkg:rpm/rocky/bash@5.1.8-9.el9?arch=x86_64',
    'rpm purl, zero epoch dropped'
);
is(
    $purl->(
        { name       => 'shim', version => '2:15.8-1', manager => 'rpm' },
        { os_release => 'Red Hat Enterprise Linux 9.4 (Plow)' }
    ),
    'pkg:rpm/redhat/shim@15.8-1?epoch=2',
    'rpm purl with epoch'
);
is(
    $purl->(
        {
            name    => 'musl',
            version => '1.2.5-r0',
            arch    => 'x86_64',
            manager => 'apk'
        },
        { os_release => 'Alpine Linux v3.20' }
    ),
    'pkg:apk/alpine/musl@1.2.5-r0?arch=x86_64',
    'apk purl'
);
is(
    $purl->(
        { name       => 'pacman', version => '7.0.0-1', manager => 'pacman' },
        { os_release => 'Arch Linux' }
    ),
    'pkg:alpm/arch/pacman@7.0.0-1',
    'alpm purl'
);
is(
    $purl->(
        {
            name    => 'curl',
            version => '8.10.1',
            arch    => 'FreeBSD:14:amd64',
            manager => 'pkg'
        },
        { os_release => 'FreeBSD 14.3-RELEASE-p4' }
    ),
    'pkg:generic/curl@8.10.1?arch=FreeBSD%3A14%3Aamd64',
    'FreeBSD purl is generic'
);
is(
    $purl->(
        {
            name    => 'dev-libs/openssl',
            version => '3.3.2',
            manager => 'portage'
        },
        {}
    ),
    'pkg:generic/dev-libs/openssl@3.3.2',
    'Gentoo purl is generic, category as namespace'
);
is( $sbom->can('distro_namespace')->( 'openSUSE Leap 15.6', 'redhat' ),
    'opensuse', 'openSUSE namespace' );
is( $sbom->can('distro_namespace')->( undef, 'debian' ),
    'debian', 'namespace fallback' );

my @instances = (
    {
        full_name  => 'www:web:web-01',
        hostname   => 'web-01',
        os         => 'linux',
        os_release => 'Debian GNU/Linux 13 (trixie)',
        packages   => [
            {
                name    => 'libssl3',
                version => '3.5.1-1',
                arch    => 'amd64',
                origin  => 'openssl',
                manager => 'dpkg'
            },
            {
                name    => 'openssl',
                version => '3.5.1-1',
                arch    => 'amd64',
                origin  => 'openssl',
                manager => 'dpkg'
            },
            {
                name    => 'zlib1g',
                version => '1:1.3',
                arch    => 'amd64',
                origin  => 'zlib',
                manager => 'dpkg'
            },
        ],
        vulnerabilities => [
            {
                vuln_id       => 'CVE-2025-0001',
                cves          => 'CVE-2025-0001',
                package       => 'openssl',
                severity      => 'high',
                fixed_version => '3.5.2-1',
                source        => 'debsecan',
            },
            {
                vuln_id  => 'GHSA-aaaa',
                cves     => 'CVE-2021-44228',
                package  => 'org.apache.logging.log4j:log4j-core',
                version  => '2.14.1',
                target   => '/opt/app/app.jar',
                severity => 'critical',
                source   => 'trivy',
                url      => 'https://example.org/GHSA-aaaa',
            },
        ],
    },
    {
        full_name  => 'www:web:web-02',
        os_release => 'Debian GNU/Linux 13 (trixie)',
        packages   => [
            {
                name    => 'openssl',
                version => '3.5.1-1',
                arch    => 'amd64',
                origin  => 'openssl',
                manager => 'dpkg'
            }
        ],
        vulnerabilities => [],
    },
);

# every bom-ref unique, and every ref pointing at one
my $check_cyclonedx = sub {
    my ( $bom, $label ) = @_;
    my %refs;
    my $walk;
    $walk = sub {
        foreach my $component ( @{ $_[0] // [] } ) {
            $refs{ $component->{'bom-ref'} }++;
            $walk->( $component->{components} );
        }
    };
    $walk->( [ $bom->{metadata}{component} ] )
      if defined( $bom->{metadata}{component} );
    $walk->( $bom->{components} );
    $refs{ $_->{'bom-ref'} }++ foreach ( @{ $bom->{vulnerabilities} } );
    ok( !grep( { $_ > 1 } values(%refs) ), $label . ' bom-refs unique' );
    my @dangling = grep { !$refs{$_} } (
        ( map { $_->{ref}, @{ $_->{dependsOn} } } @{ $bom->{dependencies} } ),
        (
            map {
                map { $_->{ref} }
                  @{ $_->{affects} }
            } @{ $bom->{vulnerabilities} }
        ),
    );
    is_deeply( \@dangling, [], $label . ' refs resolve' );
    return \%refs;
}; ## end $check_cyclonedx = sub

my $single =
  Monitoring::Sneck::DangerNoodle::SBOM::cyclonedx( [ $instances[0] ] );
is( $single->{bomFormat},   'CycloneDX', 'CycloneDX format' );
is( $single->{specVersion}, '1.6',       'CycloneDX version' );
like(
    $single->{serialNumber},
    qr/\Aurn:uuid:[0-9a-f-]{36}\z/,
    'CycloneDX serial'
);
is( $single->{metadata}{component}{type},
    'device', 'single describes the device' );
is( $single->{metadata}{component}{name}, 'www:web:web-01', 'device name' );
is( scalar( @{ $single->{components} } ),
    4, 'packages plus the language package' );
$check_cyclonedx->( $single, 'single' );
my ($openssl_vuln) =
  grep { $_->{id} eq 'CVE-2025-0001' } @{ $single->{vulnerabilities} };
is( scalar( @{ $openssl_vuln->{affects} } ),
    2, 'source package vuln affects each binary' );
is( $openssl_vuln->{ratings}[0]{severity}, 'high', 'vuln severity' );
is(
    Monitoring::Sneck::DangerNoodle::SBOM::cyclonedx(
        [
            {
                full_name       => 'a:b:c',
                packages        => [ { name => 'x', manager => 'dpkg' } ],
                vulnerabilities => [
                    { vuln_id => 'V1', package => 'x', severity => 'Moderate' }
                ]
            }
        ]
    )->{vulnerabilities}[0]{ratings}[0]{severity},
    'unknown',
    'severity CycloneDX does not take'
);
like( $openssl_vuln->{recommendation}, qr/3\.5\.2-1/, 'vuln fixed version' );
ok( !exists( $openssl_vuln->{references} ), 'no reference repeating the ID' );
my ($log4j) = grep { $_->{id} eq 'GHSA-aaaa' } @{ $single->{vulnerabilities} };
is( $log4j->{references}[0]{id}, 'CVE-2021-44228', 'CVE reference' );
my ($jar) = grep { $_->{name} eq 'org.apache.logging.log4j:log4j-core' }
  @{ $single->{components} };
ok(
    grep(
        {        $_->{name} eq 'dangernoodle:target'
              && $_->{value} eq '/opt/app/app.jar' } @{ $jar->{properties} } ),
    'language package component has its target'
);

my $combined = Monitoring::Sneck::DangerNoodle::SBOM::cyclonedx( \@instances,
    combined => 1 );
is( scalar( @{ $combined->{components} } ),
    2, 'combined has a device per instance' );
is(
    $combined->{components}[1]{components}[0]{'bom-ref'},
    'www:web:web-02/pkg:deb/debian/openssl@3.5.1-1?arch=amd64',
    'combined refs prefixed by instance'
);
$check_cyclonedx->( $combined, 'combined' );

my $check_spdx = sub {
    my ( $doc, $label ) = @_;
    my %ids = ( 'SPDXRef-DOCUMENT' => 1 );
    $ids{ $_->{SPDXID} }++ foreach ( @{ $doc->{packages} } );
    ok( !grep( { $_ > 1 } values(%ids) ), $label . ' SPDXIDs unique' );
    ok( !grep( { !/\ASPDXRef-[A-Za-z0-9.\-]+\z/ } keys(%ids) ),
        $label . ' SPDXIDs valid' );
    my @dangling =
      grep { !$ids{$_} }
      map  { $_->{spdxElementId}, $_->{relatedSpdxElement} }
      @{ $doc->{relationships} };
    is_deeply( \@dangling, [], $label . ' relationships resolve' );
    return
      grep { $_->{relationshipType} eq 'DESCRIBES' } @{ $doc->{relationships} };
}; ## end $check_spdx = sub

my $spdx = Monitoring::Sneck::DangerNoodle::SBOM::spdx( [ $instances[0] ] );
is( $spdx->{spdxVersion}, 'SPDX-2.3',       'SPDX version' );
is( $spdx->{name},        'www:web:web-01', 'SPDX name' );
like( $spdx->{documentNamespace}, qr/\Aurn:uuid:/, 'SPDX namespace' );
is( scalar( $check_spdx->( $spdx, 'SPDX single' ) ),
    1, 'SPDX describes one device' );
my ($libssl) = grep { $_->{name} eq 'libssl3' } @{ $spdx->{packages} };
is(
    $libssl->{externalRefs}[0]{referenceLocator},
    'pkg:deb/debian/libssl3@3.5.1-1?arch=amd64&upstream=openssl',
    'SPDX purl'
);
is( $libssl->{externalRefs}[1]{referenceCategory},
    'SECURITY', 'SPDX vuln reference' );
like(
    $libssl->{externalRefs}[1]{comment},
    qr/CVE-2025-0001, high, fixed in 3\.5\.2-1/,
    'SPDX vuln comment'
);
my $spdx_combined =
  Monitoring::Sneck::DangerNoodle::SBOM::spdx( \@instances, combined => 1 );
is( scalar( $check_spdx->( $spdx_combined, 'SPDX combined' ) ),
    2, 'SPDX combined describes each device' );
is( $spdx_combined->{name}, 'dangernoodle', 'SPDX combined name' );

# the CLI, with the daemon mocked
my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($command) = $app->prepare_command('package');
{
    no warnings qw(redefine once);
    local *Monitoring::Sneck::DangerNoodle::App::Command::package::call =
      sub { return { instances => \@instances } };
    my $dir = tempdir( CLEANUP => 1 );
    $command->action_export( { format => 'cyclonedx', output => $dir } );
    ok( -s $dir . '/www:web:web-01.cdx.json', 'export file per instance' );
    ok( -s $dir . '/www:web:web-02.cdx.json', 'export second instance' );
    my $read = do {
        local $INPUT_RECORD_SEPARATOR;
        open( my $fh, '<', $dir . '/www:web:web-01.cdx.json' ) or die $OS_ERROR;
        <$fh>;
    };
    is( decode_json($read)->{metadata}{component}{name},
        'www:web:web-01', 'export file is that instance' );
    $command->action_export(
        { format => 'spdx', output => $dir . '/all.spdx.json', combined => 1 }
    );
    ok( -s $dir . '/all.spdx.json', 'combined export' );
    like(
        $error_of->( sub { $command->action_export( { format => 'spdx' } ) } ),
        qr/2 instances matched/,
        'several instances need a dir or --combined'
    );
    like(
        $error_of->( sub { $command->action_export( { format => 'xml' } ) } ),
        qr/--format must be/,
        'bad format'
    );
    like(
        $error_of->(
            sub {
                $command->action_export(
                    { format => 'spdx', combined => 1, output => $dir } );
            }
        ),
        qr/is a dir/,
        'combined to a dir'
    );
}

done_testing;
