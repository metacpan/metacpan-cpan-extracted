package main;

use strict;
use warnings;

BEGIN {
    if ( !eval { require Test2::V0; 1 } ) {
        print "1..0 # SKIP Test2::V0 is not installed\n";
        exit 0;
    }
    Test2::V0->import();
}
use Carp       qw(croak);
use File::Find qw(find);
use File::Spec;
use ExtUtils::Manifest          qw(maniread);
use FindBin                     qw($Bin);
use Math::RiceMath::Conjunction ();

my $dist = File::Spec->catdir( $Bin, '..' );
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            return if $File::Find::name =~ m{/(?:blib|_build)/}xms;
            return
                if $File::Find::name
                =~ m{/(?:META\.(?:yml|json)|MYMETA\.[^/]+|Makefile|pm_to_blib)\z}xms;
            push @files, File::Spec->abs2rel( $File::Find::name, $dist );
        },
    },
    $dist
);

my $manifest = maniread( File::Spec->catfile( $dist, 'MANIFEST' ) );
my @manifest = grep { !m{\A(?:META\.(?:yml|json)|MYMETA\.[^/]+)\z}xms }
    keys %{$manifest};
is( [ sort @files ], [ sort @manifest ], 'MANIFEST lists exactly the distribution files' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

my $cargo = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo ) {
    open my $cargo_fh, '<', $cargo or croak "Cannot open Cargo.toml: $!";
    my $text = do { local $/ = undef; <$cargo_fh> };
    my ($version) = $text =~ /^ version \s* = \s* " ([^"]+) " /xms;
    close $cargo_fh or croak "Cannot close Cargo.toml: $!";
    ok( defined $version, 'Cargo.toml declares a version' );
    is( $Math::RiceMath::Conjunction::VERSION =~ s/\Av//xmsr,
        $version, 'Perl and Cargo versions match' );
}
is( scalar @Math::RiceMath::Conjunction::EXPORT_OK, 60, 'Parts 2 and 3 export sixty functions' );

if ( -f File::Spec->catfile( $dist, '..', 'Cargo.toml' ) ) {
    my $workflow = File::Spec->catfile( $dist, '..', '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow, 'CPAN workflow exists' ) or bail_out('Missing .github/workflows/cpan.yml');
    open my $workflow_fh, '<', $workflow or croak "Cannot open $workflow: $!";
    my $workflow_text = do { local $/ = undef; <$workflow_fh> };
    close $workflow_fh or croak "Cannot close $workflow: $!";
    like(
        $workflow_text,
        qr/tags:\s*\["v\*",\s*"perl-v\*"\]/xms,
        'workflow triggers on v* and perl-v* tags'
    );
    like( $workflow_text, qr/^\s{2}workflow_dispatch:/xms,   'workflow supports manual test runs' );
    like( $workflow_text, qr/^\s{4}environment:\s+cpan$/xms, 'publish job uses cpan environment' );
    ok( index( $workflow_text,
            'https://fastapi.metacpan.org/v1/release/Math-RiceMath-Conjunction-' ) >= 0,
        'publish job checks MetaCPAN for duplicate releases'
    );
    like(
        $workflow_text,
        qr/^\s{4}if:\s+github\.event_name\ ==\ 'push'/xms,
        'publish job runs on push events only'
    );
    like(
        $workflow_text,
        qr/startsWith\(github\.ref,\ 'refs\/tags\//xms,
        'publish job is gated on tag pushes'
    );
    like(
        $workflow_text,
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"/xms,
        'workflow uploads with the configured PAUSE credentials'
    );
}

done_testing;

1;
