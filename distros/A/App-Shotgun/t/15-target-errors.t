#!/usr/bin/env perl

# No error about a target may carry the password of that target.

use strict;
use warnings;
use Test::More;

# Moose writes the failed value into its message when Devel::PartialDump is
# installed; stand in for it, so the test does not depend on that
BEGIN {
	package Devel::PartialDump;
	use Data::Dumper ();
	our $VERSION = '0.20';
	sub new  { bless {}, shift }
	sub dump { local $Data::Dumper::Terse = 1; return Data::Dumper::Dumper( $_[1] ) }
	$INC{'Devel/PartialDump.pm'} = __FILE__;
}

use_ok( 'App::Shotgun' );

for my $case (
	[ 'FTP:username=u:password=S3CRET', qr/hostname/ ],
	[ 'SFTP:username=u:password=S3CRET', qr/hostname/ ],
	[ 'FTP:hostname=h:password=S3CRET', qr/username/ ],
	[ 'FTP:hostname=h:username=u:password=S3CRET:port=abc', qr/port/ ],
	[ 'FTP:hostname=h:username=u:password=S3CRET:port=S3CRET', qr/port/ ],
	[ 'password=S3CRET:hostname=h', qr/Unknown target type/ ],
	# a mistyped separator leaves the password in the type
	[ 'FTP hostname=h username=u password=S3CRET', qr/Unknown target type: FTP\.\.\. / ],
	[ 'FTP;hostname=h;username=u;password=S3CRET', qr/Unknown target type: FTP\.\.\. / ],
	[ 'FTP,password=S3CRET', qr/Unknown target type: FTP\.\.\. / ],
	[ '--password=S3CRET', qr/Unknown target type: \.\.\. / ],
	[ 'FTP/password/S3CRET', qr/Unknown target type: FTP\.\.\. / ],
) {
	my ( $target, $expected ) = @$case;
	my $shotgun = App::Shotgun->new(
		file   => ['a'],
		target => [ $target ],
		logger => Log::Dispatch->new( outputs => [ [ 'Null', min_level => 'debug' ] ] ),
	);
	ok( ! eval { $shotgun->shot_poe; 1 }, "$target: refused" );
	like( $@, $expected, "$target: the message says what is wrong" );
	unlike( $@, qr/S3CRET/, "$target: without the password" );
}

# --- from Perl: the type check of the constructor must not dump the values ------
my %login = ( type => 'FTP', hostname => 'h', username => 'u', password => 'S3CRET' );
for my $case (
	[ 'a value of the wrong type', targets => [ { %login, port => {} } ] ],
	[ 'an undefined value', targets => [ { %login, path => undef } ] ],
	[ 'no list', targets => { %login } ],
	[ 'a list of strings with a bad entry', target => [ 'FTP:password=S3CRET', undef ] ],
) {
	my ( $what, $attr, $value ) = @$case;
	ok( ! eval { App::Shotgun->new( file => ['a'], $attr => $value ); 1 }, "$what: refused" );
	like( "$@", qr/\($attr\)/, "$what: the attribute is named" );
	unlike( "$@", qr/S3CRET/, "$what: without the password" );
}

# a password given as a list fails in the transport
{
	my $shotgun = App::Shotgun->new(
		file    => ['a'],
		targets => [ { %login, password => ['S3CRET'] } ],
		logger  => Log::Dispatch->new( outputs => [ [ 'Null', min_level => 'debug' ] ] ),
	);
	ok( ! eval { $shotgun->shot_poe; 1 }, 'a password list: refused' );
	like( $@, qr/password/, 'a password list: the attribute is named' );
	unlike( $@, qr/S3CRET/, 'a password list: without the password' );
}

# --- a mistyped separator behind the type puts the password into a value --------
for my $target (
	'FTP:hostname=h password=S3CRET:username=u:password=x',
	'FTP:hostname=h;password=S3CRET:username=u:password=x',
	'FTP:hostname=h,password=S3CRET:username=u:password=x',
	"FTP:hostname=h\tS3CRET:username=u:password=x",
	"FTP:hostname=h\nS3CRET:username=u:password=x",
	'FTP:hostname=h:username=u:password=x:path=/x password=S3CRET',
	'SFTP:hostname=h:username=u:path=/x;password=S3CRET',
	"SFTP:hostname=h:username=u:path=/x\npassword=S3CRET",
) {
	my $logged = '';
	my $shotgun = App::Shotgun->new(
		file   => ['a'],
		target => [ $target ],
		logger => Log::Dispatch->new( outputs => [ [
			'Code', min_level => 'debug', code => sub { my %m = @_; $logged .= $m{message} },
		] ] ),
	);
	( my $shown = $target ) =~ s/\s/ /g;
	ok( ! eval { $shotgun->shot_poe; 1 }, "$shown: refused" );
	like( $@, qr/Refusing the (?:hostname|path) of target 1/, "$shown: the message says which part" );
	unlike( $@ . $logged, qr/S3CRET/, "$shown: without the password" );
	is( scalar @{ $shotgun->connections }, 0, "$shown: no target is built" );
}

# the same behind every other key, and control characters in the login
for my $case (
	[ 'FTP:hostname=h:port=21 password=S3CRET:username=u:password=x', qr/Refusing the port of target 1/ ],
	[ 'FTP:hostname=h:timeout=9 password=S3CRET:username=u:password=x', qr/Refusing the timeout of target 1/ ],
	[ 'FTP:hostname=h:usetls=1 password=S3CRET:username=u:password=x', qr/Refusing the usetls of target 1/ ],
	[ 'FTP:hostname=h:usetls password=S3CRET:username=u:password=x', qr/Refusing a key of target 1/ ],
	[ 'FTP:hostname=h:username=u password=S3CRET', qr/Refusing the username of target 1/ ],
	[ 'FTP:hostname=h:username=u;PassWord=S3CRET', qr/Refusing the username of target 1/ ],
	[ 'SFTP:hostname=h:username=u:ssh_options=Port=22 password=S3CRET', qr/Refusing the ssh_options of target 1/ ],
	[ "FTP:hostname=h:username=S3CRET\r\nDELE x:password=x", qr/Refusing the username of target 1/ ],
	[ "FTP:hostname=h:username=u:password=S3CRET\r\nDELE x", qr/Refusing the password of target 1/ ],
	[ "SFTP:hostname=h:username=u:password=S3CRET\n", qr/Refusing the password of target 1/ ],
) {
	my ( $target, $expected ) = @$case;
	my $shotgun = App::Shotgun->new(
		file   => ['a'],
		target => [ $target ],
		logger => Log::Dispatch->new( outputs => [ [ 'Null', min_level => 'debug' ] ] ),
	);
	( my $shown = $target ) =~ s/\s/ /g;
	ok( ! eval { $shotgun->shot_poe; 1 }, "$shown: refused" );
	like( $@, $expected, "$shown: the message names the part" );
	unlike( $@, qr/S3CRET/, "$shown: without the value" );
	is( scalar @{ $shotgun->connections }, 0, "$shown: no target is built" );
}

# a password may contain what it likes apart from control characters
{
	my $shotgun = App::Shotgun->new(
		file    => ['a'],
		targets => [ { type => 'FTP', hostname => 'h', username => 'u', password => 'password= ;x' } ],
	);
	ok( eval { $shotgun->_check_targets; 1 }, 'a password with spaces and password= is accepted' ) or diag( $@ );
}

done_testing;
