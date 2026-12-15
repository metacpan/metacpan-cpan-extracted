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

sub read_file {
    my ($path) = @_;
    open my $handle, '<:raw', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

my @listed = map { ( split /\s+/xms, $_ )[0] }
    split /\n/xms, read_file( File::Spec->catfile( $dist, 'MANIFEST' ) );
@listed = grep { !/\A(?:META\.(?:yml|json)|MYMETA\.[^\/]+)\z/xms } @listed;
my @actual;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $relative = File::Spec->abs2rel( $File::Find::name, $dist );
            $relative =~ s{\\}{/}xmsg;
            return if $relative =~ m{\A(?:blib/|Makefile\z|pm_to_blib\z)}xms;
            return if $relative =~ /\A(?:META\.(?:yml|json)|MYMETA\.[^\/]+)\z/xms;
            push @actual, $relative;
        },
    },
    $dist
);
is( [ sort @listed ], [ sort @actual ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@listed) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

require Math::RiceMath::Algebras;
pass('module loads');
ok( version::is_strict($Math::RiceMath::Algebras::VERSION), 'distribution version is strict' );
is( $Math::RiceMath::Algebras::VERSION, 'v0.1.1', 'distribution version is v0.1.1' );
my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_path ) {
    my ($version) = read_file($cargo_path) =~ /^version\s*=\s*"v?([^"]+)"/xms;
    ok( defined $version, 'Cargo version found' );
    is( version->parse($Math::RiceMath::Algebras::VERSION),
        version->parse("v$version"),
        'module version matches Cargo.toml'
    );
}
my $fixtures  = File::Spec->catdir( $dist, 't',  'fixtures' );
my $originals = File::Spec->catdir( $dist, '..', 'tests', 'fixtures' );
if ( -d $originals ) {
    for my $entry ( grep {m{\At/fixtures/}xms} @listed ) {
        my ($name) = $entry =~ m{/([^/]+)\z}xms;
        my $source = File::Spec->catfile( $originals, $name );
        $source = File::Spec->catfile( $dist, '..', 'tests', 'data', $name ) if !-f $source;
        is( read_file( File::Spec->catfile( $fixtures, $name ) ),
            read_file($source), "bundled fixture matches its source: $name" );
    }
}
is( [ sort @Math::RiceMath::Algebras::EXPORT_OK ],
    [   qw(Signature associator basis_product commutator conj cos cosh cross7 div_left div_right
            dual_acos dual_acosh dual_asin dual_asinh dual_atan dual_atanh dual_cos dual_cosh
            dual_exp_m1 dual_ln_1p dual_powf dual_sin dual_sinh dual_sqrt dual_tan dual_tanh
            exp fit from_null_basis invalid inverse is_alternative is_associative
            is_commutative is_composition is_flexible is_zero_divisor_pair left_mul_matrix ln
            moufang_left moufang_middle moufang_right mul no_value norm powf right_mul_matrix
            scalar_type sin sinh split_cos split_from_polar split_polar split_quaternion_from_matrix
            split_quaternion_kind split_quaternion_to_matrix split_sin split_sqrt
            to_null_basis two_term_zero_divisors)
    ],
    'export list holds exactly the public names'
);

my $workflow_path = File::Spec->catfile( $dist, '..', '.github', 'workflows', 'cpan.yml' );
if ( -f $workflow_path ) {
    my $workflow = read_file($workflow_path);
    ok( $workflow =~ /tags:\s*\[\s*'perl-v\*'\s*,\s*'v\*'\s*\]/xms,
        'cpan workflow triggers on perl-v* and v* tags'
    );
    ok( $workflow =~ /^\s*workflow_dispatch:/xms, 'cpan workflow has a manual trigger' );
    ok( $workflow =~ /environment:\s*cpan\b/xms,  'cpan workflow publishes from environment cpan' );
    my $tag_gate
        = "github.event_name == 'push' && (startsWith(github.ref, 'refs/tags/v') || startsWith(github.ref, 'refs/tags/perl-v'))";
    ok( index( $workflow, $tag_gate ) >= 0, 'cpan publish job runs only on a tag push' );
    ok( $workflow =~ m{fastapi\.metacpan\.org/v1/release/}xms,
        'cpan workflow checks MetaCPAN for a duplicate release'
    );
    ok( $workflow =~ /cpan-upload\s+-u\s+"\$PAUSE_USER"/xms,
        'cpan-upload step uses the PAUSE user secret'
    );
}
else {
    pass('not a clone: cpan workflow check skipped');
}

done_testing;

1;
