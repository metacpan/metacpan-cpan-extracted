#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Spec;
use File::Path qw( make_path );

plan skip_all => 'no symlinks here'
	if ! eval { symlink( '', '' ); 1 };

use_ok( 'App::Shotgun' );

sub write_file {
	my ( $path ) = @_;
	my ( undef, $d ) = File::Spec->splitpath( $path );
	make_path( $d ) if length $d;
	open( my $fh, '>', $path ) or die "Unable to write $path: $!";
	close( $fh ) or die "Unable to close $path: $!";
	return;
}

sub files_of {
	my ( $source ) = @_;
	my $shotgun = App::Shotgun->new(
		source        => $source,
		filerecursive => 1,
		target        => ['FTP:hostname=localhost'],
		logger        => Log::Dispatch->new( outputs => [ [ 'Null', min_level => 'debug' ] ] ),
	);
	local $SIG{ALRM} = sub { die "the file list never ends\n" };
	alarm 30;
	my $files = eval { $shotgun->files };
	my $error = $@;
	alarm 0;
	return ( $files, $error );
}

# --- loops: a link to a directory that is already being walked ----------------
{
	my $src = tempdir( CLEANUP => 1 );
	write_file( "$src/a/one.txt" );
	write_file( "$src/b/two.txt" );
	symlink( '..', "$src/a/up" ) or die $!;
	symlink( '../b', "$src/a/to_b" ) or die $!;
	symlink( '../a', "$src/b/to_a" ) or die $!;
	symlink( '.', "$src/self" ) or die $!;

	my ( $files, $error ) = files_of( $src );
	is( $error, '', 'symlink loops end' );
	is_deeply(
		$files,
		[ 'a/one.txt', 'a/to_b/two.txt', 'b/to_a/one.txt', 'b/two.txt' ],
		'a link back into the directory being walked is left out, the rest is followed once',
	);
}

# --- links that stay inside the source are followed ----------------------------
{
	my $src = tempdir( CLEANUP => 1 );
	write_file( "$src/releases/1/index.html" );
	symlink( 'releases/1', "$src/current" ) or die $!;
	symlink( 'releases/1/index.html', "$src/start.html" ) or die $!;

	# the source itself may be a link
	my $link = tempdir( CLEANUP => 1 ) . '/site';
	symlink( $src, $link ) or die $!;

	for my $source ( $src, $link ) {
		my ( $files, $error ) = files_of( $source );
		is_deeply( $files, [ 'current/index.html', 'releases/1/index.html', 'start.html' ],
			'links inside the source are uploaded under their own name' ) or diag( $error );
	}
}

# --- cross linked directories would multiply the list without end ---------------
{
	my $src = tempdir( CLEANUP => 1 );
	my @dirs = map { "d$_" } 1 .. 9;
	write_file( "$src/$_/file.txt" ) for @dirs;
	for my $from ( @dirs ) {
		symlink( "../$_", "$src/$from/to_$_" ) or die $! for grep { $_ ne $from } @dirs;
	}

	my $start = time;
	my ( $files, $error ) = files_of( $src );
	like( $error, qr/directory link 'd\d\/to_d\d' would be followed more than 1000 times/, 'cross linked directories: refused, the link is named' );
	cmp_ok( time - $start, '<', 25, 'cross linked directories: refused quickly' );
}

# a directory link met again and again: 1000 times is the limit
for my $links ( 1000, 1001 ) {
	my $src = tempdir( CLEANUP => 1 );
	write_file( "$src/shared/logo.png" );
	make_path( "$src/page" );
	symlink( '../shared', "$src/page/assets" ) or die $!;
	symlink( 'page', sprintf( "%s/v%03d", $src, $_ ) ) or die $! for 1 .. $links - 1;

	# page/assets is followed once in page and once through every link to page
	my ( $files, $error ) = files_of( $src );
	if ( $links == 1000 ) {
		is( $error, '', 'a link followed 1000 times is fine' );
	} else {
		like( $error, qr/'page\/assets'.* more than 1000 times/, 'a link followed 1001 times is refused' );
	}
}

# an ordinary deploy: many folders link to the same directory, which links on
{
	my $src = tempdir( CLEANUP => 1 );
	write_file( "$src/fonts/a.woff" );
	write_file( "$src/shared/logo.png" );
	symlink( '../fonts', "$src/shared/fonts" ) or die $!;
	for my $n ( 1 .. 200 ) {
		make_path( "$src/page$n" );
		symlink( '../shared', "$src/page$n/assets" ) or die $!;
	}

	my ( $files, $error ) = files_of( $src );
	is( $error, '', '200 folders linking to shared: no error' );
	is( scalar @{ $files || [] }, 200 * 2 + 2 + 1, '200 folders linking to shared: every way to every file' );
}

# a linked directory is uploaded completely, with the directories linked inside it
{
	my $src = tempdir( CLEANUP => 1 );
	write_file( "$src/releases/1/index.html" );
	write_file( "$src/shared/logo.png" );
	symlink( '../../shared', "$src/releases/1/assets" ) or die $!;
	symlink( 'releases/1', "$src/current" ) or die $!;

	my ( $files, $error ) = files_of( $src );
	is_deeply(
		$files,
		[ qw( current/assets/logo.png current/index.html releases/1/assets/logo.png releases/1/index.html shared/logo.png ) ],
		'every way to a file is uploaded',
	) or diag( $error );
}

# --- links that leave the source are refused ------------------------------------
my $outside = tempdir( CLEANUP => 1 );
write_file( "$outside/secret.txt" );

for my $case (
	[ 'file link', "$outside/secret.txt", qr/leads out of the source directory/ ],
	[ 'directory link', $outside, qr/leads out of the source directory/ ],
	[ 'dangling link', "$outside/no/such/file", qr/cannot be resolved|leads out of the source directory/ ],
) {
	my ( $what, $to, $message ) = @$case;
	my $src = tempdir( CLEANUP => 1 );
	write_file( "$src/fine.txt" );
	make_path( "$src/sub" );
	symlink( $to, "$src/sub/link" ) or die $!;

	my ( undef, $error ) = files_of( $src );
	like( $error, $message, "$what: refused" );
	like( $error, qr{sub/link}, "$what: the link is named" );
}

# a sibling whose name starts like the source is outside too
{
	my $base = tempdir( CLEANUP => 1 );
	write_file( "$base/site-old/x.txt" );
	make_path( "$base/site" );
	symlink( '../site-old/x.txt', "$base/site/x.txt" ) or die $!;
	my ( undef, $error ) = files_of( "$base/site" );
	like( $error, qr/leads out of the source directory/, 'a sibling with the same prefix is outside' );
}

done_testing;
