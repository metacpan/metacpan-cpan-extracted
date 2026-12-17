package main;

use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use version ();
use File::Find;
use File::Spec;
use FindBin qw($Bin);

my $root = File::Spec->catdir( $Bin, File::Spec->updir );

sub read_lines {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "$path: $!";
    return @lines;
}

sub clean_line {
    my ($line) = @_;
    $line =~ s/\s+\z//msx;
    return $line;
}

my %on_disk;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gmsx;
            return if $rel =~ m{\A(?:MY)?META[.](?:yml|json)\z}msx;
            return if $rel =~ m{\A(?:Makefile|pm_to_blib)\z}msx;
            return if $rel =~ m{\Ablib/}msx;
            $on_disk{$rel} = 1;
            return;
        },
    },
    $root
);

my %listed = map { ( ( split /\s/msx, clean_line($_) )[0] => 1 ) }
    grep {/\S/msx} read_lines( File::Spec->catfile( $root, 'MANIFEST' ) );

for my $f ( sort keys %on_disk ) {
    ok( $listed{$f}, "on disk and in MANIFEST: $f" );
}
for my $f ( sort keys %listed ) {
    next if $f =~ m{\A(?:MY)?META[.](?:yml|json)\z}msx;
    ok( -f File::Spec->catfile( $root, split m{/}msx, $f ), "in MANIFEST and on disk: $f" );
}

my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
ok( lives { require Math::RiceMath::Interp; 1 },          'module loads' );
ok( version::is_strict($Math::RiceMath::Interp::VERSION), 'VERSION is a strict version' );
if ( -f $cargo ) {
    my ($version) = map { /^version\s*=\s*"([^"]+)"/msx ? ($1) : () } read_lines($cargo);
    ( my $have = $Math::RiceMath::Interp::VERSION ) =~ s/\Av//msx;
    is( $have, $version, 'VERSION equals Cargo.toml' );
}

# The CPAN workflow lives in the repository, outside perl/. Check it only in a checkout.
my $workflow = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
SKIP: {
    skip 'repository checkout required'
        if !-e File::Spec->catfile( $root, File::Spec->updir, '.git' );
    ok( -f $workflow, 'cpan.yml exists' );
    my $yml    = join q{}, read_lines($workflow);
    my @checks = (
        [ qr/^\s*tags:\s*\[\s*"v\*",\s*"perl-v\*"\s*\]/msx,  'triggers on v* and perl-v* tags' ],
        [ qr/^\s*workflow_dispatch:/msx,                     'has workflow_dispatch' ],
        [ qr/cargo \s+ build \s+ --locked \s+ --release/msx, 'builds the C library with cargo' ],
        [ qr/-p \s+ ricemath-interp-capi/msx,                'builds ricemath-interp-capi' ],
        [ qr/RICEMATH_INTERP_LIB/msx, 'tests the unpacked tarball against the library' ],
        [   qr{fastapi\.metacpan\.org/v1/release/Math-RiceMath-Interp-}msx,
            'checks MetaCPAN for duplicates'
        ],
        [ qr/environment:\s*cpan/msx, 'uses environment cpan' ],
        [   qr/cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"/msx,
            'uploads with cpan-upload'
        ],
        [ qr/github[.]event_name \s* == \s* 'push'/msx, 'gates the upload on push events' ],
        [ qr{startsWith [(] github[.]ref, \s* 'refs/tags/v'}msx, 'gates the upload on v tags' ],
        [ qr{'refs/tags/perl-v'}msx, 'gates the upload on perl-v tags' ],
    );
    like( $yml, $_->[0], "cpan.yml $_->[1]" ) for @checks;
}

done_testing;

1;
