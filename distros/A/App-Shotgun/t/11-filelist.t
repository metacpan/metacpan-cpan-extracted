#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Spec;
use File::Path qw( make_path );

use_ok( 'App::Shotgun' );

my $dir = tempdir( CLEANUP => 1 );

sub write_file {
	my ( $path, $content ) = @_;
	my ( undef, $d ) = File::Spec->splitpath( $path );
	make_path( $d ) if length $d;
	open( my $fh, '>', $path ) or die "Unable to write $path: $!";
	print {$fh} $content;
	close( $fh ) or die "Unable to close $path: $!";
	return;
}

# --- blank lines in a filelist are no files ---------------------------------
{
	my $list = File::Spec->catfile( $dir, 'list.txt' );
	write_file( $list, "a.txt\n\n   \nb/c.txt\n\n" );

	my $shotgun = App::Shotgun->new(
		filelist => $list,
		target   => ['FTP:hostname=localhost'],
	);
	is_deeply( $shotgun->files, [ 'a.txt', 'b/c.txt' ], 'blank lines of a filelist are skipped' );
}

# --- no files at all: refused before any target is built --------------------
{
	my $empty = File::Spec->catfile( $dir, 'empty.txt' );
	write_file( $empty, "\n\n" );

	my $from_list = App::Shotgun->new(
		filelist => $empty,
		target   => ['FTP:hostname=localhost'],
	);
	eval { $from_list->shot_poe };
	like( $@, qr/no files given/, 'a filelist without files is refused' );

	my $from_file = App::Shotgun->new(
		file   => [],
		target => ['FTP:hostname=localhost'],
	);
	eval { $from_file->shot_poe };
	like( $@, qr/no files given/, 'an empty file list is refused' );
}

# --- the recursive file list has a fixed order ------------------------------
{
	my $src = File::Spec->catdir( $dir, 'src' );
	my @names = map { sprintf( 'f%02d.txt', $_ ) } reverse 1 .. 30;
	write_file( File::Spec->catfile( $src, $_ ), "x\n" ) for @names;
	write_file( File::Spec->catfile( $src, 'sub', 'z.txt' ), "x\n" );
	write_file( File::Spec->catfile( $src, 'sub', 'a.txt' ), "x\n" );

	my $shotgun = App::Shotgun->new(
		source        => $src,
		filerecursive => 1,
		target        => ['FTP:hostname=localhost'],
	);
	my @got = @{ $shotgun->files };
	is_deeply( \@got, [ sort @got ], 'the recursive file list is sorted, so the upload order is the same on every run' );
	is( scalar @got, 32, 'every file of the source directory is listed' );
}

done_testing;
