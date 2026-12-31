package Alien::RiceMath::Install;

use 5.020;
use strict;
use warnings;

use Archive::Tar           ();
use Carp                   qw(croak);
use POSIX                  ();
use Digest::SHA            ();
use File::Basename         qw(dirname);
use File::Path             qw(make_path);
use File::Spec             ();
use HTTP::Tiny             ();
use IO::Uncompress::Gunzip qw($GunzipError);
use IO::Uncompress::Unzip  qw($UnzipError);

our $VERSION = 'v0.2.0';

my $ENV_NAME = 'ALIEN_RICEMATH_ARCHIVES';

sub platform {
    my ( $class, $os, $arch ) = @_;
    $os   //= $^O;
    $arch //= ( POSIX::uname() )[4];
    $arch = 'aarch64' if $arch eq 'arm64';
    $arch = 'x86_64'  if lc $arch eq q{amd64};
    my %target = (
        'linux/x86_64'   => 'x86_64-unknown-linux-gnu',
        'linux/aarch64'  => 'aarch64-unknown-linux-gnu',
        'darwin/x86_64'  => 'x86_64-apple-darwin',
        'darwin/aarch64' => 'aarch64-apple-darwin',
        'MSWin32/x86_64' => 'x86_64-pc-windows-msvc',
    );
    return $target{"$os/$arch"} // croak "No ricemath C library archive for $os $arch";
}

# Rows: library, stem, tag, status and, when released, target, archive, sha256.
sub read_manifest {
    my ( $class, $file ) = @_;
    open my $fh, '<', $file or croak "Cannot read $file: $!";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $file: $!";
    my @rows;
    for my $line (@lines) {
        chomp $line;
        next if $line =~ /\A\s*(?:\#|\z)/xms;
        my ( $library, $stem, $tag, $status, $target, $archive, $sha ) = split /\t/xms, $line;
        croak "Bad manifest line $.: $line" if !defined $status;
        push @rows,
            {
            library => $library,
            stem    => $stem,
            tag     => $tag,
            status  => $status,
            target  => $target,
            archive => $archive,
            sha256  => $sha,
            };
    }
    return @rows;
}

sub install {
    my ( $class, %arg ) = @_;
    my $target = $arg{target} // $class->platform;
    my $share  = $arg{share}  // croak 'share is required';
    my $dir    = exists $arg{archives} ? $arg{archives} : $ENV{$ENV_NAME};
    my @rows   = grep { $_->{status} eq 'released' && $_->{target} eq $target } @{ $arg{manifest} };

    # Stage 1: get every archive and check every hash. Nothing is unpacked yet.
    my @plan;
    for my $row (@rows) {
        my $bytes = defined $dir && $dir ne q{} ? _read_local( $dir, $row ) : _download($row);
        my $got   = Digest::SHA::sha256_hex($bytes);
        if ( lc $got ne lc $row->{sha256} ) {
            croak "sha256 mismatch for archive $row->{archive}: expected $row->{sha256}, got $got";
        }
        push @plan, [ $row, _members( $row->{archive}, $bytes ) ];
    }

    # Stage 2: every member path is checked before the first file is written.
    my @todo;
    for my $item (@plan) {
        my ( $row, @members ) = @{$item};
        for my $m (@members) {
            push @todo, [ _safe_path( $share, $row->{archive}, $m->{name} ), $m->{data} ];
        }
    }

    # Stage 3: write.
    for my $t (@todo) {
        my ( $path, $data ) = @{$t};
        make_path( dirname($path) );
        open my $out, '>:raw', $path or croak "Cannot write $path: $!";
        print {$out} $data or croak "Cannot write $path: $!";
        close $out         or croak "Cannot close $path: $!";
    }
    return scalar @todo;
}

sub _read_local {
    my ( $dir, $row ) = @_;
    my $path = File::Spec->catfile( $dir, $row->{archive} );
    open my $fh, '<:raw', $path or croak "Cannot read archive $path: $!";
    local $/ = undef;
    my $bytes = <$fh>;
    close $fh or croak "Cannot close $path: $!";
    return $bytes;
}

sub _download {
    my ($row) = @_;
    my $url
        = "https://github.com/ricemath/$row->{library}/releases/download/$row->{tag}/$row->{archive}";
    my $res = HTTP::Tiny->new( timeout => 60 )->get($url);
    if ( !$res->{success} ) {
        croak "Cannot download $url ($res->{status} $res->{reason}). "
            . "Without a network, put the archives in a folder and set $ENV_NAME to that folder.";
    }
    return $res->{content};
}

sub _members {
    my ( $archive, $bytes ) = @_;
    return $archive =~ /[.]zip\z/xms
        ? _zip_members( $archive, $bytes )
        : _tar_members( $archive, $bytes );
}

sub _tar_members {
    my ( $archive, $bytes ) = @_;
    my $raw;
    IO::Uncompress::Gunzip::gunzip( \$bytes => \$raw )
        or croak "Bad archive $archive: $GunzipError";
    open my $fh, '<', \$raw or croak "Cannot open archive $archive: $!";
    my $tar = Archive::Tar->new;
    my $ok  = $tar->read($fh);
    close $fh or croak "Cannot close archive $archive: $!";
    croak "Bad archive $archive: " . $tar->error if !$ok;
    my @members;

    for my $f ( $tar->get_files ) {
        if ( $f->is_symlink || $f->is_hardlink ) {
            croak "Archive $archive refused: link member " . $f->full_path;
        }
        next if !$f->is_file;
        push @members, { name => $f->full_path, data => $f->get_content };
    }
    return @members;
}

sub _zip_members {
    my ( $archive, $bytes ) = @_;
    my $z = IO::Uncompress::Unzip->new( \$bytes, MultiStream => 0 )
        or croak "Bad archive $archive: $UnzipError";
    my @members;
    my $status = 1;
    while ( $status > 0 ) {
        my $name = $z->getHeaderInfo->{Name};
        my $data = q{};
        while ( $z->read( my $buf, 65_536 ) > 0 ) { $data .= $buf }
        push @members, { name => $name, data => $data } if $name !~ m{/\z}xms;
        $status = $z->nextStream;
    }
    return @members;
}

sub _safe_path {
    my ( $share, $archive, $name ) = @_;
    my $bad
        = $name  =~ m{\A[/\\]}xms
        || $name =~ m{\A[A-Za-z]:}xms
        || $name =~ /\0/xms
        || grep { $_ eq q{..} } split m{[/\\]}xms, $name;
    croak "Archive $archive refused: member path $name leaves the target folder" if $bad;
    return File::Spec->catfile( $share, split m{/}xms, $name );
}

1;

__END__

=head1 NAME

Alien::RiceMath::Install - install step of Alien::RiceMath

=head1 SYNOPSIS

    my @manifest = Alien::RiceMath::Install->read_manifest('share/manifest.tsv');
    Alien::RiceMath::Install->install( manifest => \@manifest, share => $dir );

=head1 DESCRIPTION

Gets the archives of one platform from a folder (C<ALIEN_RICEMATH_ARCHIVES>) or
from GitHub, checks each sha256, refuses a member path that leaves the target
folder, and writes the files. All checks run before the first file is written.

=head1 METHODS

=head2 platform

Returns the target name of this platform.

=head2 read_manifest

Reads the manifest file.

=head2 install

Installs the archives of the manifest for one target.

=cut
