package main;

use strict;
use warnings;

use Carp qw(croak);

BEGIN {
    if ( eval { require Test2::V0; 1; } ) {
        Test2::V0->import;
    }
    else {
        require Test::More;
        Test::More::plan( skip_all => 'Test2::V0 is not installed' );
    }
}
use File::Find qw(find);
use File::Spec;
use FindBin qw($RealBin);
use version ();

my $dist = File::Spec->catdir( $RealBin, '..' );

sub read_text {
    my ($path) = @_;
    open my $handle, '<:raw', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given the dist, every shipped file is listed and every listed file exists.
my $manifest = read_text( File::Spec->catfile( $dist, 'MANIFEST' ) );
my @listed   = grep { !/\A(?:MY)?META[.](?:yml|json)\z/xms }
    map { ( split /\s+/xms, $_ )[0] } split /\r?\n/xms, $manifest;
my @found;
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $dist );
            my @parts    = File::Spec->splitdir($relative);
            if ( -d $File::Find::name
                && ( $parts[0] eq 'blib' || $parts[0] =~ /\AMath-RiceMath-GraphInvariants-/xms ) )
            {
                $File::Find::prune = 1;
                return;
            }
            return if !-f $File::Find::name;
            return if $relative =~ /\A(?:MY)?META[.](?:yml|json)\z/xms;
            return if $relative =~ /\A(?:Makefile(?:[.]old)?|pm_to_blib)\z/xms;
            return if $relative =~ /\AMath-RiceMath-GraphInvariants-[^\/]+[.]tar[.]gz\z/xms;
            push @found, join q{/}, @parts;
            return;
        },
    },
    $dist,
);
is( [ sort @listed ], [ sort @found ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@listed) {
    ok( -f File::Spec->catfile( $dist, $file ), "Manifest entry exists: $file" );
}

# Given Cargo metadata, the loadable Perl module has the same version.
require Math::RiceMath::GraphInvariants;
pass('Module loads');

# Given the module version, when checked, then it is strict CPAN v0.1.1.
ok( version::is_strict($Math::RiceMath::GraphInvariants::VERSION), 'strict CPAN version' );
is( $Math::RiceMath::GraphInvariants::VERSION, 'v0.1.1', 'CPAN version is v0.1.1' );

# Given the standalone distribution, when inspected, then its oracle tables exist.
for my $name (qw(exact.tsv values.tsv values_f32.tsv)) {
    ok( -f File::Spec->catfile( $RealBin, 'fixtures', $name ), "bundled $name exists" );
}
my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_path ) {
    my $cargo = read_text($cargo_path);
    my ($cargo_version) = $cargo =~ /^version\s*=\s*"([^"]+)"/xms;
    ok( defined $cargo_version, 'Cargo version exists' );
    my $perl_version = version->parse($Math::RiceMath::GraphInvariants::VERSION)->normal;
    is( $perl_version, 'v' . $cargo_version, 'Version matches Cargo.toml' );
}

# Given a repository checkout, when the CPAN workflow is inspected, then manual runs test only.
my $workflow = File::Spec->catfile( $dist, '..', '.github', 'workflows', 'cpan.yml' );
if ( -f File::Spec->catfile( $dist, '..', 'Cargo.toml' ) ) {
    ok( -f $workflow, 'CPAN workflow exists in a repository checkout' );
    my $workflow_text = read_text($workflow);
    like( $workflow_text, qr/tags:\s*\[[^\]]*perl-v\*/xms,    'workflow triggers on perl-v tags' );
    like( $workflow_text, qr/^\s*workflow_dispatch:/xms,      'workflow supports manual runs' );
    like( $workflow_text, qr/^\s*environment:\s*cpan\s*$/xms, 'publish uses cpan environment' );
    my ($publish_gate) = $workflow_text =~ /^[ \t]*if:[ \t]*(.*)$/xm;
    is( $publish_gate,
        q{github.event_name == 'push' && startsWith(github.ref, 'refs/tags/perl-v')},
        'publish is restricted to perl-v tag pushes'
    );
    like( $workflow_text, qr/^\s*run:.*cpan-upload/xms, 'workflow invokes cpan-upload' );
}

# Given bundled tables in a checkout, when compared, then all bytes match their sources.
my $source = File::Spec->catdir( $dist, '..', 'tests' );
if ( -d File::Spec->catdir( $source, 'fixtures' ) ) {
    for my $file ( grep {m{\At/fixtures/}xms} @listed ) {
        my ( undef, undef, $name ) = File::Spec->splitpath($file);
        my $original = File::Spec->catfile( $source, 'fixtures', $name );
        $original = File::Spec->catfile( $source, 'data', $name ) if !-f $original;
        is( read_text( File::Spec->catfile( $dist, $file ) ),
            read_text($original), "$name matches repository bytes" );
    }
}
is( scalar @Math::RiceMath::GraphInvariants::EXPORT_OK, 61, '61 optional functions' );

done_testing();

1;
