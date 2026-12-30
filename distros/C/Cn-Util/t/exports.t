#!/usr/bin/env perl
# What `use Cn::Util` puts in the caller's package: none of the functions by
# default (up to 0.0243 it was every one), a function asked for, or every one
# with ':all'.  p(), np() and autodie come with each of these; t/00-load.t
# checks them.  Each import runs in its own package, so that one cannot satisfy
# another's check.  After t/exports.t of Stats::LikeR 0.35.
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Capture::Tiny 'capture';

my @all;
BEGIN { require Cn::Util; @all = @Cn::Util::EXPORT_OK }

sub imported {
	my ($pkg) = @_;
	no strict 'refs';
	return [ sort grep { defined &{"${pkg}::$_"} } @all, 'p', 'np' ];
}

package Exports::Default; use Cn::Util;
package Exports::Empty;   use Cn::Util ();
package Exports::Named;   use Cn::Util qw(format_commas random_key);
package Exports::All;     use Cn::Util ':all';
package Exports::Own;
sub dir { 'mine' }
use Cn::Util 'format_commas';
package main;

is_deeply( imported('Exports::Default'), [qw(np p)], 'use Cn::Util imports no function but p and np' );
is_deeply( imported('Exports::Empty'), [], 'use Cn::Util () imports nothing at all' );
is_deeply( imported('Exports::Named'), [qw(format_commas np p random_key)], 'a list imports those names and no others' );
is_deeply( imported('Exports::All'), [ sort @all, 'p', 'np' ], ':all imports every function' );
is_deeply( [ sort @{ $Cn::Util::EXPORT_TAGS{all} } ], [ sort @all ], ':all is exactly @EXPORT_OK' );

is( Exports::Own::dir(), 'mine', "a caller's own dir() is left alone" );
is( Exports::Own::format_commas(1234), '1,234.00', '...while the function it asked for is imported' );
is( Cn::Util::format_commas(1234), '1,234.00', 'a fully qualified call needs no import' );

{
	my $error;
	my (undef, $said) = capture {
		eval q{package Exports::Bad; use Cn::Util 'no_such_function'; 1} or $error = $@;
	};
	ok( defined $error, 'asking for a name that is not exported dies' );
	like( $said . $error, qr/"no_such_function" is not exported by the Cn::Util module/, '...and says which' );
}

done_testing;
