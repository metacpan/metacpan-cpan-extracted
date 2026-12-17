package main;

use 5.020;
use strict;
use warnings;

use Carp               qw(croak);
use Cwd                qw(abs_path getcwd);
use ExtUtils::Manifest qw(manifind);
use File::Spec;
use FindBin qw($Bin);

# Load at runtime so perl -c also works without the optional test dependency.
require Test2::V0;
Test2::V0->import();

my $dist          = abs_path( File::Spec->catdir( $Bin, '..' ) );
my $manifest_path = File::Spec->catfile( $dist, 'MANIFEST' );
open my $manifest, '<', $manifest_path or croak "Cannot open $manifest_path: $!";
my @listed = <$manifest>;
chomp @listed;
s/[ \t].*\z//xms for @listed;
@listed = grep { !/\A(?:META[.](?:yml|json)|MYMETA[.].*)\z/xms } @listed;
close $manifest or croak "Cannot close $manifest_path: $!";

my $here = getcwd();
chdir $dist or croak "Cannot enter $dist: $!";
my @files = grep {
           !/\A(?:META|MYMETA)[.]/xms
        && !/\AMakefile(?:[.]old)?\z/xms
        && $_ ne 'pm_to_blib'
        && !m{\Ablib[/\\]}xms
} keys %{ manifind() };
chdir $here or croak "Cannot return to $here: $!";
is( [ sort @listed ], [ sort @files ], 'MANIFEST lists every dist file exactly once' );
for my $file (@listed) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

require Math::RiceMath::Orbit;
pass('Math::RiceMath::Orbit loads');

my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_path ) {
    open my $cargo, '<', $cargo_path or croak "Cannot open $cargo_path: $!";
    my $version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo or croak "Cannot close $cargo_path: $!";
    ok( defined $version, 'Cargo.toml declares a version' );
    my $perl_version = $Math::RiceMath::Orbit::VERSION;
    $perl_version =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl and Cargo versions match' );
}
my @names
    = qw(true_from_eccentric eccentric_from_true mean_from_eccentric true_from_hyperbolic hyperbolic_from_true mean_from_hyperbolic eccentric_from_mean hyperbolic_from_mean true_from_parabolic_mean parabolic_mean_from_true true_from_mean stumpff_c2 stumpff_c3 classical_to_state state_to_classical equinoctial_to_state state_to_equinoctial classical_to_equinoctial equinoctial_to_classical propagate j2_rates hohmann bielliptic plane_change combined_plane_change universal_anomaly sun_synchronous_inclination lambert classical_to_delaunay delaunay_to_classical flight_path_angle radius_at_true speed_at_true true_at_radius mean_longitude_from_true eccentric_longitude_from_mean true_longitude_from_mean nodal_period apsidal_period sun_synchronous_semi_major_axis time_of_flight true_at_time lambert_multi lambert_min_energy lambert_parabolic_time departure_delta_v phasing rendezvous_phase_angle propagate_j2_secular add sub scale dot cross norm);
is( [ sort @Math::RiceMath::Orbit::EXPORT_OK ],
    [ sort map { ( $_, "${_}_f32" ) } @names ],
    'Exactly the 110 public names are exported'
);

if ( -e File::Spec->catdir( $dist, '..', '.git' ) ) {
    my $workflow = File::Spec->catfile( $dist, '..', '.github', 'workflows', 'cpan.yml' );
    open my $workflow_file, '<', $workflow or croak "Cannot open $workflow: $!";
    my $workflow_text = do { local $/ = undef; <$workflow_file> };
    close $workflow_file or croak "Cannot close $workflow: $!";
    ok( -f $workflow, 'CPAN workflow exists' );
    like( $workflow_text, qr/\bv\*/xms,                    'workflow includes v* tags' );
    like( $workflow_text, qr/\bperl-v\*/xms,               'workflow includes perl-v* tags' );
    like( $workflow_text, qr/workflow_dispatch/xms,        'workflow supports manual test runs' );
    like( $workflow_text, qr/environment:\s*cpan/xms,      'publish job uses cpan environment' );
    like( $workflow_text, qr/fastapi[.]metacpan[.]org/xms, 'workflow checks MetaCPAN duplicates' );
    my $publish_start = index( $workflow_text, "\n  publish:\n" );
    ok( $publish_start >= 0, "workflow has a publish job" );
    my $publish_job = substr( $workflow_text, $publish_start );
    like(
        $publish_job,
        qr/if:.*github[.]event_name\s*==\s*'push'/xms,
        'publish condition requires a tag push'
    );
    like( $publish_job,   qr/refs\/tags\/v/xms,      'publish condition accepts v tags' );
    like( $publish_job,   qr/refs\/tags\/perl-v/xms, 'publish condition accepts perl-v tags' );
    like( $workflow_text, qr/cpan-upload/xms,        'workflow uploads with cpan-upload' );
}

done_testing();

1;
