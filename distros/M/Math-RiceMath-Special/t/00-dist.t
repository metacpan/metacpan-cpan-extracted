package main;

use 5.020;
use strict;
use warnings;
use autodie;

use Test2::V0;
use File::Find qw(find);
use File::Spec;
use FindBin            qw($Bin);
use version            ();
use ExtUtils::Manifest qw(maniread);

# Given the dist, when loaded, then its module and metadata are available.
ok( lives { require Math::RiceMath::Special; }, 'module loads' );

my $dist = File::Spec->catdir( $Bin,  '..' );
my $root = File::Spec->catdir( $dist, '..' );

sub read_file {
    my ($path) = @_;
    open my $handle, '<', $path;
    local $/ = undef;
    my $text = <$handle>;
    close $handle;
    return $text;
}

# Given MANIFEST, when compared with the dist, then both list the same files.
my @manifest = grep { !/\A(?:META[.](?:yml|json)|t\/00-dist[.]t[.]tdy)\z/xms }
    keys %{ maniread( File::Spec->catfile( $dist, 'MANIFEST' ) ) };
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $_;
            my $relative = File::Spec->abs2rel( $_, $dist );
            my $metadata = qr/(?:META[.](?:yml|json)|MYMETA[.].*)/xms;
            my $build    = qr/(?:Makefile|pm_to_blib|blib[\\\/].*)/xms;
            return if $relative =~ /\A(?:$metadata|$build)\z/xms;
            return if $relative eq 't/00-dist.t.tdy';
            push @files, $relative;
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every dist file exactly once' );
for my $entry (@manifest) {
    ok( -f File::Spec->catfile( $dist, $entry ), "MANIFEST entry exists: $entry" );
}

# Given the repository workflow, when inspected, then CPAN uploads are tag-only.
my $workflow_path = File::Spec->catfile( $root, '.github', 'workflows', 'cpan.yml' );
SKIP: {
    skip( 'repository workflow checks require a repository checkout', 13 )
        if !-f $workflow_path;
    my $workflow       = read_file($workflow_path);
    my @workflow_lines = split /\n/xms, $workflow;
    my $workflow_has   = sub {
        my ($pattern) = @_;
        return scalar grep { scalar( $_ =~ $pattern ) } @workflow_lines;
    };
    ok( $workflow_has->(qr/^on:/xms),                   'workflow declares triggers' );
    ok( $workflow_has->(qr/'v\*'/xms),                  'workflow accepts v tags' );
    ok( $workflow_has->(qr/'perl-v\*'/xms),             'workflow accepts perl-v tags' );
    ok( $workflow_has->(qr/^\s+workflow_dispatch:/xms), 'workflow accepts manual dispatch' );
    ok( $workflow_has->(qr{environment:\s+cpan}xms),    'publish job uses cpan environment' );
    ok( $workflow_has->(qr{event_name.*push}xms), 'publish job condition requires a push event' );
    ok( $workflow_has->(qr{fastapi[.]metacpan[.]org}xms),   'workflow checks MetaCPAN' );
    ok( $workflow_has->(qr{Math-RiceMath-Special-}xms),     'workflow checks the release name' );
    ok( $workflow_has->(qr{refs/tags}xms),                  'publish requires a tag push' );
    ok( $workflow_has->(qr{startsWith[(]github[.]ref,}xms), 'publish requires a tag ref' );
    ok( $workflow_has->(qr{refs/tags/v}xms),                'publish accepts v tags' );
    ok( $workflow_has->(qr{refs/tags/perl-v}xms),           'publish accepts perl-v tags' );
    ok( $workflow_has->(qr{cpan-upload}xms),                'workflow uploads with cpan-upload' );
}

# Given Cargo metadata, when compared, then the Perl version matches the crate.
ok( version::is_strict($Math::RiceMath::Special::VERSION), 'strict CPAN version' );
my $cargo_path = File::Spec->catfile( $root, 'Cargo.toml' );
if ( -f $cargo_path ) {
    my $cargo     = read_file($cargo_path);
    my ($package) = $cargo   =~ /\[package\]\s* (.*?) (?:\n\[|\z)/xms;
    my ($version) = $package =~ /^version\s*=\s*"([^"]+)"/xms;
    ok( defined $version, 'Cargo package version is present' );
    my $perl_version = $Math::RiceMath::Special::VERSION;
    $perl_version =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl version equals Cargo version' );
}

done_testing;

1;
