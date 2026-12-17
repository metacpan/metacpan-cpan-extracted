package main;

use 5.020;
use strict;
use warnings;
use autodie;

use ExtUtils::Manifest qw(maniread);
use File::Find         qw(find);
use File::Spec;
use FindBin qw($Bin);
use version ();

# Load at runtime so the syntax gate also works without the optional test dependency.
require Test2::V0;
Test2::V0->import();

my $dist     = File::Spec->catdir( $Bin, q{..} );
my $manifest = File::Spec->catfile( $dist, 'MANIFEST' );

# Files that Makefile.PL, make and make dist generate in an unpacked tarball.
my $metadata  = qr{ (?: META [.] (?: yml | json ) | MYMETA [.] .* ) }xms;
my $build     = qr{ (?: Makefile (?: [.] old )? | pm_to_blib | blib / .* ) }xms;
my $generated = qr{ \A (?: $metadata | $build ) \z }xms;
ok( -f $manifest, 'Given the dist, when inspected, then MANIFEST exists' );

my @listed;
if ( -f $manifest ) {
    @listed = grep { $_ !~ $generated } keys %{ maniread($manifest) };
}
my @actual;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $relative = File::Spec->abs2rel( $File::Find::name, $dist );
            return if $relative =~ $generated;
            push @actual, $relative;
        },
    },
    $dist
);
is( [ sort @listed ],
    [ sort @actual ],
    'Given dist files, when compared, then MANIFEST lists exactly every file'
);
for my $file (@listed) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

my $loaded = eval { require Math::RiceMath::Qmc; 1 };
ok( $loaded, 'Given the module, when required, then it loads' );
my $cargo_path = File::Spec->catfile( $dist, q{..}, 'Cargo.toml' );
if ( -f $cargo_path ) {
    open my $cargo, '<', $cargo_path;
    my $version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo;
    ok( defined $version, 'Cargo package version exists' );
    if ($loaded) {
        ( my $perl_version = $Math::RiceMath::Qmc::VERSION ) =~ s/\A v//xms;
        is( $perl_version, $version,
            'Given Cargo.toml, when compared, then the Perl version matches' );
    }
}
ok( version::is_strict($Math::RiceMath::Qmc::VERSION),
    'Given the module version, when checked, then it is a strict CPAN version' );
done_testing();

1;
