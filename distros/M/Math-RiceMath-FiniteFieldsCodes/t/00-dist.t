package main;

use strict;
use warnings;

use Carp qw(croak);

# Runtime loading keeps syntax checks available without the optional test dependency.
require Test2::V0;
use File::Find    qw(find);
use File::Compare qw(compare);
use File::Spec;
use FindBin qw($Bin);
use version ();

my $dist          = File::Spec->catdir( $Bin, '..' );
my $manifest_path = File::Spec->catfile( $dist, 'MANIFEST' );
open my $manifest_handle, '<', $manifest_path or croak "Cannot open $manifest_path: $!";
my @manifest = <$manifest_handle>;
close $manifest_handle or croak "Cannot close $manifest_path: $!";
chomp @manifest;
s{ \s .* \z }{}xms for @manifest;

sub generated {
    my ($path) = @_;
    my %generated = map { $_ => 1 }
        qw(META.json META.yml MYMETA.json MYMETA.yml Makefile Makefile.old pm_to_blib);
    return exists $generated{$path};
}
@manifest = grep { !generated($_) } @manifest;

my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            if (-d $File::Find::name
                && (   $File::Find::name =~ m{[/\\] blib \z}xms
                    || $File::Find::name
                    =~ m{[/\\] Math-RiceMath-FiniteFieldsCodes-v[0-9.]+ \z}xms )
                )
            {
                $File::Find::prune = 1;
                return;
            }
            return if !-f $File::Find::name;
            my $relative = File::Spec->abs2rel( $File::Find::name, $dist );
            $relative =~ s{\\}{/}gxms;
            push @files, $relative if !generated($relative);
            return;
        },
    },
    $dist
);
Test2::V0::is(
    [ sort @manifest ],
    [ sort @files ],
    'MANIFEST lists every distribution file exactly once'
);
for my $entry (@manifest) {
    Test2::V0::ok( -f File::Spec->catfile( $dist, $entry ), "Manifest entry exists: $entry" );
}

require Math::RiceMath::FiniteFieldsCodes;
Test2::V0::pass('The module loads');
Test2::V0::ok( version::is_strict($Math::RiceMath::FiniteFieldsCodes::VERSION),
    'Distribution version is strict' );
Test2::V0::is( $Math::RiceMath::FiniteFieldsCodes::VERSION, 'v0.1.1', 'Release version' );

my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_path ) {
    open my $cargo_handle, '<', $cargo_path or croak "Cannot open $cargo_path: $!";
    my ($cargo_version) = map { /\A version \s* = \s* " ([^"]+) " /xms ? $1 : () } <$cargo_handle>;
    close $cargo_handle or croak "Cannot close $cargo_path: $!";
    Test2::V0::is(
        version->parse($Math::RiceMath::FiniteFieldsCodes::VERSION),
        version->parse( 'v' . $cargo_version ),
        'Version matches Cargo.toml'
    );
}

my $repository_tests = File::Spec->catdir( $dist, '..', 'tests' );
if ( -d File::Spec->catdir( $repository_tests, 'fixtures' ) ) {
    my $fixtures = File::Spec->catdir( $Bin, 'fixtures' );
    opendir my $directory, $fixtures or croak "Cannot open $fixtures: $!";
    my @bundled = grep { !/\A [.] /xms } readdir $directory;
    closedir $directory or croak "Cannot close $fixtures: $!";
    for my $file (@bundled) {
        my $source = File::Spec->catfile( $repository_tests,
            $file eq 'values.tsv' ? 'fixtures' : 'data', $file );
        Test2::V0::is( compare( File::Spec->catfile( $fixtures, $file ), $source ),
            0, "Bundled fixture equals its generated source: $file" );
    }
}

# The workflow checks run in a sub so that the main code stays within the complexity limit.
sub check_cpan_workflow {
    my ($dist_root) = @_;
    my $workflow_path = File::Spec->catfile( $dist_root, '..', '.github', 'workflows', 'cpan.yml' );
    if ( -f File::Spec->catfile( $dist_root, '..', 'Cargo.toml' ) ) {
        Test2::V0::ok( -f $workflow_path, 'CPAN workflow exists in the repository checkout' );
        open my $workflow_handle, '<', $workflow_path
            or croak "Cannot open $workflow_path: $!";
        my $workflow = do { local $/ = undef; <$workflow_handle> };
        close $workflow_handle or croak "Cannot close $workflow_path: $!";
        Test2::V0::like( $workflow, qr/"v\*",\s*"perl-v\*"/xms,
            'CPAN workflow accepts v and perl-v tags' );
        Test2::V0::like( $workflow, qr/\bworkflow_dispatch\b/xms,
            'CPAN workflow supports manual test runs' );
        Test2::V0::like(
            $workflow,
            qr/^\s+environment:\s*cpan\s*$/xms,
            'CPAN upload uses the cpan environment'
        );
        my $push_gate  = qr/if:\s*github\.event_name\s*==\s*'push'/xms;
        my $v_tag_gate = qr/startsWith\(github\.ref,\s*'refs\/tags\/v'\)/xms;
        my $perl_gate  = qr/startsWith\(github\.ref,\s*'refs\/tags\/perl-v'\)/xms;
        Test2::V0::like(
            $workflow,
            qr/$push_gate .*? $v_tag_gate .*? $perl_gate/xms,
            'CPAN upload is limited to a pushed v or perl-v tag'
        );
        Test2::V0::like(
            $workflow,
            qr{fastapi\.metacpan\.org/v1/release/}xms,
            'CPAN upload checks MetaCPAN for an existing release'
        );
    }
    return;
}
check_cpan_workflow($dist);

Test2::V0::done_testing();

1;
