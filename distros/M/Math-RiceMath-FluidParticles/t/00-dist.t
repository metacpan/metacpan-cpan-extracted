#!/usr/bin/perl
use strict;
use warnings;

use Carp qw(croak);
use Test2::V0;
use version    ();
use File::Find ();
use FindBin    ();
use File::Spec ();

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

sub is_generated {
    my ($rel) = @_;
    return 1 if $rel =~ m{ \A (?: META [.] (?: yml | json ) | MYMETA [.] ) }xms;
    return 1 if $rel =~ m{ \A (?: Makefile | pm_to_blib | blib / ) }xms and $rel ne 'Makefile.PL';
    return 1 if $rel =~ m{ \A MANIFEST [.] bak \z }xms;
    return 0;
}

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gxms;
            return if is_generated($rel);
            $on_disk{$rel} = 1;
        },
    },
    $root
);

sub read_lines {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "$path: $!";
    chomp @lines;
    return @lines;
}

my %listed = map { $_ => 1 }
    grep { /\S/xms && !is_generated($_) } read_lines( File::Spec->catfile( $root, 'MANIFEST' ) );

is( [ grep { !$listed{$_} } sort keys %on_disk ], [], 'every file is in MANIFEST' );
is( [ grep { !$on_disk{$_} } sort keys %listed ], [], 'every MANIFEST line exists' );

require Math::RiceMath::FluidParticles;
my $got = $Math::RiceMath::FluidParticles::VERSION;
ok( version::is_strict($got), 'VERSION is a strict version' );
my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
if ( -f $cargo ) {
    my ($version) = map { /^version\s*=\s*"([^"]+)"/xms ? $1 : () } read_lines($cargo);
    ( my $plain = $got ) =~ s/\Av//xms;
    is( $plain, $version, 'VERSION equals Cargo.toml' );
}
ok( lives { Math::RiceMath::FluidParticles->import }, 'module loads' );

my $workflow = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
my $repository = File::Spec->catdir( $root, File::Spec->updir, '.git' );
if ( -e $repository ) {
    ok( -f $workflow, 'the CPAN workflow exists' );
}
else {
    diag 'Skipping repository-only workflow checks outside a repository checkout';
}
if ( -f $workflow && -e $repository ) {
    open my $workflow_fh, '<', $workflow or croak "$workflow: $!";
    local $/ = undef;
    my $workflow_text = <$workflow_fh>;
    close $workflow_fh or croak "$workflow: $!";
    like(
        $workflow_text,
        qr/tags:\s*\[\s*['"]v\*['"]\s*,\s*['"]perl-v\*['"]\s*\]/xms,
        'the workflow triggers on v* and perl-v* tags'
    );
    like( $workflow_text, qr/workflow_dispatch/xms,   'the workflow supports manual test runs' );
    like( $workflow_text, qr/environment:\s*cpan/xms, 'publishing uses the cpan environment' );
    like(
        $workflow_text,
        qr/fastapi\.metacpan\.org\/v1\/release/xms,
        'publishing checks MetaCPAN for an existing release'
    );
    like(
        $workflow_text,
        qr/if:\s*github\.event_name\s*==\s*'push'.*?cpan-upload/xms,
        'cpan-upload is gated on tag pushes'
    );
}

done_testing;
