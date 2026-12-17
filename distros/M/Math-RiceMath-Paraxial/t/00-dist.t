package main;

use 5.020;
use strict;
use warnings;

use Carp               qw(croak);
use English            qw(-no_match_vars);
use File::Find         qw(find);
use FindBin            qw($Bin);
use version            ();
use CPAN::Meta         ();
use ExtUtils::Manifest qw(maniread);
require Test2::V0;
Test2::V0->import;

my $dist = "$Bin/..";

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given the source dist, when inventoried, then MANIFEST lists exactly its files.
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $path = $File::Find::name;
            $path =~ s{\A\Q$dist/\E}{}xms;
            return if $path =~ m{\A(?:META[.](?:yml|json)|MYMETA[.].*)\z}xms;
            return if $path =~ m{\A(?:Makefile(?:[.]old)?|pm_to_blib|blib/.*)\z}xms;
            push @files, $path;
        },
    },
    $dist,
);
my @manifest = grep { !/\AMETA[.](?:yml|json)\z/xms } keys %{ maniread("$dist/MANIFEST") };
is( [ sort @files ], [ sort @manifest ], 'MANIFEST lists every distribution file once' );
for my $path (@manifest) {
    ok( -f "$dist/$path", "MANIFEST entry exists: $path" );
}

# Given the source module, when loaded, then its version matches the Rust package.
require Math::RiceMath::Paraxial;
pass('module loads');
ok( version::is_strict($Math::RiceMath::Paraxial::VERSION), 'strict CPAN version' );
if ( -f "$dist/../Cargo.toml" ) {
    my ($cargo_version) = read_text("$dist/../Cargo.toml") =~ /^version\s*=\s*"([^"]+)"/xms;
    ok( defined $cargo_version, 'Cargo package version found' );
    ( my $perl_version = $Math::RiceMath::Paraxial::VERSION ) =~ s/\Av//xms;
    is( $perl_version, $cargo_version, 'version matches Cargo.toml' );
}

# Given generated metadata, when validated, then CPAN v2 release fields are complete.
if ( -f "$dist/META.json" ) {
    my $meta = CPAN::Meta->load_file("$dist/META.json");
    ok( $meta, 'CPAN metadata validates' );
    my $data = $meta->as_struct;
    is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
    is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
    is( $data->{license},              [qw(mit apache_2_0)],                  'dual license' );
    is( $data->{resources},
        {   homepage   => 'https://github.com/ricemath/ricemath-paraxial/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-paraxial.git',
                web  => 'https://github.com/ricemath/ricemath-paraxial',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-paraxial/issues' },
        },
        'CPAN resource links'
    );
}

# Given the CPAN workflow, when read, then it triggers on tags and manual runs only as specified.
my $workflow = "$dist/../.github/workflows/cpan.yml";
if ( -f $workflow ) {
    my $yml = read_text($workflow);
    ok( $yml =~ /^\s*tags:\s*\[\s*"v[*]",\s*"perl-v[*]"\s*\]/xms,
        'workflow triggers on v* and perl-v* tags' );
    ok( $yml =~ /^\s*workflow_dispatch:/xms, 'workflow triggers on workflow_dispatch' );
    ok( $yml =~ /ricemath-paraxial-capi/xms, 'workflow builds ricemath-paraxial-capi' );
    ok( $yml =~ /make\s+test/xms,            'workflow tests the unpacked tarball' );
    ok( $yml =~ /fastapi[.]metacpan[.]org\/v1\/release\//xms,
        'workflow checks MetaCPAN for duplicates'
    );
    ok( $yml =~ /environment:\s*cpan\b/xms, 'publish job uses environment cpan' );

    # The upload step must sit in the publish job, after its tag-only condition.
    my ($publish) = $yml =~ /^\s{2}publish:\n(.*)\z/xms;
    ok( defined $publish, 'publish job exists' );
    my $gate
        = q{github.event_name == 'push' && (startsWith(github.ref, 'refs/tags/v') || startsWith(github.ref, 'refs/tags/perl-v'))};
    like( $publish // q{}, qr/\Qif: $gate\E/xms, 'publish runs on tag pushes only' );
    like(
        $publish // q{},
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"/xms,
        'cpan-upload is in the publish job'
    );
    unlike( $yml =~ /^\s{2}test:\n(.*?)^\s{2}publish:/xms ? $1 : q{},
        qr/cpan-upload/xms, 'test job never uploads' );
}

done_testing();

1;
