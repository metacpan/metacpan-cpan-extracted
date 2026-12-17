package main;

use 5.020;
use strict;
use warnings;
use autodie;

use English    qw( -no_match_vars );
use File::Find qw(find);
use File::Spec;
use ExtUtils::Manifest qw(maniread);
use version            ();
use File::Temp         qw(tempfile);
use FindBin            qw($Bin);
require Test2::V0;
Test2::V0->import();

sub read_file {
    my ($path) = @_;
    open my $handle, '<', $path;
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle;
    return $text;
}

my $dist = File::Spec->catdir( $Bin,  File::Spec->updir() );
my $root = File::Spec->catdir( $dist, File::Spec->updir() );
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            return if $File::Find::name =~ m{ /blib/ }xms;
            return if $File::Find::name =~ m{ /META\.(?:yml|json) \z }xms;
            return if $File::Find::name =~ m{ /MYMETA\. }xms;
            return
                if $File::Find::name =~ m{ /(?:Makefile|pm_to_blib|MANIFEST\.bak) \z }xms;
            push @files, File::Spec->abs2rel( $File::Find::name, $dist );
            return;
        },
    },
    $dist
);

# MakeMaker adds metadata entries with comments to the packaged MANIFEST.
my $manifest = maniread( File::Spec->catfile( $dist, 'MANIFEST' ) );
my @manifest = grep { !/\A(?:META\.(?:yml|json)|MYMETA\.)/xms } keys %{$manifest};
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

my $cargo_path = File::Spec->catfile( $root, 'Cargo.toml' );
my $version;
if ( -f $cargo_path ) {
    ($version) = read_file($cargo_path) =~ /^version \s* = \s* " ([^"]+) "/xms;
    ok( defined $version, 'Cargo.toml declares a version' );
}
use Math::RiceMath::Combustion ();
pass('Math::RiceMath::Combustion loads');
ok( version::is_strict($Math::RiceMath::Combustion::VERSION), 'version is a strict CPAN version' );
if ( defined $version ) {
    ( my $perl_version = $Math::RiceMath::Combustion::VERSION ) =~ s/^v//xms;
    is( $perl_version, $version, 'Perl and Cargo versions agree' );
}
is( [ sort @Math::RiceMath::Combustion::EXPORT_OK ],
    [   sort map { ( $_, $_ . '_f32' ) }
            qw(solve_dense equilibrium_work_len equilibrium_tp mixture_cp_r mixture_h_r mixture_s_r temperature_from_enthalpy temperature_from_entropy equilibrium_hp equilibrium_sp mixture_u_r flame_temperature_hp flame_temperature_uv explosion_pressure_ratio flame_temperature_hp_loss preheat_temperature_hp cj_detonation element_totals stoichiometric_ratio equivalence_ratio reaction_h_r reaction_ln_kp reaction_s_r reaction_cp_r reaction_ln_kc arrhenius_rate reverse_rate_constant rate_of_progress frozen_gamma frozen_sound_speed rocket_frozen characteristic_velocity thrust_coefficient exhaust_velocity area_ratio_from_mach pressure_ratio_from_mach mach_from_area_ratio normal_shock mach_from_shock_pressure_ratio rocket_shifting)
    ],
    'Required export set'
);

my $gate_path = File::Spec->catfile( $root, 'tools', 'gate.sh' );
my $gate      = -f $gate_path ? read_file($gate_path) : q{};
my $start     = index $gate, "\nperl -ne '";
my $end       = index $gate, 'step "Perl: perltidy', $start;
if ( -f $gate_path ) {
    ok( $start >= 0 && $end > $start, 'Gate contains the Perl exception check' );
    my $lint_check = substr $gate, $start, $end - $start;
    my $exception  = '## ' . 'no critic';
    for my $case (
        [ 'use strict;',                              0, 'No exception' ],
        [ "$exception (Policy::Name) -- needed here", 0, 'Named policy and reason' ],
        [ $exception,                                 1, 'Bare exception' ],
        [ "$exception (Policy::Name)",                1, 'Missing reason' ],
        [ "$exception () -- needed here",             1, 'Missing policy' ],
        )
    {
        my ( $source, $fails, $name ) = @{$case};
        my ( $handle, $path ) = tempfile( UNLINK => 1 );
        print {$handle} "$source\n";
        close $handle;
        my $script = 'set -e; perl_files=("$1"); have() { return 1; }; ' . $lint_check;
        my $status = system 'bash', '-c', $script, 'lint-check', $path;
        is( $status != 0 ? 1 : 0, $fails, "$name checked even without perlcritic" );
    }

}

# Given the CPAN workflow, when inspected, then publishing is tag-only and duplicate releases skip.
if ( -e File::Spec->catfile( $root, '.git' ) ) {
    my $workflow_path = File::Spec->catfile( $root, '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow_path, 'CPAN workflow exists' );
    my $workflow = -f $workflow_path ? read_file($workflow_path) : q{};
    like(
        $workflow,
        qr/tags:\s*\[[^\]]*v\*[^\]]*perl-v\*/xms,
        'workflow triggers on v* and perl-v* tags'
    );
    like( $workflow, qr/^\s+workflow_dispatch:\s*$/xms,  'workflow supports manual dispatch' );
    like( $workflow, qr/^\s+environment:\s*cpan\s*$/xms, 'publish uses the cpan environment' );
    like(
        $workflow,
        qr{fastapi \. metacpan \. org / v1 / release / Math-RiceMath-Combustion-}xms,
        'publish checks MetaCPAN for duplicate releases'
    );
    my $publish_start = index $workflow, "  publish:\n";
    ok( $publish_start >= 0, 'publish job exists' );
    my $publish = $publish_start >= 0 ? substr( $workflow, $publish_start ) : q{};
    like( $publish, qr{github\.event_name \s+ == \s+ 'push'}xms, 'publish requires a push event' );
    like(
        $publish,
        qr{refs/tags/v .* refs/tags/perl-v}xms,
        'publish accepts the two release tag prefixes'
    );
    like( $publish // q{}, qr/cpan-upload\s+-u/xms, 'publish uploads with cpan-upload' );

}
else {
    pass('repository-only workflow checks are skipped outside the checkout');
}
done_testing();

1;
