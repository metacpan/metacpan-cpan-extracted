#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Carp       qw(croak);
use Cwd        qw(abs_path);
use English    qw(-no_match_vars);
use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);

# Load at runtime so syntax checks also work without the optional test dependency.
use version ();
require Test2::V0;
Test2::V0->import();

my $dist = abs_path( File::Spec->catdir( $Bin, '..' ) );

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

my @manifest = grep { !/\AMETA[.](?:yml|json)\z/xms }
    map { ( split /\s+/xms, $_ )[0] }
    split /\n/xms, read_text( File::Spec->catfile( $dist, 'MANIFEST' ) );
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return $File::Find::prune = 1
                if -d $File::Find::name
                && $File::Find::name =~ m{/blib\z}xms;
            if ( -f $File::Find::name
                && $File::Find::name
                !~ m{/(?:META[.](?:yml|json)|MYMETA[.].*|Makefile|pm_to_blib)\z}xms )
            {
                push @files, File::Spec->abs2rel( $File::Find::name, $dist );
            }
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every dist file exactly once' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "Manifest file exists: $file" );
}

require Math::RiceMath::PlatesShells;
pass('Module loads');
my $cargo_file = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_file ) {
    my ($version) = read_text($cargo_file) =~ /^version \s* = \s* " ([^"]+) " /xms;
    ( my $have = $Math::RiceMath::PlatesShells::VERSION ) =~ s/\Av//xms;
    is( $have, $version, 'Version equals Cargo.toml' );
}
ok( version::is_strict($Math::RiceMath::PlatesShells::VERSION), 'Version is strict' );

# Repo-only: the CPAN publish workflow lives outside perl/, so skip it in the dist tarball.
my $repo_root = File::Spec->catdir( $dist, '..' );
if ( -e File::Spec->catdir( $repo_root, '.git' ) ) {
    my $workflow = File::Spec->catfile( $repo_root, '.github', 'workflows', 'cpan.yml' );

    ok( -f $workflow, 'CPAN workflow exists' );
    my $yaml = -f $workflow ? read_text($workflow) : q{};

    like( $yaml, qr/tags:\s*\[/xms,             'Workflow has a tag trigger list' );
    like( $yaml, qr/'v[*]'.*'perl-v[*]'/xs,     'Workflow triggers on both tag patterns' );
    like( $yaml, qr/^\s*workflow_dispatch:/xms, 'Workflow supports workflow_dispatch' );

    like(
        $yaml,
        qr/cargo\s+build\s+--locked.*ricemath-plates-shells-capi/xs,
        'Workflow builds the C library crate'
    );
    like( $yaml, qr/tar\s+-xzf/xms, 'Workflow unpacks the tarball' );
    like( $yaml, qr/RICEMATH_PLATES_SHELLS_LIB=/xms,
        'Workflow sets the library path for the test' );

    like(
        $yaml,
        qr{fastapi[.]metacpan[.]org/v1/release/}xms,
        'Workflow checks the MetaCPAN release API'
    );
    like(
        $yaml,
        qr/Math-RiceMath-PlatesShells-/xms,
        'Workflow checks this distribution on MetaCPAN'
    );

    like( $yaml, qr/environment:\s*cpan/xms,               'Publish job uses environment cpan' );
    like( $yaml, qr/github[.]event_name\s*==\s*'push'/xms, 'Publish requires a push event' );
    like(
        $yaml,
        qr/startsWith\(github[.]ref,\s*'refs\/tags\/v'\)/xms,
        'Publish requires a v tag ref'
    );
    like(
        $yaml,
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"/xms,
        'Publish uses cpan-upload with PAUSE secrets'
    );
}

done_testing();
