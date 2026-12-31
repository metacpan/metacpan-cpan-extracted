#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Archive::Tar       ();
use Digest::SHA        qw(sha256_hex);
use File::Path         qw(make_path);
use File::Spec         ();
use File::Temp         qw(tempdir);
use FindBin            qw($Bin);
use IO::Compress::Gzip qw(gzip $GzipError);
use IO::Compress::Zip  qw(zip $ZipError);
use Carp               qw(croak);
use Test2::V0;

use lib "$Bin/../lib";
use Alien::RiceMath          ();
use Alien::RiceMath::Install ();

my $target = 'x86_64-unknown-linux-gnu';

sub slurp {
    my ($path) = @_;
    open my $fh, '<:raw', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $bytes = <$fh>;
    close $fh or croak "Cannot close $path: $!";
    return $bytes;
}

sub spew {
    my ( $path, $bytes ) = @_;
    open my $fh, '>:raw', $path or croak "Cannot write $path: $!";
    print {$fh} $bytes;
    close $fh or croak "Cannot close $path: $!";
    return;
}

# A made-up tar.gz archive. Each member is [name, content].
sub make_tgz {
    my (@members) = @_;
    my $tar = Archive::Tar->new;
    $tar->add_data( @{$_} ) for @members;
    my $raw = $tar->write;
    gzip( \$raw => \my $out ) or croak "gzip failed: $GzipError";
    return $out;
}

sub row {
    my ( $stem, $archive, $bytes ) = @_;
    return {
        library => 'lib-' . $stem,
        stem    => $stem,
        tag     => 'c-v0',
        status  => 'released',
        target  => $target,
        archive => $archive,
        sha256  => sha256_hex($bytes),
    };
}

subtest 'good archives are installed and library_for finds them' => sub {
    my $arch  = tempdir( CLEANUP => 1 );
    my $share = tempdir( CLEANUP => 1 );
    my $a     = make_tgz( [ 'lib/liba_capi.so', 'AAA' ], [ 'include/a.h', 'hdr' ] );
    my $b     = make_tgz( [ 'lib/libb_capi.so', 'BBB' ] );
    spew( "$arch/a.tar.gz", $a );
    spew( "$arch/b.tar.gz", $b );
    my @manifest = ( row( 'a_capi', 'a.tar.gz', $a ), row( 'b_capi', 'b.tar.gz', $b ) );
    push @manifest,
        { library => 'lib-c', stem => 'c_capi', tag => 'c-v0', status => 'not released' };
    Alien::RiceMath::Install->install(
        manifest => \@manifest,
        share    => $share,
        target   => $target,
        archives => $arch
    );
    Alien::RiceMath->set_share_dir($share);
    is( [ Alien::RiceMath->dynamic_libs ],
        [ "$share/lib/liba_capi.so", "$share/lib/libb_capi.so" ],
        'dynamic_libs lists both'
    );
    is( Alien::RiceMath->library_for('a_capi'), "$share/lib/liba_capi.so", 'library_for a' );
    is( slurp( Alien::RiceMath->library_for('b_capi') ), 'BBB',            'content installed' );
    is( [ Alien::RiceMath->library_for('c_capi') ],      [], 'not released library gives nothing' );
    is( [ Alien::RiceMath->library_for('a') ],           [], 'a part of a stem is not a match' );
    is( [ Alien::RiceMath->library_for(q{}) ],           [], 'empty stem gives nothing' );
};

subtest 'zip archive is installed' => sub {
    my $arch  = tempdir( CLEANUP => 1 );
    my $share = tempdir( CLEANUP => 1 );
    my $data  = 'ZIPDATA';
    zip( \$data => \my $z, Name => 'z_capi.dll' ) or croak "zip failed: $ZipError";
    spew( "$arch/z.zip", $z );
    my $row = row( 'z_capi', 'z.zip', $z );
    $row->{target} = 'x86_64-pc-windows-msvc';
    Alien::RiceMath::Install->install(
        manifest => [$row],
        share    => $share,
        target   => $row->{target},
        archives => $arch
    );
    is( slurp("$share/z_capi.dll"), 'ZIPDATA', 'zip member written' );
};

subtest 'only the archives of the platform are used' => sub {
    my $arch  = tempdir( CLEANUP => 1 );
    my $share = tempdir( CLEANUP => 1 );
    my $a     = make_tgz( [ 'liba_capi.so', 'AAA' ] );
    spew( "$arch/a.tar.gz", $a );
    my $other = row( 'o_capi', 'missing-other.tar.gz', 'x' );
    $other->{target} = 'aarch64-apple-darwin';
    Alien::RiceMath::Install->install(
        manifest => [ row( 'a_capi', 'a.tar.gz', $a ), $other ],
        share    => $share,
        target   => $target,
        archives => $arch
    );
    ok( -f "$share/liba_capi.so", 'installed' );
};

subtest 'wrong sha256 stops the install and installs nothing' => sub {
    my $arch  = tempdir( CLEANUP => 1 );
    my $share = tempdir( CLEANUP => 1 );
    my $a     = make_tgz( [ 'liba_capi.so', 'AAA' ] );
    my $b     = make_tgz( [ 'libb_capi.so', 'BBB' ] );
    spew( "$arch/a.tar.gz", $a );
    spew( "$arch/b.tar.gz", $b );
    my @manifest = ( row( 'a_capi', 'a.tar.gz', $a ), row( 'b_capi', 'b.tar.gz', 'other bytes' ) );
    like(
        dies {
            Alien::RiceMath::Install->install(
                manifest => \@manifest,
                share    => $share,
                target   => $target,
                archives => $arch
            );
        },
        qr/sha256\smismatch\sfor\sarchive\sb[.]tar[.]gz/xms,
        'dies and names the archive'
    );
    opendir my $dh, $share or croak "Cannot open $share: $!";
    is( [ grep { !/\A[.]{1,2}\z/xms } readdir $dh ], [], 'share folder is empty' );
    closedir $dh;
};

subtest 'member path that leaves the target folder is refused' => sub {
    for my $name ( '../evil.so', 'a/../../evil.so', '/abs/evil.so' ) {
        my $arch  = tempdir( CLEANUP => 1 );
        my $share = tempdir( CLEANUP => 1 );
        my $good  = make_tgz( [ 'libgood_capi.so', 'G' ] );
        my $bad   = make_tgz( [ $name, 'EVIL' ] );
        spew( "$arch/good.tar.gz", $good );
        spew( "$arch/bad.tar.gz",  $bad );
        like(
            dies {
                Alien::RiceMath::Install->install(
                    manifest => [
                        row( 'g_capi', 'good.tar.gz', $good ),
                        row( 'e_capi', 'bad.tar.gz',  $bad )
                    ],
                    share    => $share,
                    target   => $target,
                    archives => $arch
                );
            },
            qr/bad[.]tar[.]gz\srefused:\smember\spath\s.*\sleaves/xms,
            "refuses $name"
        );
        ok( !-e "$share/libgood_capi.so", 'nothing of the other archive is installed' );
        ok( !-e File::Spec->catfile( $share, '..', 'evil.so' ), 'nothing written outside' );
    }
};

subtest 'no network and no folder: message names the variable' => sub {
    my $share = tempdir( CLEANUP => 1 );
    local $ENV{ALIEN_RICEMATH_ARCHIVES} = q{};
    my $row = row( 'a_capi', 'a.tar.gz', 'x' );
    $row->{library} = 'no-such-repository';
    local *HTTP::Tiny::get = sub { return { success => 0, status => 599, reason => 'offline' } };
    like(
        dies {
            Alien::RiceMath::Install->install(
                manifest => [$row],
                share    => $share,
                target   => $target
            );
        },
        qr/ALIEN_RICEMATH_ARCHIVES/xms,
        'names ALIEN_RICEMATH_ARCHIVES'
    );
};

subtest 'manifest file' => sub {
    my @rows = Alien::RiceMath::Install->read_manifest("$Bin/../share/manifest.tsv");
    my %by;
    push @{ $by{ $_->{library} } }, $_ for @rows;
    is( scalar( keys %by ),                                          10, 'ten libraries listed' );
    is( scalar( grep { $_->[0]{status} eq "released" } values %by ), 10, "released libraries" );
    for my $lib ( sort keys %by ) {
        my @r = @{ $by{$lib} };
        is( scalar @r, 5, "five archives of $lib" );
        is( [ sort map { $_->{target} } @r ],
            [   sort qw(aarch64-apple-darwin aarch64-unknown-linux-gnu x86_64-apple-darwin
                    x86_64-pc-windows-msvc x86_64-unknown-linux-gnu)
            ],
            "five targets of $lib"
        );
        for my $r (@r) {
            is( $r->{status}, 'released', "status of $r->{archive}" );
            like( $r->{sha256}, qr/\A[0-9a-f]{64}\z/xms, "hash of $r->{archive}" );
            ok( index( $r->{archive}, $lib ) == 0 && index( $r->{archive}, $r->{target} ) > 0,
                "archive name has library and target: $r->{archive}" );
        }
    }
    is( [ grep { $_->{status} eq 'pending input' } @rows ], [], 'no pending input line' );
    like( Alien::RiceMath::Install->platform( 'linux', 'x86_64' ), qr/linux/xms, 'platform' );
};

subtest 'Makefile.PL prerequisites and unsupported platform' => sub {
    my $mk = slurp("$Bin/../Makefile.PL");
    like( $mk, qr/'IO::Socket::SSL'\s*=>\s*'1[.]42'/xms, 'IO::Socket::SSL 1.42 is a prerequisite' );
    like( $mk, qr/'Net::SSLeay'\s*=>\s*'1[.]49'/xms,     'Net::SSLeay 1.49 is a prerequisite' );
    my $dir = tempdir( CLEANUP => 1 );
    make_path("$dir/lib/Alien/RiceMath");
    spew( "$dir/Makefile.PL",                   $mk );
    spew( "$dir/lib/Alien/RiceMath/Install.pm", slurp("$Bin/../lib/Alien/RiceMath/Install.pm") );
    my $fake
        = q{BEGIN { require POSIX; no warnings q{redefine}; *POSIX::uname = sub { return ( q{Plan9}, q{h}, q{r}, q{v}, q{vax} ) } }};
    local $ENV{ALIEN_RICEMATH_ARCHIVES} = q{};
    my $pid = open my $fh, '-|', $^X, '-e', "$fake; chdir q{$dir}; do q{./Makefile.PL}; exit 0"
        or croak "Cannot run perl: $!";
    my $out = do { local $/ = undef; <$fh> };
    close $fh;
    my $code = $? >> 8;
    is( $code, 0, 'exit code 0' );
    like( $out, qr/OS\sunsupported.*$^O/xms, 'says OS unsupported with the platform name' );
    ok( !-e "$dir/Makefile", 'no Makefile written' );
};

done_testing;
