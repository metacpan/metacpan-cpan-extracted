package main;

use 5.020;
use strict;
use warnings;

use Carp       qw(croak);
use File::Find qw(find);
use File::Spec;
use version                ();
use FindBin                qw($Bin);
use Math::RiceMath::HtConv ();

require Test2::V0;
Test2::V0->import();

my $dist          = File::Spec->catdir( $Bin, '..' );
my $manifest_path = File::Spec->catfile( $dist, 'MANIFEST' );
open my $manifest_fh, '<', $manifest_path or croak "Cannot open $manifest_path: $!";
my @manifest = <$manifest_fh>;
chomp @manifest;
@manifest = map  { ( split /\s+/xms, $_ )[0] } @manifest;
@manifest = grep { !/\A(?:MY)?META[.](?:yml|json)\z/xms } @manifest;
close $manifest_fh or croak "Cannot close $manifest_path: $!";

my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $relative = join q{/},
                File::Spec->splitdir( File::Spec->abs2rel( $File::Find::name, $dist ) );
            return if $relative =~ m{\Ablib/}xms;
            return if $relative =~ /\A(?:Makefile|pm_to_blib)\z/xms;
            return if $relative =~ /\A(?:MY)?META[.](?:yml|json)\z/xms;
            push @files, $relative;
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_path ) {
    open my $cargo_fh, '<', $cargo_path or croak "Cannot open $cargo_path: $!";
    my $version;
    while ( my $line = <$cargo_fh> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo_fh or croak "Cannot close $cargo_path: $!";
    ok( defined $version, 'Cargo.toml declares a version' );
    my $perl_version = $Math::RiceMath::HtConv::VERSION;
    $perl_version =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl version matches Cargo.toml' );
}
ok( version::is_strict($Math::RiceMath::HtConv::VERSION), 'strict CPAN version' );
ok( Math::RiceMath::HtConv->can('VERSION'),               'module loads' );

# Given the CPAN workflow, when it is read, then it triggers on tags, checks MetaCPAN, and uploads
# only from a tag push in environment cpan. This check runs in a repository checkout only.
my $repo_root   = File::Spec->catdir( $dist, '..' );
my $workflow    = File::Spec->catfile( $repo_root, '.github', 'workflows', 'cpan.yml' );
my $is_checkout = -e File::Spec->catfile( $repo_root, '.git' );
if ($is_checkout) {
    ok( -f $workflow, 'cpan.yml workflow exists' );
    open my $wf_fh, '<', $workflow or croak "Cannot open $workflow: $!";
    my $workflow_text = do { local $/ = undef; <$wf_fh> };
    close $wf_fh or croak "Cannot close $workflow: $!";
    my ( $test_job, $publish_job ) = split /^[ ]{2}publish:\n/xms, $workflow_text, 2;
    $test_job    //= q{};
    $publish_job //= q{};
    like(
        $workflow_text,
        qr/^\s+tags:\s*\[\s*'v\*'\s*,\s*'perl-v\*'\s*\]/xms,
        'cpan.yml triggers on v* and perl-v* tags'
    );
    like( $workflow_text, qr/^ [ ]{2} workflow_dispatch: $/xms, 'cpan.yml has workflow_dispatch' );
    like( $workflow_text, qr/^ [ ]{2} test: $/xms,              'cpan.yml has the test job' );
    like( $workflow_text, qr/ricemath-ht-conv-capi/xms, 'cpan.yml builds ricemath-ht-conv-capi' );
    like( $workflow_text, qr/RICEMATH_HTCONV_LIB/xms,   'cpan.yml tests against the C library' );
    like(
        $workflow_text,
        qr{fastapi\.metacpan\.org/v1/release/Math-RiceMath-HtConv-}xms,
        'cpan.yml checks MetaCPAN for duplicates'
    );
    like(
        $publish_job,
        qr/^ [ ]{4} environment: [ ] cpan $/xms,
        'publish job uses environment cpan'
    );
    like(
        $publish_job,
        qr/^ [ ]{4} if: [ ] github[.]event_name [ ] == [ ] 'push' /xms,
        'publish job requires a tag push'
    );
    like(
        $publish_job,
        qr/startsWith\( github[.]ref, [ ] 'refs\/tags\/v' \)/xms,
        'publish job accepts v* tags'
    );
    like(
        $publish_job,
        qr/startsWith\( github[.]ref, [ ] 'refs\/tags\/perl-v' \)/xms,
        'publish job accepts perl-v* tags'
    );
    like(
        $publish_job,
        qr/cpan-upload [ ] -u [ ] "\$PAUSE_USER" [ ] -p [ ] "\$PAUSE_PASSWORD"/xms,
        'publish job uploads with cpan-upload'
    );
    unlike( $test_job, qr/cpan-upload/xms, 'test job never uploads' );
}
else {
    ok( 1, 'skipped: repository checkout required for cpan.yml' );
}
done_testing();

1;
