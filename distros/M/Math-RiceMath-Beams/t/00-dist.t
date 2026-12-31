#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Carp       qw(croak);
use English    qw(-no_match_vars);
use File::Find qw(find);
use FindBin    qw($Bin);
use Test2::V0;

use Math::RiceMath::Beams ();

my $dist = "$Bin/..";
open my $manifest, '<', "$dist/MANIFEST" or croak "Cannot read MANIFEST: $OS_ERROR";
my @manifest = <$manifest>;
close $manifest or croak "Cannot close MANIFEST: $OS_ERROR";
chomp @manifest;

# MakeMaker adds metadata with comments to MANIFEST and creates local build files.
sub distribution_file {
    my ($name) = @_;
    return 0 if $name =~ /\A(?:META[.](?:yml|json)|MYMETA[.].*)\z/xms;
    return $name !~ m{\A(?:Makefile|pm_to_blib|blib/.*)\z}xms;
}
@manifest = grep { distribution_file($_) } map {s/\s+.*\z//xmsr} @manifest;

my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            if ( -f $File::Find::name ) {
                my $name = substr $File::Find::name, length "$dist/";
                push @files, $name
                    if distribution_file($name);
            }
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@manifest) {
    ok( -f "$dist/$file", "MANIFEST entry exists: $file" );
}

my $cargo_version;
if ( -f "$dist/../Cargo.toml" ) {
    open my $cargo, '<', "$dist/../Cargo.toml" or croak "Cannot read Cargo.toml: $OS_ERROR";
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $cargo_version = $1;
            last;
        }
    }
    close $cargo or croak "Cannot close Cargo.toml: $OS_ERROR";
    ok( defined $cargo_version, 'Cargo.toml has a version' );
    is( $Math::RiceMath::Beams::VERSION =~ s/\A v//xmsr, $cargo_version, 'Perl and Cargo versions agree' );
}
ok( Math::RiceMath::Beams->can('VERSION'), 'module loads' );

# Given the repository checkout, when the CPAN workflow is checked, then publish is tag-only and guarded.
my $workflow = "$dist/../.github/workflows/cpan.yml";
if ( -f $workflow ) {
    pass('CPAN workflow exists');
    open my $workflow_file, '<', $workflow or croak "Cannot read CPAN workflow: $OS_ERROR";
    my $workflow_text = do { local $INPUT_RECORD_SEPARATOR = undef; <$workflow_file> };
    close $workflow_file or croak "Cannot close CPAN workflow: $OS_ERROR";
    like(
        $workflow_text,
        qr/tags:\s*\[[^\]]*v\*[^\]]*perl-v\*/xms,
        'workflow runs on v* and perl-v* tags'
    );
    like( $workflow_text, qr/^\s{2}workflow_dispatch:\s*$/xms, 'workflow supports manual runs' );
    like( $workflow_text, qr/environment:\s*cpan/xms, 'publish uses the cpan environment' );
    like(
        $workflow_text,
        qr/fastapi[.]metacpan[.]org\/v1\/release\/Math-RiceMath-Beams-/xms,
        'publish checks MetaCPAN releases'
    );
    my $publish_start    = index $workflow_text, "  publish:\n";
    my $publish_workflow = $publish_start >= 0 ? substr( $workflow_text, $publish_start ) : q{};
    my $tag_push         = qr/if:\s*github[.]event_name\s*==\s*'push'/xms;
    my $version_tag      = qr/refs\/tags\/v/xms;
    my $perl_tag         = qr/refs\/tags\/perl-v/xms;
    like(
        $publish_workflow,
        qr/$tag_push .*? $version_tag .*? $perl_tag/xms,
        'CPAN upload job is limited to tag pushes'
    );
    my $install_name    = qr/name:\s*Install\s+cpanm\s*\n/xms;
    my $install_comment = qr/(?:[ \t]*\#[^\n]*\n)*/xms;
    my $install_run     = qr/\s*run:\s*[|]?\s*/xms;
    my $install_head    = qr/$install_name$install_comment$install_run/xms;
    my $apt_update      = qr/sudo\s+apt-get\s+update/xms;
    my $apt_install     = qr/sudo\s+apt-get\s+install\s+-y\s+cpanminus/xms;
    my $install_cpanm   = qr/$install_head$apt_update\s+&&\s+$apt_install/xms;
    my $first_cpanm     = index $workflow_text, 'cpanm --notest';
    my $cpanm_setup     = index $workflow_text, 'name: Install cpanm';
    ok( $cpanm_setup >= 0 && $cpanm_setup < $first_cpanm,
        'cpanm is installed before the first call'
    );
    my @installs = $workflow_text =~ /$install_cpanm/xmsg;
    is( scalar @installs, 2, 'each job that calls cpanm installs cpanminus first' );
    my $skip_existing = qr/if:\s*steps[.]metacpan[.]outputs[.]exists\s*!=\s*'true'/xms;
    like(
        $publish_workflow,
        qr/$skip_existing .*? cpan-upload/xms,
        'CPAN upload skips an existing release'
    );
}
else {
    note('CPAN workflow checks require a repository checkout');
}
done_testing;
