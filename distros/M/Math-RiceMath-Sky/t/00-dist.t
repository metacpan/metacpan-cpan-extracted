package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find ();
use File::Spec ();
use FindBin    ();
use version    ();

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

# Files that a build or an unpacked tarball adds: they are never in MANIFEST.
sub is_generated {
    my ($rel) = @_;
    return 1 if $rel =~ m{\A(?:blib/|MYMETA[.]|META[.](?:yml|json)\z)}msx;
    return 1 if grep { $rel eq $_ } qw(Makefile Makefile.old pm_to_blib);
    return 0;
}

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $_;
            my $rel = File::Spec->abs2rel( $_, $root );
            $rel =~ s{\\}{/}gmsx;
            return if is_generated($rel);
            $on_disk{$rel} = 1;
        },
    },
    $root,
);

open my $fh, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
my %listed;
while ( my $line = <$fh> ) {
    $line         =~ s/\s+\z//msx;
    next if $line !~ /\S/msx;
    $line         =~ s/\s.*//msx;
    next if is_generated($line);
    $listed{$line} = 1;
}
close $fh;

my @missing_in_manifest = grep { !$listed{$_} } sort keys %on_disk;
my @missing_on_disk     = grep { !$on_disk{$_} } sort keys %listed;
is( \@missing_in_manifest, [], 'every file of perl/ is in MANIFEST' );
is( \@missing_on_disk,     [], 'every MANIFEST line exists' );

my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
my $cargo_version;
if ( -f $cargo ) {
    open my $cfh, '<', $cargo or croak "Cargo.toml: $!";
    while ( my $line = <$cfh> ) {
        if ( $line =~ /^version\s*=\s*"([^"]+)"/msx ) { $cargo_version = $1; last; }
    }
    close $cfh;
}

ok( lives { require Math::RiceMath::Sky; },            'module loads' );
ok( version::is_strict($Math::RiceMath::Sky::VERSION), '$VERSION is a strict version' );
if ( defined $cargo_version ) {
    ( my $plain = $Math::RiceMath::Sky::VERSION ) =~ s/\Av//msx;
    is( $plain, $cargo_version, '$VERSION equals the Cargo.toml version' );
}

my $repository = File::Spec->catdir( $root, File::Spec->updir );
my $workflow   = File::Spec->catfile( $repository, '.github', 'workflows', 'cpan.yml' );
if ( -f $workflow ) {
    pass('CPAN workflow exists in the repository checkout');
    open my $wfh, '<', $workflow or croak "CPAN workflow: $!";
    my $yaml = do { local $/ = undef; <$wfh> };
    close $wfh or croak "CPAN workflow close: $!";
    like(
        $yaml,
        qr/tags:\s*\[[^\]]*'v\*'[^\]]*'perl-v\*'[^\]]*\]/msx,
        'workflow runs for version tags'
    );
    like( $yaml, qr/^\s*workflow_dispatch:\s*$/msx,  'workflow supports manual test runs' );
    like( $yaml, qr/^\s*environment:\s*cpan\s*$/msx, 'publish uses the cpan environment' );
    like( $yaml, qr/fastapi[.]metacpan[.]org/msx,    'publish checks MetaCPAN for duplicates' );
    like( $yaml, qr/if:.*github[.]event_name\s*==\s*'push'/msx,      'upload requires a tag push' );
    like( $yaml, qr/startsWith\(github[.]ref,\s*'refs\/tags\/v'/msx, 'upload accepts v tags' );
    like(
        $yaml,
        qr/startsWith\(github[.]ref,\s*'refs\/tags\/perl-v'/msx,
        'upload accepts perl-v tags'
    );
    like(
        $yaml,
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"/msx,
        'publish uploads with PAUSE credentials'
    );
}

done_testing;

1;
