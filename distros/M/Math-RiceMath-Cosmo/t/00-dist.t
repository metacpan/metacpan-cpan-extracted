package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find ();
use File::Spec ();
use FindBin    ();

my $perl_dir = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $root     = File::Spec->catdir( $perl_dir,     File::Spec->updir );

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $perl_dir );
            $rel =~ s{\\}{/}gx;
            return
                   if $rel =~ m{^(?:blib|_build)/}x
                || $rel    =~ m{^(?:Makefile|Makefile\.old|pm_to_blib)$}x
                || $rel    =~ m{^(?:META\.(?:yml|json)|MYMETA\.\w+)$}x;
            $on_disk{$rel} = 1;
        },
    },
    $perl_dir
);

open my $fh, '<', File::Spec->catfile( $perl_dir, 'MANIFEST' )
    or croak "MANIFEST: $!";
my %listed = map { s/\s+.*//srx => 1 } grep {/\S/x} <$fh>;
close $fh;

is( [ grep { !$listed{$_} } sort keys %on_disk ], [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !-e File::Spec->catfile( $perl_dir, $_ ) } sort keys %listed ],
    [], 'every MANIFEST line exists' );

# The CPAN publish workflow lives in the repository only. A tarball has no .git, so skip there.
my $workflow_file = File::Spec->catfile( $root, '.github', 'workflows', 'cpan.yml' );
SKIP: {
    skip( 'repository checkout required', 1 ) if !-e File::Spec->catfile( $root, '.git' );
    ok( -f $workflow_file, 'the CPAN publish workflow exists' );
    open my $wf, '<', $workflow_file or croak "cpan.yml: $!";
    my $workflow;
    {
        local $/ = undef;
        $workflow = <$wf>;
    }
    close $wf;
    like(
        $workflow,
        qr/^\s*tags:\s*\[\s*'v\*'\s*,\s*'perl-v\*'\s*\]/mx,
        'cpan.yml triggers on v* and perl-v* tags'
    );
    like( $workflow, qr/^\s*workflow_dispatch:/mx, 'cpan.yml has workflow_dispatch' );
    like(
        $workflow,
        qr{ cargo\ build\ --locked\ --release\ -p\ ricemath-cosmo-capi }x,
        'cpan.yml builds ricemath-cosmo-capi'
    );
    like(
        $workflow,
        qr{
        fastapi \. metacpan \. org /v1/release/Math-RiceMath-Cosmo-
    }x,
        'cpan.yml checks MetaCPAN for duplicates'
    );
    like( $workflow, qr{ environment: \s* cpan }mx, 'cpan.yml uses environment cpan' );

    my $publish_job = '';
    my $in_publish  = 0;
    for my $line ( split /\n/x, $workflow ) {
        if ( $line eq '  publish:' ) {
            $in_publish = 1;
        }
        elsif ( $in_publish && $line =~ /^  \w+:/x ) {
            last;
        }
        $publish_job .= "$line\n" if $in_publish;
    }
    like(
        $publish_job,
        qr{ if: \s* github\.event_name \s* == \s* 'push' }x,
        'publish requires a tag push'
    );
    like(
        $publish_job,
        qr{ startsWith\( \s* github\.ref, \s* 'refs/tags/v' \s* \) }x,
        'publish accepts v* tags'
    );
    like(
        $publish_job,
        qr{ startsWith\( \s* github\.ref, \s* 'refs/tags/perl-v' \s* \) }x,
        'publish accepts perl-v* tags'
    );
    like( $publish_job, qr{ cpan-upload }x, 'tag publish job uploads with cpan-upload' );
}

require Math::RiceMath::Cosmo;
require version;
ok( version::is_strict($Math::RiceMath::Cosmo::VERSION), '$VERSION is a strict CPAN version' );

# The version of Cargo.toml is checked only inside the repository.
my $cargo_file = File::Spec->catfile( $root, 'Cargo.toml' );
if ( -f $cargo_file ) {
    open my $cargo, '<', $cargo_file or croak "Cargo.toml: $!";
    my $cargo_version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /^version\s*=\s*"([^"]+)"/x ) {
            $cargo_version = $1;
            last;
        }
    }
    close $cargo;
    ( my $perl_version = $Math::RiceMath::Cosmo::VERSION ) =~ s/^v//x;
    is( $perl_version, $cargo_version, '$VERSION equals Cargo.toml' );
}
ok( Math::RiceMath::Cosmo->can('import'), 'the module loads' );
done_testing;

1;
