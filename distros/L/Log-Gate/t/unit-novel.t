#!perl
# direct unit tests for Log::Gate::novel, which reads the mark store
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Gate::novel ();

my %store;

sub bound_over_store {
	my ( $class, $type, $args ) = @_;

	my $gate = $class->new( 'type' => $type, 'args' => $args, 'where' => 'the gate' );
	return $gate->bound( { 'marks' => sub { return \%store; } }, 'the rule "x"' );
}

sub novel_gate {
	my (%args) = @_;

	return bound_over_store( 'Log::Gate::novel', 'novel', { 'name' => 'login-country', 'by' => 'USER', 'of' => 'COUNTRY', %args } );
}

sub login {
	my ( $user, $country ) = @_;

	return { 'USER' => $user, 'COUNTRY' => $country };
}

my $novel = novel_gate();
is( $novel->pass,            'result', 'it is asked once of the offense' );
is( $novel->reads_offenders, 0,        'and reads no offender, so a detection rule may have one' );
is( $novel->{after_seen},    3,        'a key has to have been seen three times unless told otherwise' );
is( $novel->{ttl},           2592000,  'and a value is remembered thirty days' );

%store = ();
is_deeply( [ map { $novel->holds( login( 'neti', 'US' ), undef, 1000 + $_ ) } 0 .. 2 ], [ 0, 0, 0 ], 'a new key\'s first value is new and does not hold' );
is( $store{'login-country'}{neti}{value}, 3, 'how often the key has been seen is kept under the key' );
ok( exists( $store{'login-country'}{"neti\x1fUS"} ), 'and each value under the key and the value' );

is( $novel->holds( login( 'neti', 'US' ), undef, 1010 ), 0, 'a value the key has had does not hold' );
is( $novel->holds( login( 'neti', 'NL' ), undef, 1020 ), 1, 'one it has not had, the key seen often enough, does' );
is( $novel->holds( login( 'neti', 'NL' ), undef, 1030 ), 0, 'and is then one it has had' );

is( $novel->holds( login( 'namtar', 'NL' ), undef, 1040 ), 0, 'another key has a history of its own, and none yet' );
%store = ();
$novel->holds( login( 'neti', 'US' ), undef, 1000 );
$novel->holds( login( 'neti', 'US' ), undef, 1001 );
is( $novel->holds( login( 'neti', 'NL' ), undef, 1002 ), 0, 'a value new to a key seen only twice does not hold' );
is( $novel->holds( login( 'neti', 'DE' ), undef, 1003 ), 1, 'the next new one, the key now seen three times, does' );

# a key made to read as another's and a value is not taken for it, or whoever
# tries it first hides the login it was named for
%store = ();
$novel->holds( login( 'neti', 'US' ), undef, 1000 + $_ ) foreach 0 .. 2;
$novel->holds( login( "neti\x1fNL", 'x' ), undef, 1005 );
is( $novel->holds( login( 'neti', 'NL' ), undef, 1010 ), 1, 'an account named for another and a value does not make the value known' );

# a value forgotten is new again
%store = ();
my $short = novel_gate( 'ttl' => 100, 'after_seen' => 1 );
$short->holds( login( 'neti', 'US' ), undef, 1000 );
$short->holds( login( 'neti', 'NL' ), undef, 1050 );
is( $short->holds( login( 'neti', 'US' ), undef, 1099 ), 0, 'a value seen with in the ttl is known' );
is( $short->holds( login( 'neti', 'NL' ), undef, 1140 ), 0, 'and being seen again keeps it so' );
is( $short->holds( login( 'neti', 'US' ), undef, 1199 ), 1, 'one last seen a ttl ago is new again' );

%store = ();
is( $novel->holds( { 'USER'    => 'neti' }, undef, 1000 ), 0, 'a offense lacking the value does not hold' );
is( $novel->holds( { 'COUNTRY' => 'US' },   undef, 1000 ), 0, 'nor one lacking the key' );
is_deeply( \%store, {}, 'and neither is a sighting' );

%store = ();
my $pair = novel_gate( 'by' => [ 'USER', 'REALM' ], 'after_seen' => 1 );
$pair->holds( { 'USER' => 'neti', 'REALM' => 'mail', 'COUNTRY' => 'US' }, undef, 1000 );
is_deeply( [ sort( keys( %{ $store{'login-country'} } ) ) ], [ "neti\x1fmail", "neti\x1fmail\x1fUS" ], 'a by of two vars is one key of both' );

done_testing();
