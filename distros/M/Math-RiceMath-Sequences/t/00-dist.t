package main;

use strict;
use warnings;
use Test2::V0;
use Carp          qw(croak);
use File::Compare qw(compare);
use File::Find    ();
use File::Spec    ();
use FindBin       ();
use version       ();

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            if ( -d $File::Find::name ) {
                $File::Find::prune = 1 if $File::Find::name eq File::Spec->catdir( $root, 'blib' );
                return;
            }
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gxms;
            return if $rel =~ /\A(?:META[.](?:yml|json)|MYMETA[.].*|Makefile|pm_to_blib)\z/xms;
            $on_disk{$rel} = 1;
        },
    },
    $root,
);

open my $mh, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
my %listed;
while ( my $line = <$mh> ) {
    chomp $line;
    next if $line eq q{};
    $line =~ s/\s.*//xms;
    $listed{$line} = 1;
}
close $mh or croak "close: $!";

is( [ grep { !$listed{$_} } sort keys %on_disk ], [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !-e File::Spec->catfile( $root, $_ ) } sort keys %listed ],
    [], 'every MANIFEST line exists' );

my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
require Math::RiceMath::Sequences;

# Given a module version, when parsed, then it is the strict release version.
ok( version::is_strict($Math::RiceMath::Sequences::VERSION), 'VERSION is strict CPAN syntax' );
is( $Math::RiceMath::Sequences::VERSION, 'v0.1.1', 'VERSION is v0.1.1' );
if ( -f $cargo ) {
    open my $ch, '<', $cargo or croak "Cargo.toml: $!";
    my $cargo_version;
    while ( my $line = <$ch> ) {
        if ( $line =~ /^version\s*=\s*"([^"]+)"/xms ) { $cargo_version = $1; last; }
    }
    close $ch or croak "close: $!";
    is( version->parse($Math::RiceMath::Sequences::VERSION)->normal,
        version->parse($cargo_version)->normal,
        'VERSION equals Cargo.toml'
    );
}

# Given bundled fixtures in a checkout, when compared, then every byte matches its source.
my $fixtures = File::Spec->catdir( $root, File::Spec->updir, 'tests', 'fixtures' );
if ( -d $fixtures ) {
    for my $file ( sort grep {m{\At/fixtures/}xms} keys %listed ) {
        my $name = $file;
        $name =~ s{\At/fixtures/}{}xms;
        is( compare( File::Spec->catfile( $root, $file ), File::Spec->catfile( $fixtures, $name ) ),
            0,
            "bundled $name equals the generated fixture"
        );
    }
}

# Given a repository checkout, when the CPAN workflow is inspected, then it has safe tag and duplicate-release gates.
my $workflow = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
if ( -f $workflow ) {
    open my $wf, '<', $workflow or croak "CPAN workflow: $!";
    my $text = do { local $/ = undef; <$wf> };
    close $wf or croak "close CPAN workflow: $!";
    like( $text, qr/tags:\s*\["v\*",\s*"perl-v\*"\]/xms, 'workflow triggers on v* and perl-v*' );
    like( $text, qr/^\s{2}workflow_dispatch:\s*$/xms,    'workflow supports manual dispatch' );
    like( $text, qr/^\s{4}environment:\s*cpan\s*$/xms,   'publish uses the cpan environment' );
    like(
        $text,
        qr/github[.]event_name\s*==\s*'push'.*refs\/tags\/(?:v|perl-v)/xms,
        'publish is gated on tag pushes'
    );
    like(
        $text,
        qr/fastapi[.]metacpan[.]org\/v1\/release/xms,
        'workflow checks MetaCPAN for an existing release'
    );
    like(
        $text,
        qr/steps[.]release[.]outputs[.]exists/xms,
        'existing releases skip the upload step'
    );
    like( $text, qr/cpan-upload/xms, 'workflow has a CPAN upload command' );
}
ok( Math::RiceMath::Sequences->can('VERSION'), 'the module loads' );

done_testing;

1;
