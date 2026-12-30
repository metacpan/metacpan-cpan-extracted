#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Spec;

use_ok( 'App::Shotgun' );

my $dir = tempdir( CLEANUP => 1 );

sub run_names {
	my ( %args ) = @_;

	# a logger that is silent and a netrc that is never asked
	my $shotgun = App::Shotgun->new(
		source => $dir,
		target => ['FTP:hostname=localhost:username=u:password=p'],
		logger => Log::Dispatch->new( outputs => [ [ 'Null', min_level => 'debug' ] ] ),
		%args,
	);
	my $ok = eval { $shotgun->shot_poe; 1 };
	return ( $shotgun, $ok ? undef : $@ );
}

# --- names that leave the source directory -----------------------------------
# a server may take a backslash for a separator and drop spaces and dots at the end
for my $name ( '..', '../secret', 'a/../../secret', 'a/..', '/etc/passwd',
	'..\x', 'a\..\..\x', '\etc\passwd', '.. ', 'a/.. /x', '. ./x', '...', 'a/.../x' )
{
	my ( $shotgun, $error ) = run_names( file => [ 'fine.txt', $name ] );
	like( $error, qr/\Qfile name '$name'\E/, "'$name' is refused and named" );
	like( $error, qr/relative to the source directory/, "'$name': the message says what is wanted" );
	is( scalar @{ $shotgun->connections }, 0, "'$name': refused before any target is built" );
}

# the list given as files, and from a filelist, is checked the same way
{
	my ( undef, $error ) = run_names( files => [ '../x' ] );
	like( $error, qr/\Qfile name '..\/x'\E/, 'files given directly are checked' );

	my $list = File::Spec->catfile( $dir, 'list.txt' );
	open( my $fh, '>', $list ) or die $!;
	print {$fh} "ok.txt\n/etc/passwd\n";
	close( $fh ) or die $!;
	( undef, $error ) = run_names( filelist => $list );
	like( $error, qr/\Qfile name '\/etc\/passwd'\E/, 'names from a filelist are checked' );
}

# --- dots that are part of a name are fine -----------------------------------
{
	my $shotgun = App::Shotgun->new(
		file   => [ '..a', '..foo', 'a..', 'a...', '.hidden', './b', 'a\\b' ],
		target => ['FTP:hostname=localhost'],
	);
	ok( eval { $shotgun->_check_file_names; 1 }, 'names that only contain dots are accepted' ) or diag( $@ );
}

# --- CRLF line ends of a filelist ---------------------------------------------
{
	my $list = File::Spec->catfile( $dir, 'crlf.txt' );
	open( my $fh, '>', $list ) or die $!;
	binmode( $fh );
	print {$fh} "a.txt\r\n\r\nb/c d.txt\r\nlast.txt\r";
	close( $fh ) or die $!;

	my $shotgun = App::Shotgun->new(
		filelist => $list,
		target   => ['FTP:hostname=localhost'],
	);
	is_deeply( $shotgun->files, [ 'a.txt', 'b/c d.txt', 'last.txt' ],
		'the carriage return of a CRLF filelist is not part of a file name' );
}

# --- control characters would end up inside the commands sent to a server -----
for my $case (
	[ "a\nDELE x", 'a\x0ADELE x' ],
	[ "a\rb",      'a\x0Db' ],
	[ "a\0b",      'a\x00b' ],
	[ "a\tb",      'a\x09b' ],
	[ "a\x1fb",    'a\x1Fb' ],
	[ "a\x7fb",    'a\x7Fb' ],
) {
	my ( $name, $shown ) = @$case;
	my ( $shotgun, $error ) = run_names( files => [ $name ] );
	like( $error, qr/\Qfile name '$shown'\E.*control character/, "'$shown' is refused and shown encoded" );
	is( scalar @{ $shotgun->connections }, 0, "'$shown': refused before any target is built" );
}

# names with bytes above ASCII are ordinary names
{
	my $shotgun = App::Shotgun->new( file => [ "\xc3\xa4.txt" ], target => ['FTP:hostname=localhost'] );
	ok( eval { $shotgun->_check_file_names; 1 }, 'UTF-8 bytes in a name are accepted' ) or diag( $@ );
}

# found in the source directory
SKIP: {
	my $src = tempdir( CLEANUP => 1 );
	open( my $fh, '>', "$src/a\nb" ) or skip( 'no newline in file names here', 2 );
	close( $fh ) or die $!;
	my ( $shotgun, $error ) = run_names( source => $src, filerecursive => 1 );
	like( $error, qr/\Qfile name 'a\x0Ab'\E/, 'a name from --filerecursive is checked' );
	is( scalar @{ $shotgun->connections }, 0, 'and refused before any target is built' );
}

# the path of a target, on every kind of target, before the first one is built
for my $type ( qw( FTP SFTP ) ) {
	my ( $shotgun, $error ) = run_names(
		file   => ['a'],
		target => [
			'FTP:hostname=localhost:username=u:password=p',
			"$type:hostname=localhost:username=u:password=p:path=/srv\r\nDELE x",
		],
	);
	like( $error, qr/\Qtarget path '\/srv\x0D\x0ADELE x'\E.*control character/, "$type: a path with line ends is refused" );
	is( scalar @{ $shotgun->connections }, 0, "$type: before any target is built" );
}

done_testing;
