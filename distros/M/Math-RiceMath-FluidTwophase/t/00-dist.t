package main;

use strict;
use warnings;

use Carp qw(croak);

use Test2::V0;
use File::Find         ();
use ExtUtils::MM       ();
use ExtUtils::Manifest qw(maniread);
use CPAN::Meta::Validator;
use JSON::PP qw(decode_json);
use version  ();

# The test runs from the repository root (prove -I perl/lib -r perl/t).
my $dir  = -d 'perl'      ? 'perl' : '.';
my $root = $dir eq 'perl' ? '.'    : '..';

my %generated = map { $_ => 1 }
    qw(META.yml META.json MYMETA.yml MYMETA.json Makefile Makefile.old pm_to_blib MANIFEST.bak);
my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            if ( -d $File::Find::name ) {
                my $base = $File::Find::name;
                $base =~ s{.*/}{}x;
                $File::Find::prune = 1
                    if $base eq 'blib' || $base =~ /\AMath-RiceMath-FluidTwophase-/x;
                return;
            }
            return if !-f $File::Find::name;
            ( my $rel = $File::Find::name ) =~ s{\A\Q$dir\E/}{}x;
            return if $generated{$rel} || $rel =~ /[.]tar[.]gz\z/x;
            $on_disk{$rel} = 1;
        },
    },
    $dir,
);

my @listed = sort keys %{ maniread("$dir/MANIFEST") };
my %listed = map { $_ => 1 } @listed;

is( [ grep { !$listed{$_} } sort keys %on_disk ], [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !-f "$dir/$_" } @listed ],           [], 'every MANIFEST line exists' );

# Given the package version, when parsed without loading FFI, then it is strict.
my $version = MM->parse_version("$dir/lib/Math/RiceMath/FluidTwophase.pm");
ok( version::is_strict($version), 'strict CPAN version' );
is( $version, 'v0.1.2', 'release version' );
if ( -f "$root/Cargo.toml" ) {
    open my $cargo, '<', "$root/Cargo.toml" or croak "cannot open Cargo.toml: $!";
    my $cargo_version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}x ) { $cargo_version = $1; last }
    }
    close $cargo;
    ( my $plain = $version ) =~ s/\Av//x;
    is( $plain, $cargo_version, 'VERSION equals Cargo.toml version' );
}

# Given a built tarball, when its metadata is loaded, then meta-spec 2 fields survive.
if ( -f "$dir/META.json" ) {
    open my $meta, '<', "$dir/META.json" or croak "cannot open META.json: $!";
    my $data = decode_json( do { local $/ = undef; <$meta> } );
    close $meta or croak "cannot close META.json: $!";
    my $validator = CPAN::Meta::Validator->new($data);
    ok( $validator->is_valid, 'valid distribution metadata' ) or diag $validator->errors;
    is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
    is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
    my %licenses = map { $_ => 1 } @{ $data->{license} };
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
    my $base = 'https://github.com/ricemath/ricemath-fluid-twophase';
    is( $data->{resources},
        {   homepage   => "$base/blob/HEAD/docs/perl.md",
            repository => { type => 'git', url => "$base.git", web => $base },
            bugtracker => { web  => "$base/issues" },
        },
        'distribution resources'
    );
}

# Given the CPAN workflow, when read, then it triggers on tags, checks MetaCPAN and gates the upload.
my $workflow = "$root/.github/workflows/cpan.yml";
if ( -f "$root/Cargo.toml" ) {
    ok( -f $workflow, 'CPAN workflow exists' ) or diag "missing $workflow";

    sub check_workflow {
        my ($path) = @_;
        open my $wf, '<', $path or croak "cannot open $path: $!";
        my $yaml = do { local $/ = undef; <$wf> };
        close $wf or croak "cannot close $path: $!";
        my $metacpan_host   = qr{fastapi\.metacpan\.org/v1/release/}x;
        my $metacpan_name   = qr{Math-RiceMath-FluidTwophase-}x;
        my $upload_command  = qr/cpan-upload\s+-u\s+"\$PAUSE_USER"/x;
        my $upload_password = qr/-p\s+"\$PAUSE_PASSWORD"/x;
        my $push_gate       = qr/if:\s*github\.event_name\s*==\s*'push'/x;
        my $tag_gate        = qr/startsWith\(github\.ref,\s*'refs\/tags\/v'\)/x;
        like(
            $yaml,
            qr/tags:\s*\[\s*"v\*",\s*"perl-v\*"\s*\]/x,
            'workflow triggers on v* and perl-v* tags'
        );
        like( $yaml, qr/^\s*workflow_dispatch:/mx,      'workflow has a manual trigger' );
        like( $yaml, qr/ricemath-fluid-twophase-capi/x, 'workflow builds the C library' );
        like( $yaml, qr/make\s+dist\b/x,                'workflow builds the tarball' );
        like( $yaml, qr/make\s+test\b/x,                'workflow tests the unpacked tarball' );
        like( $yaml, $metacpan_host,                    'workflow checks MetaCPAN releases' );
        like( $yaml, $metacpan_name,                    'workflow checks this distribution' );
        like( $yaml, qr/environment:\s*cpan\b/x,        'publish job uses environment cpan' );
        like( $yaml, $upload_command,                   'upload uses the PAUSE_USER secret' );
        like( $yaml, $upload_password,                  'upload uses the PAUSE_PASSWORD secret' );
        like( $yaml, $push_gate,                        'upload requires a push event' );
        like( $yaml, $tag_gate,                         'upload requires a version tag' );
        return;
    }
    check_workflow($workflow) if -f $workflow;
}
done_testing;
1;
