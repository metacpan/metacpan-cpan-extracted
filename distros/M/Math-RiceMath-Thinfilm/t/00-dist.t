package main;

use strict;
use warnings;

use Carp               qw(croak);
use English            qw( -no_match_vars );
use ExtUtils::Manifest qw(maniread);
use File::Find         qw(find);
use FindBin            qw($Bin);
use lib "$Bin/../lib";

# Load the test framework at runtime so perl -c works without optional test dependencies.
require Test2::V0;
Test2::V0->import;

my $dist = "$Bin/..";

sub read_file {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given the dist, when enumerated, then MANIFEST lists exactly its files.
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $name = $File::Find::name;
            $name =~ s{\A\Q$dist\E/}{}xms;
            my $metadata = qr/META[.](?:yml|json)|MYMETA[.][^\/]+/xms;
            return if $name =~ m{\A(?:$metadata|Makefile|pm_to_blib)\z}xms;
            return if $name =~ m{\Ablib/}xms;
            push @files, $name;
        },
    },
    $dist
);
my @manifest = grep { !m{\AMETA[.](?:yml|json)\z}xms }
    keys %{ maniread("$dist/MANIFEST") };
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every dist file exactly once' );
for my $name (@manifest) {
    ok( -f "$dist/$name", "Manifest entry exists: $name" );
}

# Given the module, when loaded, then its version matches the Rust package.
require Math::RiceMath::Thinfilm;
pass('The module loads');
if ( -f "$dist/../Cargo.toml" ) {
    my ($version) = read_file("$dist/../Cargo.toml") =~ /^version\s*=\s*"([^"]+)"/xms;
    ok( defined $version, 'Cargo.toml declares a version' );
    ( my $perl_version = $Math::RiceMath::Thinfilm::VERSION ) =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl and Rust versions match' );
}
is( scalar @Math::RiceMath::Thinfilm::EXPORT_OK,
    116, 'The binding exports 58 functions and their f32 twins' );

# Given the repository workflow, when inspected, then publishing is safe and tag-only.
if ( -e "$dist/../.git" ) {
    my $workflow = read_file("$dist/../.github/workflows/cpan.yml");
    ok( index( $workflow, "on:\n  push:\n    tags: [\"v*\", \"perl-v*\"]\n  workflow_dispatch:" )
            >= 0,
        'CPAN workflow tests both tag patterns and manual runs'
    );
    ok( index( $workflow, "    environment: cpan\n" ) >= 0,
        'CPAN publishing uses the cpan environment'
    );
    ok( index( $workflow, 'https://fastapi.metacpan.org/v1/release/Math-RiceMath-Thinfilm-' ) >= 0,
        'CPAN workflow checks MetaCPAN for an existing release'
    );
    my $tag_condition
        = "if: github.event_name == 'push' && (startsWith(github.ref, 'refs/tags/v') || startsWith(github.ref, 'refs/tags/perl-v'))";
    my $tag_position    = index( $workflow, $tag_condition );
    my $upload_position = index( $workflow, 'cpan-upload -u' );
    ok( $tag_position >= 0 && $upload_position > $tag_position,
        'cpan-upload is gated on v and perl-v tag pushes'
    );
}

done_testing();

1;
