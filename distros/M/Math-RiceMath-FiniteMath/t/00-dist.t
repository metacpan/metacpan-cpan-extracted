package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin            qw($Bin);
use File::Find         ();
use version            ();
use File::Spec         ();
use ExtUtils::Manifest qw(maniread);

my $root = File::Spec->catdir( $Bin, File::Spec->updir );

sub slurp {
    my ($path) = @_;
    open my $sfh, q{<:raw}, $path or croak "$path: $!";
    local $/ = undef;
    my $data = <$sfh>;
    close $sfh or croak "close: $!";
    return $data;
}

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gmsx;
            $on_disk{$rel} = 1;
        },
    },
    $root
);
my $build_files = qr{\A(?:blib/|pm_to_blib\z|Makefile(?:[.]old)?\z)}msx;
my $meta_files  = qr{\A(?:META|MYMETA)[.](?:yml|json)\z}msx;
delete @on_disk{
    grep { m{$build_files}msx || m{$meta_files}msx }
        keys %on_disk
};

my %listed = %{ maniread("$root/MANIFEST") };
delete @listed{ grep {m{$meta_files}msx} keys %listed };

is( [ grep { !exists $listed{$_} } sort keys %on_disk ], [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !-e "$root/$_" } sort keys %listed ],       [], 'every MANIFEST line exists' );

my $cargo;
my $cargo_file = File::Spec->catfile( $root, File::Spec->updir, q{Cargo.toml} );
if ( -e $cargo_file ) {
    open my $cfh, q{<}, $cargo_file or croak "Cargo.toml: $!";
    while (<$cfh>) {
        if (m{^version\s*=\s*"([^"]+)"}msx) { $cargo = $1; last }
    }
    close $cfh or croak "close: $!";
}

ok( lives { require Math::RiceMath::FiniteMath },             'the module loads' );
ok( version::is_strict($Math::RiceMath::FiniteMath::VERSION), q{VERSION is strict} );
if ( defined $cargo ) {
    ( my $v = $Math::RiceMath::FiniteMath::VERSION ) =~ s{\Av}{}msx;
    is( $v, $cargo, q{VERSION equals Cargo.toml} );
}

my $workflow = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
subtest 'repository-only checks' => sub {
    skip_all(q{repository checkout required}) if !-e $workflow;
    {
        my $workflow_text = slurp($workflow);
        like(
            $workflow_text,
            qr/tags:\s*\["v\*",\s*"perl-v\*"\]/msx,
            'workflow triggers on v* and perl-v* tags'
        );
        like(
            $workflow_text,
            qr/^\s*workflow_dispatch:\s*$/msx,
            'workflow supports manual test runs'
        );
        like(
            $workflow_text,
            qr/^\s*environment:\s*cpan\s*$/msx,
            'publish uses the cpan environment'
        );
        ( my $publish_condition ) = $workflow_text =~ m{^\s*if:\s*(.+)$}mx;
        $publish_condition =~ s{\s+}{}gmsx;
        like(
            $publish_condition,
            qr/github\.event_name\s*==\s*'push'/msx,
            'publish requires a tag push event'
        );
        like(
            $publish_condition,
            qr/startsWith\(github\.ref,'refs\/tags\/v'\)/msx,
            'publish accepts v tags'
        );
        like(
            $publish_condition,
            qr/startsWith\(github\.ref,'refs\/tags\/perl-v'\)/msx,
            'publish accepts perl-v tags'
        );
        like(
            $workflow_text,
            qr/fastapi\.metacpan\.org\/v1\/release\//msx,
            'workflow checks MetaCPAN for duplicate releases'
        );
        like( $workflow_text, qr/cpan-upload/msx, 'workflow uploads with cpan-upload' );
    }

    # Given the repository fixtures, when compared, then each bundled copy is byte-equal.
    my $repo_fixtures = File::Spec->catdir( $root, File::Spec->updir, q{tests}, q{fixtures} );
    if ( -d $repo_fixtures ) {
        my $bundled = File::Spec->catdir( $root, q{t}, q{fixtures} );
        opendir my $dh, $bundled or croak "fixtures: $!";
        my @names = grep { !m{\A[.]}msx } readdir $dh;
        closedir $dh;
        for my $name ( sort @names ) {
            is( slurp( File::Spec->catfile( $bundled,       $name ) ),
                slurp( File::Spec->catfile( $repo_fixtures, $name ) ),
                "fixture $name is byte-equal"
            );
        }
    }
};
done_testing;

1;
