package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);
use autodie qw(open close);

my $dist = File::Spec->catdir( $Bin,  '..' );
my $root = File::Spec->catdir( $dist, '..' );

# Given the dist, when inspected, then MANIFEST lists exactly its files.
open my $manifest, '<', File::Spec->catfile( $dist, 'MANIFEST' );
my @listed = <$manifest>;
chomp @listed;
@listed = map  { ( split /\s+/xms, $_ )[0] } @listed;
@listed = grep { !/\A(?:MY)?META[.](?:yml|json)\z/xms } @listed;
close $manifest;
my @actual;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            return if $File::Find::name =~ m{/(?:MY)?META[.](?:yml|json)\z}xms;
            return if $File::Find::name =~ m{/(?:Makefile(?:[.]old)?|pm_to_blib)\z|/blib/}xms;
            push @actual, File::Spec->abs2rel( $File::Find::name, $dist );
        },
    },
    $dist
);
is( [ sort @listed ], [ sort @actual ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@listed) {
    ok( -f File::Spec->catfile( $dist, $file ), "$file exists" );
}

# Given the repository, when its CPAN workflow is read, then it publishes only on tags, after a MetaCPAN check.
if ( -e File::Spec->catfile( $root, '.git' ) ) {
    my $wf = File::Spec->catfile( $root, '.github', 'workflows', 'cpan.yml' );
    ok( -f $wf, 'cpan.yml workflow exists' );
    open my $fh, '<', $wf;
    my $yml = do { local $/ = undef; <$fh> };
    close $fh;
    my ( $test_job, $publish_job )
        = $yml =~ /^ [ ]{2} test: \n (.*?) ^ [ ]{2} publish: \n (.*) \z/xms;
    $test_job    //= q{};
    $publish_job //= q{};
    like(
        $yml,
        qr/^ \s* tags: \s* \[ \s* 'v[*]' , \s* 'perl-v[*]' \s* \] /xms,
        'triggers on v* and perl-v* tags'
    );
    like( $yml, qr/^ \s* workflow_dispatch: /xms, 'triggers on workflow_dispatch' );
    like(
        $test_job,
        qr/cargo \s+ build \s+ --locked \s+ --release/xms,
        'test job uses the locked release build'
    );
    like(
        $test_job,
        qr/-p \s+ ricemath-stability-capi/xms,
        'test job builds ricemath-stability-capi'
    );
    like( $test_job, qr/RICEMATH_STABILITY_LIB/xms, 'test job tests against the built library' );
    like( $test_job, qr/make \s+ test/xms, 'test job runs make test on the unpacked tarball' );
    unlike( $test_job, qr/cpan-upload/xms, 'test job never uploads' );
    like( $publish_job, qr/environment: \s* cpan \b/xms, 'publish job uses environment cpan' );
    like(
        $publish_job,
        qr{fastapi[.]metacpan[.]org/v1/release/Math-RiceMath-Stability-}xms,
        'publish job checks MetaCPAN for duplicates'
    );
    like(
        $publish_job,
        qr/if: \s* github[.]event_name \s* == \s* 'push'/xms,
        'publish job requires a tag push event'
    );
    like(
        $publish_job,
        qr/startsWith \( github[.]ref, \s* 'refs\/tags\/v' \)/xms,
        'publish job accepts v* tag pushes'
    );
    like(
        $publish_job,
        qr/startsWith \( github[.]ref, \s* 'refs\/tags\/perl-v' \)/xms,
        'publish job runs only on v* and perl-v* tag pushes'
    );
    like( $publish_job, qr/cpan-upload/xms, 'publish job uploads with cpan-upload' );
}

# Given the module, when loaded, then its version matches the Cargo package.
require Math::RiceMath::Stability;
pass('module loads');
if ( -f File::Spec->catfile( $root, 'Cargo.toml' ) ) {
    open my $cargo, '<', File::Spec->catfile( $root, 'Cargo.toml' );
    my ($version) = map { /\Aversion \s* = \s* "([^"]+)"/xms ? $1 : () } <$cargo>;
    close $cargo;
    ok( defined $version, 'Cargo package version is present' );
    my $perl_version = $Math::RiceMath::Stability::VERSION;
    $perl_version =~ s/\Av//xms;
    is( $perl_version, $version, 'version matches Cargo.toml' );
}

done_testing;

1;
