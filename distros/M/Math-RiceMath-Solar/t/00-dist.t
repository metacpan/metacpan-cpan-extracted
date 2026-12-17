package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use version    ();
use Carp       qw(croak);
use File::Find qw(find);
use FindBin    qw($Bin);

my $dist      = "$Bin/..";
my $metadata  = qr/META\.(?:yml|json)|MYMETA\.[^\/]+/xms;
my $build     = qr/Makefile(?:\.old)?|pm_to_blib|blib\/.* /xms;
my $generated = qr{/(?:$metadata|$build)\z}xms;
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            return if $File::Find::name =~ $generated;
            my $path = $File::Find::name;
            $path =~ s{\A\Q$dist\E/}{}xms;
            push @files, $path;
        },
    },
    $dist,
);

ok( -f "$dist/MANIFEST", 'MANIFEST exists' );
if ( -f "$dist/MANIFEST" ) {
    open my $manifest, '<', "$dist/MANIFEST"
        or croak "Cannot read MANIFEST: $!";
    my @manifest = <$manifest>;
    close $manifest or croak "Cannot close MANIFEST: $!";
    chomp @manifest;
    s/\s{2,}.*\z//xms for @manifest;
    @manifest = grep { "/$_" !~ $generated } @manifest;
    is( [ sort @manifest ], [ sort @files ],
        'MANIFEST lists every distribution file exactly once' );
    for my $file (@manifest) {
        ok( -f "$dist/$file", "MANIFEST entry exists: $file" );
    }
}

ok( lives { require Math::RiceMath::Solar; }, 'module loads' );
if ( -f "$dist/../Cargo.toml" ) {
    open my $cargo, '<', "$dist/../Cargo.toml"
        or croak "Cannot read Cargo.toml: $!";
    my $version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\Aversion\s*=\s*"([^"]+)"/xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo or croak "Cannot close Cargo.toml: $!";
    ok( defined $version, 'Cargo.toml declares a version' );
    ( my $perl_version = $Math::RiceMath::Solar::VERSION ) =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl and Cargo versions agree' );
}
ok( version::is_strict($Math::RiceMath::Solar::VERSION), 'VERSION is a strict CPAN version' );

# The workflow lives in the repository. A tarball test run has no checkout.
my $workflow = "$dist/../.github/workflows/cpan.yml";
if ( !-f "$dist/../Cargo.toml" ) {
    pass('CPAN publish workflow check skipped: repository checkout required');
}
ok( -f $workflow, 'CPAN publish workflow exists' ) if -f "$dist/../Cargo.toml";
if ( -f "$dist/../Cargo.toml" && -f $workflow ) {
    open my $wf, '<', $workflow or croak "Cannot read $workflow: $!";
    my $yaml = do { local $/ = undef; <$wf> };
    close $wf or croak "Cannot close $workflow: $!";
    like( $yaml, qr/["']v\*["']/xms,            'workflow triggers on v* tags' );
    like( $yaml, qr/["']perl-v\*["']/xms,       'workflow triggers on perl-v* tags' );
    like( $yaml, qr/^\s*workflow_dispatch:/xms, 'workflow has workflow_dispatch' );
    like( $yaml, qr/environment:\s*cpan\b/xms,  'publish job uses environment cpan' );
    like(
        $yaml,
        qr{fastapi\.metacpan\.org/v1/release/}xms,
        'workflow checks MetaCPAN for duplicates'
    );
    like( $yaml, qr/cpan-upload/xms, 'workflow uploads with cpan-upload' );
    like(
        $yaml,
        qr/startsWith\(github\.ref,\s*'refs\/tags\/v'\)/xms,
        'upload is gated on v tag pushes'
    );
    like( $yaml, qr/github\.event_name\s*==\s*'push'/xms, 'upload is gated on push events' );
    like( $yaml, qr/ricemath-solar-capi/xms,              'workflow builds ricemath-solar-capi' );
}

done_testing;

1;
