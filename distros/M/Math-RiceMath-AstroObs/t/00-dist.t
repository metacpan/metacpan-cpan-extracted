package main;

use strict;
use warnings;

use Test2::V0;
use Carp       qw(croak);
use File::Find ();
use File::Spec ();
use FindBin    ();

my $dist = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $dist );
            $rel =~ s{\\}{/}gxms;
            $on_disk{$rel} = 1;
        },
    },
    $dist,
);

my %listed;
open my $mf, '<', File::Spec->catfile( $dist, 'MANIFEST' ) or croak "MANIFEST: $!";
while ( my $line = <$mf> ) {
    chomp $line;
    $line =~ s/\s+.*\z//xms;
    next if $line eq q{};
    $listed{$line} = 1;
}
close $mf or croak "MANIFEST: $!";

# Build output of a local make run is not part of the dist.
my @missing = grep { !$listed{$_} }
    grep { !m{\A(?:META\.(?:yml|json)|MYMETA)}xms }
    grep { !m{\A(?:blib|pm_to_blib|Makefile(?:\.old)?|\.git)}xms }
    sort keys %on_disk;
is( \@missing, [], 'every file of perl/ is in MANIFEST' );

my @dangling = grep { !$on_disk{$_} } sort keys %listed;
is( \@dangling, [], 'every MANIFEST line exists' );

my $cargo = File::Spec->catfile( $dist, File::Spec->updir, 'Cargo.toml' );
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
require Math::RiceMath::AstroObs;
pass('Math::RiceMath::AstroObs loads');
if ( -f $cargo ) {
    open my $cf, '<', $cargo or croak "Cargo.toml: $!";
    my $version;
    while ( my $line = <$cf> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) { $version = $1; last }
    }
    close $cf or croak "Cargo.toml: $!";
    my $perl_version = $Math::RiceMath::AstroObs::VERSION;
    $perl_version =~ s/\Av//xms;
    is( $perl_version, $version, 'VERSION equals Cargo.toml' );
}

my $workflow = File::Spec->catfile( $dist, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );

# The workflow lives in the repository only. The standalone tarball test
# runs without .github, so these checks run only when the file exists.
if ( -f $workflow ) {
    ok( 1, 'CPAN publish workflow exists in the repository' );
    open my $wf, '<', $workflow or croak "CPAN workflow: $!";
    local $/ = undef;
    my $text = <$wf>;
    close $wf or croak "CPAN workflow: $!";
    like( $text, qr/\bv\*/xms,                  'workflow matches v tags' );
    like( $text, qr/\bperl-v\*/xms,             'workflow matches perl-v tags' );
    like( $text, qr/workflow_dispatch/xms,      'workflow supports manual test runs' );
    like( $text, qr/environment:\s*cpan/xms,    'publishing uses the cpan environment' );
    like( $text, qr/fastapi\.metacpan\.org/xms, 'workflow checks MetaCPAN duplicates' );
    like(
        $text,
        qr/if:\s*github\.event_name\s*==\s*'push'.*?refs\/tags/xms,
        'publish job is gated to tag pushes'
    );
    like( $text, qr/cpan-upload/xms, 'workflow uploads with cpan-upload' );
}

done_testing;

1;
