package main;

use strict;
use warnings;
use Test2::V0;
use Carp               qw(croak);
use ExtUtils::Manifest ();
use File::Find         ();
use File::Spec         ();
use FindBin            ();
use version            ();
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
require Math::RiceMath::ChemProps;

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

# Generated files of a build or of an unpacked tarball are not part of the source list.
my $build_files = qr{blib/|Makefile\z|Makefile\.old\z|pm_to_blib\z}msx;
my $metadata    = qr{META\.(?:yml|json)\z|MYMETA\.}msx;
my $generated   = qr{\A(?:$build_files|$metadata)}msx;

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gmsx;
            return if $rel =~ $generated;
            $on_disk{$rel} = 1;
        },
    },
    $root,
);

my $manifest = ExtUtils::Manifest::maniread( File::Spec->catfile( $root, 'MANIFEST' ) );
my %listed   = map { $_ => 1 } grep { $_ !~ $generated } keys %{$manifest};

my @unlisted = grep { !$listed{$_} } sort keys %on_disk;
my @missing  = grep { !-e File::Spec->catfile( $root, $_ ) } sort keys %listed;
is( \@unlisted, [], 'every file of perl/ is in MANIFEST' );
is( \@missing,  [], 'every MANIFEST line exists' );

# Given the repository checkout, when Cargo.toml exists, then its version (with a leading v) is the module version.
my $cargo   = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
my $version = $Math::RiceMath::ChemProps::VERSION;
if ( -f $cargo ) {
    open my $cf, '<', $cargo or croak "Cargo.toml: $!";
    my @cargo_lines = <$cf>;
    close $cf or croak "close: $!";
    for my $line (@cargo_lines) {
        if ( $line =~ /^version\s*=\s*"([^"]+)"/msx ) {
            $version = "v$1";
            last;
        }
    }
}
is( $Math::RiceMath::ChemProps::VERSION, $version, '$VERSION equals Cargo.toml version' );
ok( version::is_strict($Math::RiceMath::ChemProps::VERSION), '$VERSION is a strict version' );
ok( Math::RiceMath::ChemProps->can('import'),                'the module loads' );

# Given the repository checkout, when reading the CPAN workflow, then it has safe tag-only publishing rules.
my $workflow = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
if ( -f $cargo ) {
    ok( -f $workflow, 'CPAN workflow exists' );
}
if ( -f $cargo && -f $workflow ) {
    open my $wf, '<', $workflow or croak "$workflow: $!";
    my $text = do { local $/ = undef; <$wf> };
    close $wf or croak "close $workflow: $!";
    like(
        $text,
        qr/tags:\s*\["v\*",\s*"perl-v\*"\]/msx,
        'workflow triggers on v* and perl-v* tags'
    );
    like( $text, qr/^\s{2}workflow_dispatch:\s*$/msx,  'workflow supports manual test runs' );
    like( $text, qr/^\s{4}environment:\s+cpan\s*$/msx, 'publish uses the cpan environment' );
    like(
        $text,
        qr{fastapi\.metacpan\.org/v1/release/Math-RiceMath-ChemProps-}x,
        'workflow checks MetaCPAN for duplicates'
    );
    like( $text, qr/github\.event_name/x, 'publish checks the event name' );
    like( $text, qr{refs/tags/v}x,        'publish requires a v tag' );
    like( $text, qr{refs/tags/perl-v}x,   'publish requires a perl-v tag' );
    like(
        $text,
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"/x,
        'workflow uploads with cpan-upload'
    );
}

done_testing;

1;
