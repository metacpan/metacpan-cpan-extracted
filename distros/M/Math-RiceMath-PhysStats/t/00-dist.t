package main;

use 5.020;
use strict;
use warnings;

require Test2::V0;
Test2::V0->import;
use autodie            qw(chdir close open);
use ExtUtils::Manifest qw(maniread);
use File::Find         qw(find);
use FindBin            qw($Bin);
use version            ();

chdir "$Bin/..";

# Given the dist, when its manifest is checked, then both file sets agree.
my $manifest = maniread('MANIFEST');
my @files;
find(
    {   wanted => sub {
            return if !-f $File::Find::name;
            ( my $name = $File::Find::name ) =~ s{\A[.]/}{}xms;
            return if $name =~ m{\Ablib/}xms;
            return if $name =~ m{\A(?:Makefile|pm_to_blib)\z}xms;
            return if $name =~ m{\A(?:MY)?META[.](?:yml|json)\z}xms;
            push @files, $name;
        },
        no_chdir => 1,
    },
    '.',
);
my @listed = grep { !/\A(?:MY)?META[.](?:yml|json)\z/xms } keys %{$manifest};
is( [ sort @files ], [ sort @listed ], 'MANIFEST lists every distribution file' );
for my $name ( sort keys %{$manifest} ) {
    ok( -f $name, "manifest entry exists: $name" );
}

# Given Cargo metadata, when the module loads, then its version agrees.
require Math::RiceMath::PhysStats;
pass('module loads');
ok( version::is_strict($Math::RiceMath::PhysStats::VERSION), 'strict CPAN version' );
if ( -f '../Cargo.toml' ) {
    open my $cargo, '<', '../Cargo.toml';
    my $version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo;
    ok( defined $version, 'Cargo version found' );
    is( $Math::RiceMath::PhysStats::VERSION =~ s/\Av//xmsr, $version, 'version matches Cargo.toml' );
}

# Given the repository workflow, when its text is checked, then CPAN uploads are tag-only.
my $workflow_path = '../.github/workflows/cpan.yml';

# The unpacked tarball has no repository root, so this check runs only in the repo.
if ( -d '../.github' ) {
    ok( -f $workflow_path, 'CPAN workflow exists' );
}
if ( -f $workflow_path ) {
    open my $workflow, '<', $workflow_path;
    local $/ = undef;
    my $text = <$workflow>;
    close $workflow;
    like( $text, qr/['"]?v\*['"]?/xms,               'workflow includes v* tags' );
    like( $text, qr/['"]?perl-v\*['"]?/xms,          'workflow includes perl-v* tags' );
    like( $text, qr/^\s*workflow_dispatch\s*:/xms,   'workflow supports manual runs' );
    like( $text, qr/^\s*environment:\s*cpan\s*$/xms, 'publish uses cpan environment' );
    like( $text, qr{fastapi[.]metacpan[.]org/v1/release}xms,
        'workflow checks MetaCPAN duplicates' );
    like( $text, qr{^\s*if:\s*github[.]event_name\s*==\s*'push'}xms, 'publish runs on tag push' );
    like( $text, qr{startsWith\(github[.]ref,\s*'refs/tags/v'}xms,   'publish accepts v tags' );
    like(
        $text,
        qr{startsWith\(github[.]ref,\s*'refs/tags/perl-v'}xms,
        'publish accepts perl-v tags'
    );
    like(
        $text,
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"/xms,
        'workflow uploads with the PAUSE credentials'
    );
}

done_testing();

1;
