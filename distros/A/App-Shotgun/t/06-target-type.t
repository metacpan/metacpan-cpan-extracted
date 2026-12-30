#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use_ok( 'App::Shotgun' );

# the target type comes from the command line: only the known transports may
# be loaded, and nothing in the value may be executed.
our $PWNED;

for my $type ( 'Nope', 'FTP; $main::PWNED = 1', 'FTP::../Evil', '' ) {
	local $PWNED;
	my $shotgun = App::Shotgun->new(
		file    => ['foo'],
		targets => [ { type => $type, hostname => 'localhost', username => 'u', password => 'p' } ],
	);

	eval { $shotgun->_init };
	# only the leading word is echoed: the rest of a mistyped target may be the password
	my ( $shown ) = $type =~ /\A(\w*)/;
	$shown .= '...' if $shown ne $type;
	like( $@, qr/^Unknown target type: \Q$shown\E \(known: FTP, SFTP\)/, "type '$type' is refused with a clear message" );
	ok( ! defined $PWNED, "type '$type' executed nothing" );
	is( scalar @{ $shotgun->connections }, 0, "type '$type' created no connection" );
}

done_testing;
