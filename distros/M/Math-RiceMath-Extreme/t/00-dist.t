package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Find ();
use File::Spec;
use FindBin qw($Bin);
use version ();

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $_;
            ( my $p = $File::Find::name ) =~ s{\A(?:\./)?(?:perl/)?}{}xms;
            $on_disk{$p} = 1;
        },
    },
    -d 'perl' ? 'perl' : q{.},
);

my $base = -d 'perl' ? 'perl/' : q{};
open my $fh, '<', "${base}MANIFEST" or croak "MANIFEST: $!";
my @lines = grep {length} map {s/\s+.*\z//xmsr} <$fh>;
close $fh or croak "close: $!";

for my $f ( sort keys %on_disk ) {
    next if $f =~ /\AMETA\.(?:yml|json)\z/xms;
    next if $f =~ m{\A(?:blib|_build|pm_to_blib|Makefile\z|MYMETA|\.git)}xms;
    ok( ( scalar grep { $_ eq $f } @lines ), "$f is in MANIFEST" );
}
for my $l (@lines) {
    ok( -e "${base}$l", "$l exists" );
}

my $cargo = -f 'Cargo.toml' ? 'Cargo.toml' : '../Cargo.toml';
require Math::RiceMath::Extreme;
ok( version::is_strict($Math::RiceMath::Extreme::VERSION), 'strict CPAN version' );
if ( -f $cargo ) {
    open my $cf, '<', $cargo or croak "Cargo.toml: $!";
    my $want;
    while (<$cf>) {
        if (/\A version \s* = \s* "([^"]+)"/xms) { $want = $1; last }
    }
    close $cf or croak "close: $!";
    ( my $number = $Math::RiceMath::Extreme::VERSION ) =~ s/\Av//xms;
    is( $number, $want, 'VERSION equals Cargo.toml' );
}
ok( Math::RiceMath::Extreme->can('import'), 'module loads' );

# Given the repository workflow, when its release rules are read, then CPAN upload is tag-only.
sub check_repository_workflow {
    return if !-e File::Spec->catfile( $Bin, q{..}, q{..}, q{.git} );
    my $workflow_path
        = File::Spec->catfile( $Bin, q{..}, q{..}, q{.github}, q{workflows}, q{cpan.yml} );
    if ( !-f $workflow_path ) {
        fail('CPAN publish workflow exists');
        return;
    }
    open my $wf, '<', $workflow_path or croak "${workflow_path}: $!";
    local $/ = undef;
    my $workflow = <$wf>;
    close $wf or croak "close ${workflow_path}: $!";
    pass('CPAN publish workflow exists');
    is( index( $workflow, 'tags: ["v*", "perl-v*"]' ) >= 0,
        1, 'workflow triggers on both tag forms' );
    is( index( $workflow, "  workflow_dispatch:\n" ) >= 0, 1,
        'workflow supports manual test runs' );
    is( index( $workflow, "    environment: cpan\n" ) >= 0, 1,
        'publish uses the cpan environment' );
    is( index( $workflow, 'fastapi.metacpan.org/v1/release/' ) >= 0, 1, 'publish checks MetaCPAN' );
    is( index( $workflow,
            "if: github.event_name == 'push' && (startsWith(github.ref, 'refs/tags/v') || startsWith(github.ref, 'refs/tags/perl-v'))"
        ) >= 0,
        1,
        'publish job is gated on a tag push'
    );
    is( index( $workflow, 'cpan-upload -u "$PAUSE_USER" -p "$PAUSE_PASSWORD"' ) >= 0,
        1, 'upload uses the PAUSE credentials' );
    return 1;
}
check_repository_workflow();

done_testing;

1;
