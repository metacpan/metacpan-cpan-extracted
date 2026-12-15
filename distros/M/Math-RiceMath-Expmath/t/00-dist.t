package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp           qw(croak);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Find     qw(find);
use File::Spec;
use version ();

my $dist = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given the dist, when its manifest is read, then it lists exactly the dist files.
my @manifest = map { ( split /\s+/xms, $_ )[0] } grep {m{\S}xms}
    split /\n/xms, read_text( File::Spec->catfile( $dist, 'MANIFEST' ) );
@manifest = grep { !m{\A(?:META[.](?:yml|json)|MYMETA[.].*)\z}xms } @manifest;
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $dist );
            $rel =~ s{\\}{/}xmsg;
            return if $rel =~ m{\A(?:blib|_build)/}xms;
            return if $rel =~ m{\AMETA[.](?:yml|json)\z}xms;
            return if $rel =~ m{\AMYMETA[.]}xms;
            return if $rel =~ m{\AMakefile(?:[.]old)?\z}xms;
            return if $rel =~ m{\A(?:pm_to_blib|MANIFEST[.]bak)\z}xms;
            return if $rel =~ m{[.]tar[.]gz\z}xms;
            push @files, $rel;
            return;
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every dist file exactly once' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "Manifest file exists: $file" );
}

# Given the module, when loaded, then its version matches the Rust package version.
require Math::RiceMath::Expmath;
pass('Math::RiceMath::Expmath loads');
my $perl_version = $Math::RiceMath::Expmath::VERSION;
ok( version::is_strict($perl_version), 'the version is strict' );
my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
SKIP: {
    skip( 'Cargo.toml is not available outside the repository', 2 ) if !-f $cargo_path;
    my ($version) = read_text($cargo_path) =~ /^version\s*=\s*"([^"]+)"/xms;
    ok( defined $version, 'Cargo package version exists' );
    ( my $bare = $perl_version ) =~ s/\Av//xms;
    is( $bare, $version, 'Perl and Cargo versions match' );
}

# Given the repository, when the bundled fixtures are compared, then they equal the sources.
my $source = File::Spec->catdir( $dist, '..', 'tests' );
SKIP: {
    skip( 'tests/fixtures is not available outside the repository', 1 )
        if !-d File::Spec->catdir( $source, 'fixtures' );
    my $checked = 0;
    for my $file ( grep {m{\At/fixtures/}xms} @manifest ) {
        ( my $rel = $file ) =~ s{\At/fixtures/(?:data/)?}{}xms;
        my $dir  = $file =~ m{/data/}xms ? 'data' : 'fixtures';
        my $from = File::Spec->catfile( $source, $dir, $rel );
        is( read_text( File::Spec->catfile( $dist, $file ) ),
            read_text($from), "fixture equals source: $file" );
        $checked++;
    }
    ok( $checked, 'fixtures were compared' );
}

# Given the CPAN workflow, when read, then it triggers on tags, tests the tarball and gates the upload.
SKIP: {
    my $workflow = File::Spec->catfile( $dist, '..', '.github', 'workflows', 'cpan.yml' );
    skip( 'the CPAN workflow is not available outside the repository', 6 ) if !-f $workflow;
    my $text = read_text($workflow);
    like(
        $text,
        qr{^\s*tags:\s*\[\s*'v\*',\s*'perl-v\*'\s*\]}xms,
        'workflow triggers on v* and perl-v* tags'
    );
    like( $text, qr{^\s*workflow_dispatch:}xms, 'workflow has a manual trigger' );
    like( $text, qr{environment:\s*cpan}xms,    'publish job uses environment cpan' );
    like( $text, qr{cpan-upload}xms,            'workflow uses cpan-upload' );
    like( $text, qr{refs/tags/perl-v}xms,       'publish job gates on the perl-v tag' );
    like(
        $text,
        qr{fastapi\.metacpan\.org/v1/release/}xms,
        'publish job checks MetaCPAN for a duplicate'
    );
}

done_testing;

1;
