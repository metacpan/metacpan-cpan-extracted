use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(made_up_header);

# The rule of the tfdemo tool's JSON: well-formed UTF-8 decoded, every
# byte that starts no well-formed sequence one U+FFFD.
my @cases = (
	[ 'ASCII',                'plain',                    'plain' ],
	[ 'two and three bytes',  "caf\xC3\xA9 \xE2\x82\xAC", "caf\x{E9} \x{20AC}" ],
	[ 'four bytes',           "\xF0\x9F\x98\x80",         "\x{1F600}" ],
	[ 'a stray byte',         "a\xFFb",                   "a\x{FFFD}b" ],
	[ 'a sequence cut short', "\xE2\x82",                 "\x{FFFD}\x{FFFD}" ],
	[ 'a surrogate',          "\xED\xA0\x80",             "\x{FFFD}\x{FFFD}\x{FFFD}" ],
	[ 'an overlong sequence', "\xC0\xAF",                 "\x{FFFD}\x{FFFD}" ],
);

foreach my $case (@cases) {
	my ( $name, $bytes, $characters ) = @$case;
	my $header = Games::TF2::Demo->new( data => made_up_header( server_name => $bytes ) )->header;
	is( $header->server_name, $characters, $name );
}

done_testing;
