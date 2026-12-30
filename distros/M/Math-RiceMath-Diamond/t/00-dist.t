package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Find;

# Tests run from the repository root (prove -I perl/lib -r perl/t).
my $root = -d 'perl'       ? 'perl' : '.';
my $top  = $root eq 'perl' ? q{.}   : q{..};

my $generated = qr{\A(?:META\.(?:yml|json)|MYMETA\..*)\z}x;
my $built     = qr{\A(?:Makefile(?:\.old)?|pm_to_blib|blib/.*)\z}x;
my %on_disk;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            ( my $rel = $File::Find::name ) =~ s{\A\Q$root\E/}{}x;
            return if $rel =~ $generated || $rel =~ $built;
            $on_disk{$rel} = 1;
        },
    },
    $root,
);

open my $fh, '<', "$root/MANIFEST" or croak "MANIFEST: $!";
my %listed;
while ( my $line = <$fh> ) {
    chomp $line;
    next if $line !~ /\S/x;
    $line         =~ s/\s{2,}.*\z//x;
    next if $line =~ m{\AMETA\.(?:yml|json)\z}x;
    $listed{$line} = 1;
}
close $fh;

is( [ sort grep { !$listed{$_} } keys %on_disk ],  [], 'every file of perl/ is in MANIFEST' );
is( [ sort grep { !-e "$root/$_" } keys %listed ], [], 'every MANIFEST line exists' );

require Math::RiceMath::Diamond;
if ( -f "$top/Cargo.toml" ) {
    open my $cargo, '<', "$top/Cargo.toml" or croak "Cargo.toml: $!";
    my ($version) = map { /\Aversion\s*=\s*"([^"]+)"/x ? $1 : () } <$cargo>;
    close $cargo;
    ( my $have = $Math::RiceMath::Diamond::VERSION ) =~ s/\Av//x;
    is( $have, $version, 'VERSION equals Cargo.toml' );
}
ok( Math::RiceMath::Diamond->can('import'), 'the module loads' );

# The release workflow exists only in a repository checkout, not in the unpacked tarball.
my $workflow = "$top/.github/workflows/cpan.yml";
SKIP: {
    skip( 'repository checkout required', 8 ) if !-f $workflow;
    open my $wf, '<', $workflow or croak "$workflow: $!";
    my $yml = do { local $/ = undef; <$wf> };
    close $wf or croak "$workflow: $!";
    like( $yml, qr{^\s*-\s*"v\*"}mx,          'the workflow triggers on v* tags' );
    like( $yml, qr{^\s*-\s*"perl-v\*"}mx,     'the workflow triggers on perl-v* tags' );
    like( $yml, qr{^\s*workflow_dispatch:}mx, 'the workflow has workflow_dispatch' );
    like( $yml, qr{environment:\s*cpan}x,     'the publish job uses environment cpan' );
    like(
        $yml,
        qr{fastapi\.metacpan\.org/v1/release/}x,
        'the workflow checks MetaCPAN for duplicates'
    );
    like( $yml, qr{cpan-upload\s+-u\s+"\$PAUSE_USER"}x, 'the workflow uploads with cpan-upload' );
    my $push_gate = qr{if:\s*github\.event_name\s*==\s*'push'}x;
    my $tag_gate  = qr{startsWith\(github\.ref,\s*'refs/tags/v'\)}x;
    like( $yml, $push_gate, 'the publish job runs only on a push' );
    like( $yml, $tag_gate,  'the publish job runs only on a tag push' );
    unlike( $yml, qr{pull_request}x, 'the workflow has no pull_request trigger' );
}

done_testing;

1;
