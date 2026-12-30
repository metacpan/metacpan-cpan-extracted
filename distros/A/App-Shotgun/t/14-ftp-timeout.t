#!/usr/bin/env perl

# The FTP target gives up on a server that stops answering. The server here is a
# small one of its own on 127.0.0.1 that falls silent at a chosen point.

use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use IO::Socket::INET;
use JSON::MaybeXS qw( encode_json decode_json );

plan skip_all => 'needs fork' if $^O eq 'MSWin32';

use_ok( 'App::Shotgun' );

my $source = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$source/a.txt" ) or die $!;
print {$fh} "hello\n";
close( $fh ) or die $!;

# long enough that a slow machine still answers within it, as the silent
# server never does
my $timeout = 10;

# silent_on: 'greeting' or the FTP command that gets no answer
sub fake_server {
	my ( $silent_on ) = @_;

	my $listen = IO::Socket::INET->new( LocalAddr => '127.0.0.1', Listen => 1 )
		or plan skip_all => "cannot listen on 127.0.0.1: $!";
	my $pid = fork;
	die "fork: $!" if ! defined $pid;
	if ( $pid ) {
		my $port = $listen->sockport;
		close( $listen );
		return ( $pid, $port );
	}

	alarm 180;
	my $c = $listen->accept or exit 1;
	$c->autoflush( 1 );
	print {$c} "220 hi\r\n" if $silent_on ne 'greeting';
	my $data;
	while ( defined( my $line = <$c> ) ) {
		my ( $cmd ) = $line =~ /^(\w+)/;
		next if ! defined $cmd || $cmd eq $silent_on;
		if    ( $cmd eq 'USER' ) { print {$c} "331 password\r\n" }
		elsif ( $cmd eq 'PASS' ) { print {$c} "230 in\r\n" }
		elsif ( $cmd eq 'PASV' ) {
			$data = IO::Socket::INET->new( LocalAddr => '127.0.0.1', Listen => 1 ) or exit 1;
			my $p = $data->sockport;
			print {$c} "227 Entering Passive Mode (127,0,0,1," . int( $p / 256 ) . "," . ( $p % 256 ) . ")\r\n";
		}
		elsif ( $cmd eq 'STOR' ) {
			my $d = $data->accept or exit 1;
			print {$c} "150 go\r\n";
			1 while <$d>;
			close( $d );
			print {$c} "226 done\r\n";
		}
		elsif ( $cmd eq 'QUIT' ) { print {$c} "221 bye\r\n"; last }
		else { print {$c} "200 ok\r\n" }
	}
	sleep 180 if $silent_on eq 'greeting';
	exit 0;
}

# one shot in its own process: the POE kernel runs once per process
sub shoot {
	my ( $silent_on, %target ) = @_;

	my ( $server, $port ) = fake_server( $silent_on );

	pipe( my $r, my $w ) or die "pipe: $!";
	my $pid = fork;
	die "fork: $!" if ! defined $pid;
	if ( ! $pid ) {
		close( $r );
		alarm 150; # a stuck transport must fail the test, not hang it
		my $shotgun = App::Shotgun->new(
			source  => $source,
			files   => ['a.txt'],
			targets => [ {
				type => 'FTP', hostname => '127.0.0.1', port => $port,
				username => 'u', password => 'p', timeout => $timeout, %target,
			} ],
			logger => Log::Dispatch->new( outputs => [ [ 'Null', min_level => 'debug' ] ] ),
		);
		my $start = time;
		eval { $shotgun->shot; 1 } or $shotgun->error( "died: $@" );
		print {$w} encode_json( {
			success => $shotgun->success ? 1 : 0,
			error   => $shotgun->error,
			seconds => time - $start,
		} );
		close( $w );
		exit 0;
	}
	close( $w );
	my $json = do { local $/; <$r> };
	waitpid( $pid, 0 );
	kill( 'KILL', $server );
	waitpid( $server, 0 );
	return decode_json( $json || '{"error":"the shot never came back"}' );
}

# a server that answers everything: no timer is left running after the run
{
	my $res = shoot( 'nothing', timeout => 120 );
	ok( $res->{success}, 'a talking server: success' ) or diag( $res->{error} );
	cmp_ok( $res->{seconds}, '<', 100, 'a talking server: the run ends without waiting for the timeout' );
}

for my $silent_on ( qw( greeting PASS CWD STOR ) ) {
	my $res = shoot( $silent_on, $silent_on eq 'CWD' ? ( path => '/htdocs' ) : () );
	ok( ! $res->{success}, "silent on $silent_on: no success" );
	like( $res->{error}, qr/timed ?out/, "silent on $silent_on: reported as a timeout" );
}

# silence after the last file: the files arrived, the run still ends
{
	my $res = shoot( 'QUIT' );
	ok( $res->{success}, 'silent on QUIT: the upload counts' ) or diag( $res->{error} );
	ok( ! defined $res->{error}, 'silent on QUIT: no error' );
}

done_testing;
