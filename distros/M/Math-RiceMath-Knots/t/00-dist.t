package main;

use strict;
use warnings;

use Test2::V0;
use Carp       qw(croak);
use File::Find ();
use File::Spec ();
use FindBin    ();
use version    ();
use lib "$FindBin::Bin/../lib";

my $perl_dir = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

sub slurp_raw {
    my ($path) = @_;
    open my $fh, '<:raw', $path or croak "$path: $!";
    my $bytes = do { local $/ = undef; <$fh> };
    close $fh or croak "$path: $!";
    return $bytes;
}

my @files;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $_;
            my $rel = File::Spec->abs2rel( $_, $perl_dir );
            $rel =~ s{\\}{/}gxms;
            push @files, $rel;
        },
    },
    $perl_dir
);
my $generated = qr{\A(?:MY)?META\.(?:yml|json)\z}xms;
my $built     = qr{\A(?:Makefile(?:\.old)?|pm_to_blib|blib/.*)\z}xms;
@files = sort grep { $_ !~ $generated && $_ !~ $built } @files;

open my $mf, '<', File::Spec->catfile( $perl_dir, 'MANIFEST' ) or croak "MANIFEST: $!";
my @listed = sort grep { length && $_ !~ $generated }
    map { ( split m{\s}xms )[0] // q{} } <$mf>;
close $mf or croak "MANIFEST: $!";

is( \@listed, \@files, 'MANIFEST lists exactly the files of perl/' );
for my $name (@listed) {
    ok( -f File::Spec->catfile( $perl_dir, $name ), "MANIFEST line exists: $name" );
}

my $cargo = File::Spec->catfile( $perl_dir, File::Spec->updir, 'Cargo.toml' );
ok( lives { require Math::RiceMath::Knots },             'module loads' );
ok( version::is_strict($Math::RiceMath::Knots::VERSION), 'VERSION is strict' );
if ( -f $cargo ) {
    open my $cf, '<', $cargo or croak "Cargo.toml: $!";
    my $cargo_version;
    while ( my $line = <$cf> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) { $cargo_version = $1; last }
    }
    close $cf or croak "Cargo.toml: $!";
    is( $Math::RiceMath::Knots::VERSION =~ s{\Av}{}xmsr, $cargo_version, 'VERSION equals Cargo.toml' );
}

my $source_fixtures = File::Spec->catdir( $perl_dir, File::Spec->updir, 'tests', 'fixtures' );
if ( -d $source_fixtures ) {
    my $bundled = File::Spec->catdir( $perl_dir, 't', 'fixtures' );
    opendir my $dh, $bundled or croak "fixtures: $!";
    my @names = sort grep { -f File::Spec->catfile( $bundled, $_ ) } readdir $dh;
    closedir $dh or croak "fixtures: $!";
    ok( scalar @names, 'fixtures are bundled' );
    for my $name (@names) {
        my @pair = map { slurp_raw( File::Spec->catfile( $_, $name ) ) } $bundled, $source_fixtures;
        ok( $pair[0] eq $pair[1], "fixture $name equals tests/fixtures" );
    }
}

my $workflow
    = File::Spec->catfile( $perl_dir, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
if (   -f File::Spec->catfile( $perl_dir, File::Spec->updir, '.git' )
    || -f File::Spec->catfile( $perl_dir, File::Spec->updir, '.git', 'HEAD' ) )
{
    ok( -f $workflow, 'CPAN workflow exists in a repository clone' );
    my $yaml = slurp_raw($workflow);
    like( $yaml, qr{tags:\s*\["v\*",\s*"perl-v\*"\]}xms, 'workflow runs on v* and perl-v* tags' );
    like( $yaml, qr{workflow_dispatch:}xms,              'workflow supports manual test runs' );
    like( $yaml, qr{environment:\s*cpan}xms,             'publish job uses the cpan environment' );
    like(
        $yaml,
        qr{if:\s*github\.event_name\s*==\s*'push'}xms,
        'publish requires a tag push event'
    );
    like( $yaml, qr{startsWith\(github\.ref,\s*'refs/tags/v'\)}xms, 'publish accepts v tags' );
    like(
        $yaml,
        qr{startsWith\(github\.ref,\s*'refs/tags/perl-v'\)}xms,
        'publish accepts perl-v tags'
    );
    like( $yaml, qr{cpan-upload}xms, 'workflow uploads with cpan-upload' );
    like(
        $yaml,
        qr{fastapi\.metacpan\.org/v1/release/}xms,
        'workflow checks MetaCPAN for duplicate releases'
    );
    like(
        $yaml,
        qr{archive_version="\$\(basename\s+"\$archive"\s+\.tar\.gz\)"}xms,
        'workflow compares tag and archive versions'
    );
}

done_testing;

1;
