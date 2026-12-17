package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find         ();
use File::Spec         ();
use FindBin            ();
use ExtUtils::Manifest qw(maniread);

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

my $metadata_re  = qr/(?:META|MYMETA)[.](?:yml|json)/xms;
my $makefile_re  = qr/Makefile(?:[.]old)?/xms;
my $generated_re = qr{\A(?:blib/|$makefile_re\z|$metadata_re\z|pm_to_blib\z)}xms;

my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $_;
            my $rel = File::Spec->abs2rel( $_, $root );
            $rel =~ s{\\}{/}gxms;
            return if $rel =~ $generated_re;
            $on_disk{$rel} = 1;
        },
    },
    $root,
);

my %listed = map { $_ => 1 } grep { $_ !~ $generated_re }
    keys %{ maniread( File::Spec->catfile( $root, 'MANIFEST' ) ) };

is( [ grep { !$listed{$_} } sort keys %on_disk ], [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !$on_disk{$_} } sort keys %listed ], [], 'every MANIFEST line exists' );

my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
my $version;
if ( -f $cargo ) {
    open my $cfh, '<', $cargo or croak "Cargo.toml: $!";
    while ( my $line = <$cfh> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) { $version = $1; last }
    }
    close $cfh or croak "Cargo.toml: $!";
}

require Math::RiceMath::FluidFittings;
if ( -f $cargo ) {
    ok( defined $version, 'Cargo.toml has a version' );
    is( $Math::RiceMath::FluidFittings::VERSION =~ s/\A v//xmsr,
        $version, '$VERSION equals the Cargo.toml version' );
}
ok( Math::RiceMath::FluidFittings->can('import'), 'the module loads' );

done_testing;

1;
