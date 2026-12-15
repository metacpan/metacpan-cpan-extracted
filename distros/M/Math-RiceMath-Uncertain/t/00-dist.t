package main;

use strict;
use warnings;
use Test2::V0;
use Carp               qw(croak);
use ExtUtils::Manifest qw(maniread);
use File::Find;
use File::Spec;
use FindBin;
use version ();

my $root          = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $manifest_file = File::Spec->catfile( $root, 'MANIFEST' );

# MakeMaker adds metadata entries and comments when it builds the tarball.
my @listed = grep { !/\A(?:META|MYMETA)[.](?:yml|json)\z/x }
    keys %{ maniread($manifest_file) };

my @found;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}xg;
            return if $rel =~ m{\A(?:blib|pm_to_blib|Makefile\z|MYMETA|META\.)}x;
            push @found, $rel;
        },
    },
    $root
);

is( [ sort @found ], [ sort @listed ], 'MANIFEST lists every file of perl/ and no other' );
ok( -e File::Spec->catfile( $root, $_ ), "listed file exists: $_" ) for @listed;

my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
my $cargo_version;
if ( -e $cargo ) {
    open my $cfh, '<', $cargo or croak "cannot open $cargo: $!";
    while ( my $line = <$cfh> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}x ) { $cargo_version = $1; last }
    }
    close $cfh;
}

sub slurp_raw {
    my ($path) = @_;
    open my $in, '<:raw', $path or croak "cannot open $path: $!";
    local $/ = undef;
    my $text = <$in>;
    close $in or croak "cannot close $path: $!";
    return $text;
}

# Given a repository checkout, when a bundled fixture is compared, then it equals its source.
my $repo       = File::Spec->catdir( $root, File::Spec->updir );
my %source_dir = (
    'cases_arith.json' => 'tools/oracle',
    'cases_math.json'  => 'tools/oracle',
    'core-spec.md'     => 'docs',
    'monte-carlo.md'   => 'docs',
    'mc.rs.txt'        => 'src',
);
my $fixture_dir = File::Spec->catdir( $root, 't', 'fixtures' );
if ( -e $cargo ) {
    opendir my $dh, $fixture_dir or croak "cannot open $fixture_dir: $!";
    my @names = sort grep { !/\A[.]/x } readdir $dh;
    closedir $dh;
    for my $name (@names) {
        my $from     = $source_dir{$name} // 'tests/fixtures';
        my $original = $name eq 'mc.rs.txt' ? 'mc.rs' : $name;
        my $src      = File::Spec->catfile( $repo, split( m{/}x, $from ), $original );
        my $copy     = File::Spec->catfile( $fixture_dir, $name );
        ok( slurp_raw($copy) eq slurp_raw($src), "fixture $name equals its source" );
    }
}

ok( lives { require Math::RiceMath::Uncertain; },            'module loads' );
ok( version::is_strict($Math::RiceMath::Uncertain::VERSION), 'VERSION is a strict version' );
if ( defined $cargo_version ) {
    is( $Math::RiceMath::Uncertain::VERSION =~ s/\Av//xr, $cargo_version =~ s/\Av//xr, 'VERSION equals Cargo.toml version' );
}

my $workflow = File::Spec->catfile( $repo, '.github', 'workflows', 'cpan.yml' );
if ( -e $cargo ) {
    ok( -e $workflow, 'CPAN workflow exists in repository checkout' );
    my $workflow_text = slurp_raw($workflow);
    like(
        $workflow_text,
        qr{ ^ \s+ tags: \s* \[ 'v\*' , \s* 'perl-v\*' \] }mx,
        'CPAN workflow triggers on v and perl-v tags'
    );
    like(
        $workflow_text,
        qr{ ^ \s* workflow_dispatch: \s* $ }mx,
        'CPAN workflow supports manual test runs'
    );
    like(
        $workflow_text,
        qr{ ^ \s* environment: \s* cpan \s* $ }mx,
        'CPAN publish uses the cpan environment'
    );
    my ($publish_condition) = $workflow_text =~ qr{
        ^ \s* if: \s* (.*?) $
    }mx;
    like(
        $publish_condition,
        qr{ github[.]event_name \s* == \s* 'push' }x,
        'CPAN upload requires a push event'
    );
    like(
        $publish_condition,
        qr{ startsWith \( github[.]ref , \s* 'refs/tags/v' \) }x,
        'CPAN upload accepts v tags'
    );
    like(
        $publish_condition,
        qr{ startsWith \( github[.]ref , \s* 'refs/tags/perl-v' \) }x,
        'CPAN upload accepts perl-v tags'
    );
    like(
        $workflow_text,
        qr{ fastapi[.]metacpan[.]org/v1/release/Math-RiceMath-Uncertain- }x,
        'CPAN workflow checks MetaCPAN for duplicate releases'
    );
    like(
        $workflow_text,
        qr{ already \ on \ CPAN ; \ skipping \ upload }x,
        'CPAN workflow skips an existing release'
    );
}

done_testing;

1;
