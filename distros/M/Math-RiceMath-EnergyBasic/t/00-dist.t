package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find;
use File::Spec;
use version ();

my $perl_dir = 'perl';
$perl_dir = '.' if !-d $perl_dir && -f 'MANIFEST';

my %on_disk;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $perl_dir );
            return if $rel =~ m{\A(?:META[.](?:yml|json)|MYMETA[.].*)\z}xms;
            return if $rel =~ m{\A(?:blib/|Makefile(?:[.]old)?\z|pm_to_blib\z)}xms;
            $on_disk{$rel} = 1;
        },
    },
    $perl_dir
);

my %listed;
open my $fh, '<', "$perl_dir/MANIFEST" or croak "cannot open MANIFEST: $!";
while ( my $line = <$fh> ) {
    chomp $line;
    $line =~ s{\s+.*\z}{}xms;
    next if $line eq q{};
    $listed{$line} = 1;
}
close $fh;

is( [ grep { !$listed{$_} } sort keys %on_disk ],      [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !-e "$perl_dir/$_" } sort keys %listed ], [], 'every MANIFEST line exists' );

my $cargo = -f 'Cargo.toml' ? 'Cargo.toml' : -f '../Cargo.toml' ? '../Cargo.toml' : undef;
my $cargo_version;
if ( defined $cargo ) {
    open my $cfh, '<', $cargo or croak "cannot open Cargo.toml: $!";
    while ( my $line = <$cfh> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) {
            $cargo_version = $1;
            last;
        }
    }
    close $cfh;
}

unshift @INC, "$perl_dir/lib", "$perl_dir/t/lib";
require Native;
check_module($cargo_version);

# Repository only: the publish workflow is not in the tarball.
my $workflow_root
    = -f '.github/workflows/cpan.yml'    ? '.'
    : -f '../.github/workflows/cpan.yml' ? '..'
    :                                      undef;
if ( defined $workflow_root ) {
    check_workflow($workflow_root);
}
else {
    ok( 1, 'no repository checkout: the workflow checks are skipped' );
}

done_testing;

# Given the module and its C library, when loaded, then VERSION is strict and equals Cargo.toml.
# Given no C library, when loaded, then these checks skip with the reason.
sub check_module {
    my ($cargo_ver)  = @_;
    my $why          = Native::reason();
    my $module_tests = defined $cargo_ver ? 3 : 2;
SKIP: {
        skip( $why, $module_tests ) if defined $why;
        require Math::RiceMath::EnergyBasic;
        ok( version::is_strict($Math::RiceMath::EnergyBasic::VERSION), 'VERSION is strict' );
        if ( defined $cargo_ver ) {
            ( my $plain = $Math::RiceMath::EnergyBasic::VERSION ) =~ s{\Av}{}xms;
            is( $plain, $cargo_ver, 'VERSION equals Cargo.toml without the leading v' );
        }
        ok( Math::RiceMath::EnergyBasic->can('import'), 'the module loads' );
    }
    return;
}

# Repository only: checks the publish workflow text.
sub check_workflow {
    my ($root) = @_;
    my $wf_path = "$root/.github/workflows/cpan.yml";
    ok( -f $wf_path, 'the CPAN publish workflow exists' );
    open my $wfh, '<', $wf_path or croak "cannot open $wf_path: $!";
    my $wf = do { local $/ = undef; <$wfh> };
    close $wfh or croak "cannot close $wf_path: $!";
    like(
        $wf,
        qr{tags:\s*\[\s*'v\*',\s*'perl-v\*'\s*\]}xms,
        'the workflow triggers on v* and perl-v* tags'
    );
    like( $wf, qr{^\s*workflow_dispatch:}xms, 'the workflow has a workflow_dispatch trigger' );
    like( $wf, qr{environment:\s*cpan\b}xms,  'the publish job uses environment cpan' );
    my $metacpan_host = qr{fastapi[.]metacpan[.]org}xms;
    my $metacpan_path = qr{v1/release/Math-RiceMath-EnergyBasic-}xms;
    like( $wf, $metacpan_host, 'the publish job checks MetaCPAN' );
    like( $wf, $metacpan_path, 'the publish job checks MetaCPAN for a duplicate release' );
    like( $wf, qr{ricemath-energy-basic-capi}xms, 'the workflow builds the C library' );
    like( $wf, qr{make\s+test}xms,                'the workflow tests the unpacked tarball' );
    my ($test_job)    = $wf =~ m{^[ ]{2}test:\n(.*?)^[ ]{2}publish:}xms;
    my ($publish_job) = $wf =~ m{^[ ]{2}publish:\n(.*)\z}xms;
    $publish_job //= q{};
    ok( defined $test_job && $test_job !~ m{cpan-upload}xms, 'the test job never uploads' );
    like( $publish_job, qr{cpan-upload}xms, 'the publish job runs cpan-upload' );
    my $push_only = qr{if:\s*github[.]event_name\s*==\s*'push'}xms;
    my $tag_v     = qr{startsWith\(github[.]ref,\s*'refs/tags/v'\)}xms;
    my $tag_perl  = qr{startsWith\(github[.]ref,\s*'refs/tags/perl-v'\)}xms;
    ok( $publish_job =~ $push_only && $publish_job =~ $tag_v && $publish_job =~ $tag_perl,
        'the publish job runs only on v* and perl-v* tag pushes' );
    return;
}
1;
