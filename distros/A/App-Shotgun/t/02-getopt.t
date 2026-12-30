#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use_ok( 'App::Shotgun' );

# bin/shotgun depends on MooseX::Getopt's new_with_options being composed
# into App::Shotgun. A future refactor that replaces the role composition
# with a plain `use MooseX::Getopt;` silently breaks the CLI. Guard
# against it here.
can_ok( 'App::Shotgun', 'new_with_options' );

# the command line only offers what can be used there
{
	local $ENV{PERL5LIB} = join( ":", @INC );
	my $help = qx{"$^X" bin/shotgun --help 2>&1};
	like( $help, qr/--file /, "--file is an option" );
	like( $help, qr/--filelist /, "--filelist is an option" );
	unlike( $help, qr/--files\b/, "--files is not an option: the built list is not an input of the command line" );
	unlike( $help, qr/--logger\b/, "--logger is not an option: it takes a Perl object" );
}

done_testing;
