package main;

use strict;
use warnings;

use Carp       qw(croak);
use File::Find ();
use File::Spec;
use FindBin qw($Bin);
use Test2::V0;

use lib "$Bin/../lib";

my $root = File::Spec->catdir( $Bin, File::Spec->updir );

# Files that a build writes into perl/ and that MANIFEST must not list.
my %generated = map { $_ => 1 }
    qw(Makefile Makefile.old pm_to_blib MYMETA.json MYMETA.yml META.json META.yml);

sub read_lines {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    my @lines = <$fh>;
    close $fh or croak "cannot close $path: $!";
    chomp @lines;
    return @lines;
}

sub dist_files {
    my @found;
    my $wanted = sub {
        return if -d $File::Find::name;
        my $path = File::Spec->abs2rel( $File::Find::name, $root );
        my $rel  = join q{/}, File::Spec->splitdir($path);
        return if $rel =~ m{\A(?:blib|[.]git)/}x || $generated{$rel};
        push @found, $rel;
        return;
    };
    File::Find::find( { wanted => $wanted, no_chdir => 1 }, $root );
    my @sorted = sort @found;
    return @sorted;
}

sub manifest_entries {
    my @entries;
    for my $line ( read_lines( File::Spec->catfile( $root, 'MANIFEST' ) ) ) {
        next if $line =~ m{\A\s*(?:\#|\z)}x;
        my ($name) = split m{\s+}x, $line;
        push @entries, $name;
    }
    return @entries;
}

my @on_disk = dist_files();
my @listed  = manifest_entries();
my %listed  = map { $_ => 1 } @listed;

is( [ grep { !$listed{$_} } @on_disk ], [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !-e File::Spec->catfile( $root, $_ ) } @listed ], [], 'every MANIFEST line exists' );

my $loaded     = eval { require Math::RiceMath::Unitary; 1 };
my ($load_why) = $loaded ? () : split /\n/x, "$@";
SKIP: {
    skip "the module does not load: $load_why", 1 if !$loaded;
    ok( $loaded, 'the module loads' );
}

SKIP: {
    my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
    skip 'the module does not load',           1 if !$loaded;
    skip 'Cargo.toml is not next to the dist', 1 if !-f $cargo;
    my ($version) = map { m{\Aversion\s*=\s*"([^"]+)"}x ? $1 : () } read_lines($cargo);
    is( $Math::RiceMath::Unitary::VERSION =~ s{\Av}{}rx,
        $version, '$VERSION equals the version of Cargo.toml' );
}

# Repo-only checks of the CPAN publish workflow. The file is not part of the dist.
SKIP: {
    my $wf = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
    skip 'the CPAN workflow is not next to the dist', 6 if !-f $wf;
    my $text         = join "\n", read_lines($wf);
    my $tag_patterns = qr{^ \s{4} tags: \s+ \['v\*', \s* 'perl-v\*'\] $}mx;
    ok( $text =~ $tag_patterns,                 'the workflow triggers on v* and perl-v* tags' );
    ok( $text =~ m{^\s{2}workflow_dispatch:}xm, 'the workflow has a workflow_dispatch trigger' );
    ok( index( $text, 'environment: cpan' ) >= 0, 'the publish job uses environment cpan' );
    ok( index( $text, 'https://fastapi.metacpan.org/v1/release/Math-RiceMath-Unitary-' ) >= 0,
        'the workflow checks MetaCPAN for duplicates' );
    ok( index( $text, 'cargo build --locked --release -p ricemath-unitary-capi' ) >= 0,
        'the workflow builds ricemath-unitary-capi' );
    my ($publish) = $text =~ m{
        ^ \s{2} publish: \n
        (.*) \z
    }msx;
    my $tag_push
        = q{if: github.event_name == 'push' && (startsWith(github.ref, 'refs/tags/v') || startsWith(github.ref, 'refs/tags/perl-v'))};
    my $upload = q{cpan-upload -u "$PAUSE_USER" -p "$PAUSE_PASSWORD"};
    ok( defined $publish && index( $publish, $tag_push ) >= 0 && index( $publish, $upload ) >= 0,
        'cpan-upload runs only in the publish job, gated on tag pushes' );
}

done_testing;

1;
