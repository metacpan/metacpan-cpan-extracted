package main;

use strict;
use warnings;
use Test2::V0;
use File::Find;
use FindBin qw($Bin);
use File::Spec;
use Carp          qw(croak);
use version       ();
use File::Compare qw(compare);

my $root  = File::Spec->catdir( $Bin, File::Spec->updir );
my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );

my %on_disk;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $_;
            my $rel = File::Spec->abs2rel( $_, $root );
            $rel =~ s{\\}{/}gxms;
            return if $rel =~ m{\Ablib/}xms;
            return if $rel eq 'Makefile' || $rel eq 'pm_to_blib';
            return if $rel =~ m{\A(?:MY)?META\.(?:yml|json)\z}xms;
            $on_disk{$rel} = 1;
        },
    },
    $root
);

open my $mfh, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
chomp( my @raw = <$mfh> );
my @lines = map { ( split /\s+/xms, $_ )[0] } grep {length} @raw;
close $mfh;
my %listed = map { $_ => 1 } @lines;

for my $f ( sort keys %on_disk ) {
    ok( $listed{$f}, "$f is in MANIFEST" );
}
for my $f ( sort keys %listed ) {
    ok( -e File::Spec->catfile( $root, $f ), "MANIFEST line $f exists" );
}

# Given the package version, when parsed, then it is strict v0.1.1.
my $loaded = eval { require Math::RiceMath::UnitsGlue; 1 };
ok( $loaded, 'module loads' );
my $version = $Math::RiceMath::UnitsGlue::VERSION;
ok( version::is_strict($version), 'strict CPAN version' );
is( $version, 'v0.1.1', 'release version' );

# Given a checkout, when compared, then Cargo and Perl versions agree.
if ( -f $cargo ) {
    open my $cfh, '<', $cargo or croak "Cargo.toml: $!";
    my $cargo_version;
    while ( my $line = <$cfh> ) {
        if ( $line =~ m{\Aversion\s*=\s*"([^"]+)"}xms ) { $cargo_version = $1; last }
    }
    close $cfh or croak "close Cargo.toml: $!";
    $version =~ s/\Av//xms;
    is( $version, $cargo_version, 'VERSION equals Cargo.toml' );
}

# Given a checkout, when bundled data is compared, then no bytes have changed.
my $repo        = File::Spec->catdir( $root, File::Spec->updir );
my $in_checkout = -f File::Spec->catfile( $repo, 'Cargo.toml' );

# Given a repository checkout, when the CPAN workflow is inspected, then its triggers and upload guards are checked.
check_cpan_workflow($repo) if $in_checkout;

for my $file (qw(exact.tsv values.tsv values_f32.tsv)) {
    my $bundled = File::Spec->catfile( $Bin, 'fixtures', $file );
    ok( -f $bundled, "$file is bundled" );
    my $source = File::Spec->catfile( $repo, 'tests', 'fixtures', $file );
    is( compare( $bundled, $source ), 0, "$file matches generated fixture" ) if -f $source;
}
for my $file (qw(units.rs signatures.rs)) {
    my $bundled
        = File::Spec->catfile( $root, 'lib', 'Math', 'RiceMath', 'UnitsGlue', 'data', $file );
    ok( -f $bundled, "$file is bundled" );
    my $source = File::Spec->catfile( $repo, 'src', 'generated', $file );
    is( compare( $bundled, $source ), 0, "$file matches generated table" ) if -f $source;
}

sub check_cpan_workflow {
    my ($repository) = @_;
    my $workflow = File::Spec->catfile( $repository, '.github', 'workflows', 'cpan.yml' );
    open my $wfh, '<', $workflow or croak "CPAN workflow: $!";
    my @workflow_lines = <$wfh>;
    close $wfh or croak "close CPAN workflow: $!";
    my $workflow_text  = join q{}, @workflow_lines;
    my $tags_re        = qr{tags:\s*\['v\*',\s*'perl-v\*'\]}xms;
    my $manual_re      = qr{^\s{2}workflow_dispatch:\s*$}xms;
    my $environment_re = qr{^\s{4}environment:\s+cpan\s*$}xms;
    my $push_re        = qr{event_name\s*==\s*'push'}xms;
    my $v_tag_re       = qr{startsWith\(github\.ref,\s*'refs/tags/v'\)}xms;
    my $perl_tag_re    = qr{startsWith\(github\.ref,\s*'refs/tags/perl-v'\)}xms;
    my $url_host_re    = qr{https://fastapi\.metacpan\.org/v1/release/}xms;
    my $url_dist_re    = qr{Math-RiceMath-UnitsGlue-\$version}xms;
    like( $workflow_text, $tags_re,        'workflow triggers on v* and perl-v* tags' );
    like( $workflow_text, $manual_re,      'workflow supports manual dispatch' );
    like( $workflow_text, $environment_re, 'publish uses cpan environment' );
    like( $workflow_text, $push_re,        'publish requires a tag push' );
    like( $workflow_text, $v_tag_re,       'publish accepts v* tags' );
    like( $workflow_text, $perl_tag_re,    'publish accepts perl-v* tags' );
    like( $workflow_text, $url_host_re,    'workflow queries MetaCPAN releases' );
    like( $workflow_text, $url_dist_re,    'workflow queries the distribution version' );
    like(
        $workflow_text,
        qr{cpan-upload\s+-u\s+.*\s+-p\s+}xms,
        'workflow uploads with cpan-upload'
    );
    return;
}

done_testing;

1;
