#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use File::Find ();
use File::Spec ();
use FindBin    ();
use version    ();
use Carp       qw(croak);

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gmsx;
            $on_disk{$rel} = 1;
        },
    },
    $root
);

open my $fh, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
my %listed;
while ( my $line = <$fh> ) {
    chomp $line;
    next if $line eq q{};
    next if $line =~ m{^META[.](?:yml|json)\b}msx;
    $listed{$line} = 1;
}
close $fh or croak "close: $!";

# Build products of a local make run are not part of the dist.
my $product = qr{^(?:blib|pm_to_blib|Makefile(?:\.old)?$|MYMETA)}msx;
my $meta    = qr{^META[.](?:yml|json)$}msx;
my @missing = grep { !$listed{$_} } grep { !m{$product}msx && !m{$meta}msx } sort keys %on_disk;
is( \@missing, [], 'every file of perl/ is in MANIFEST' );

my @dangling = grep { !-e File::Spec->catfile( $root, $_ ) } sort keys %listed;
is( \@dangling, [], 'every MANIFEST line exists' );

my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
my $cargo_version;
if ( -f $cargo ) {
    open my $cfh, '<', $cargo or croak "Cargo.toml: $!";
    while ( my $line = <$cfh> ) {
        if ( $line =~ m{^version\s*=\s*"([^"]+)"}msx ) { $cargo_version = $1; last; }
    }
    close $cfh or croak "close: $!";
}

ok( lives { require Math::RiceMath::Qinfo; },            'module loads' );
ok( version::is_strict($Math::RiceMath::Qinfo::VERSION), 'VERSION is strict' );
if ( defined $cargo_version ) {
    ( my $plain = $Math::RiceMath::Qinfo::VERSION ) =~ s/\Av//msx;
    is( $plain, $cargo_version, 'VERSION equals Cargo.toml' );
}

SKIP: {
    skip 'repository checkout required', 9
        if !defined $cargo_version;
    my $workflow
        = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow, 'CPAN workflow exists' ) or bail_out('CPAN workflow is missing');
    open my $wfh, '<', $workflow or croak "CPAN workflow: $!";
    my $workflow_text = do { local $/ = undef; <$wfh> };
    close $wfh or croak "close CPAN workflow: $!";
    like(
        $workflow_text,
        qr/tags:\s*\['v\*',\s*'perl-v\*'\]/msx,
        'workflow accepts release tag patterns'
    );
    like( $workflow_text, qr/^\s+workflow_dispatch:\s*$/msx, 'workflow supports manual test runs' );
    like( $workflow_text, qr/^\s+environment:\s*cpan\s*$/msx, 'publish uses the cpan environment' );
    like(
        $workflow_text,
        qr/fastapi[.]metacpan[.]org\/v1\/release\//msx,
        'workflow checks MetaCPAN for duplicates'
    );
    my ($publish_guard) = $workflow_text =~ m{^\s+if:\s*(.*?)$}msx;
    my $guard = $publish_guard // q{};
    like( $guard, qr/github[.]event_name\s*==\s*'push'/msx, 'publish requires a push event' );
    like( $guard, qr/startsWith\(github[.]ref,\s*'refs\/tags\/v'\)/msx, 'publish accepts v tags' );
    like(
        $guard,
        qr/startsWith\(github[.]ref,\s*'refs\/tags\/perl-v'\)/msx,
        'publish accepts perl-v tags'
    );
    like(
        $workflow_text,
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"/msx,
        'workflow uploads through cpan-upload'
    );
}

done_testing;

1;
