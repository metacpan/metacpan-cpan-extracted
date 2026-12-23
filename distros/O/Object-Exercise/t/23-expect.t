########################################################################
# each kind of expected value, passing and failing: a list, a regex,
# a string under the regex flag, a code reference, undef for an
# error; an expected value of any other kind bails out.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

my @resultz
= (
    {
        name    => 'list: equal return passes'
      , entry   => [ [ 'pair' ], [ 1, 2 ] ]
      , expect  => [ 'ok pair' ]
    }
  , {
        name    => 'list: different return fails'
      , entry   => [ [ 'pair' ], [ 2, 1 ] ]
      , expect  => [ 'not ok pair' ]
    }
  , {
        name    => 'regex: matching return passes'
      , entry   => [ [ echo => 'abc' ], qr{ b }x ]
      , expect  => [ 'ok echo' ]
    }
  , {
        name    => 'regex: other return fails'
      , entry   => [ [ echo => 'abc' ], qr{ z }x ]
      , expect  => [ 'not ok echo' ]
    }
  , {
        name    => 'regex flag: a matching string passes'
      , entry   => [ regex => [ echo => 'abc' ], ' b ' ]
      , expect  => [ 'ok echo' ]
    }
  , {
        name    => 'regex flag: another string fails'
      , entry   => [ regex => [ echo => 'abc' ], ' z ' ]
      , expect  => [ 'not ok echo' ]
    }
  , {
        name    => 'code: a true result passes'
      , entry   => [ [ 'fine' ], sub { 1 } ]
      , expect  => [ 'ok fine' ]
    }
  , {
        name    => 'code: a false result fails'
      , entry   => [ [ 'fine' ], sub { 0 } ]
      , expect  => [ 'not ok fine' ]
    }
  , {
        name    => 'undef: an error passes'
      , entry   => [ [ 'boom' ], undef ]
      , expect  => [ q{ok Expected error: 'boom!'} ]
    }
  , {
        name    => 'undef: no error fails'
      , entry   => [ [ 'fine' ], undef ]
      , expect  => [ q{not ok Unexpected success: 'fine' (no error)} ]
    }
  , {
        name    => 'error regex: a matching error passes'
      , entry   => [ [ 'boom' ], { error => qr{ \A boom }x } ]
      , expect  => [ 'ok boom (boom!)' ]
    }
  , {
        name    => 'error regex: another error fails'
      , entry   => [ [ 'boom' ], { error => qr{ \A bang }x } ]
      , expect  => [ 'not ok boom (boom!)' ]
    }
  , {
        name    => 'error string: the same text passes'
      , entry   => [ [ 'boom' ], { error => 'boom!' } ]
      , expect  => [ 'ok boom (boom!)' ]
    }
  , {
        name    => 'error string: other text fails'
      , entry   => [ [ 'boom' ], { error => 'boom' } ]
      , expect  => [ 'not ok boom (boom!)' ]
    }
  , {
        name    => 'error string, regex flag: a matching error passes'
      , entry   => [ regex => [ 'boom' ], { error => '\A boom' } ]
      , expect  => [ 'ok boom (boom!)' ]
    }
  , {
        name    => 'error code: a true result passes'
      , entry   => [ [ 'boom' ], { error => sub( $err ) { 1 } } ]
      , expect  => [ 'ok boom (boom!)' ]
    }
  , {
        name    => 'error code: a false result fails'
      , entry   => [ [ 'boom' ], { error => sub( $err ) { 0 } } ]
      , expect  => [ 'not ok boom (boom!)' ]
    }
  , {
        name    => 'error: no error fails'
      , entry   => [ [ 'fine' ], { error => qr{ boom }x } ]
      , expect  => [ q{not ok Unexpected success: 'fine' (no error)} ]
    }
  , {
        name    => 'list with float: within the tolerance passes'
      , entry   =>
        [ [ echo => 1.00004 ], [ float( 1, tolerance => 1e-4 ) ] ]
      , expect  => [ 'ok echo' ]
    }
  , {
        name    => 'list with float: outside the tolerance fails'
      , entry   =>
        [ [ echo => 1.0002 ], [ float( 1, tolerance => 1e-4 ) ] ]
      , expect  => [ 'not ok echo' ]
    }
  , {
        name    => 'Test2 check: a matching return passes'
      , entry   => [ [ 'pair' ], array { item 1; item 2; end } ]
      , expect  => [ 'ok pair' ]
    }
  , {
        name    => 'Test2 check: another return fails'
      , entry   => [ [ 'pair' ], array { item 2; item 1; end } ]
      , expect  => [ 'not ok pair' ]
    }
  , {
        name    => 'Test2 check: not taken for { error => CHECK }'
      , entry   => [ [ 'fine' ], hash { etc } ]
      , expect  => [ 'not ok fine' ]
    }
  , {
        name    => 'error Test2 check: a matching exception passes'
      , entry   =>
        [
            [ 'object_die' ]
          , { error => object { prop blessed => 'Exercise::Toy::Error' } }
        ]
      , expect  => [ 'ok object_die (TOY_ERROR)' ]
    }
  , {
        name    => 'error Test2 check: another exception fails'
      , entry   =>
        [
            [ 'object_die' ]
          , { error => object { prop blessed => 'Other::Error' } }
        ]
      , expect  => [ 'not ok object_die (TOY_ERROR)' ]
    }
);

for my $case ( @resultz )
{
    my ( $name, $entry, $expect ) = $case->@{ qw( name entry expect ) };

    my @okz
    = grep
    {
        m{ \A (?: not [ ] )? ok [ ] }x
    }
    plan_lines Exercise::Toy->new, $entry;

    is \@okz, $expect, $name;
}

my @bailz
= (
    {
        name    => 'a hash without error: bails out'
      , entry   => [ [ 'fine' ], { 1 => 1 } ]
      , match   =>
        qr{ \A bail [ ] Invalid [ ] expect: [ ] a [ ] hash [ ] without }x
    }
  , {
        name    => 'an error check that is an array: bails out'
      , entry   => [ [ 'boom' ], { error => [ 'boom!' ] } ]
      , match   => qr{ \A bail [ ] Invalid [ ] error [ ] check: [ ] 'ARRAY' }x
    }
  , {
        name    => 'a string without the regex flag: bails out'
      , entry   => [ [ 'fine' ], 'fine' ]
      , match   => qr{ \A bail [ ] Invalid [ ] expect: [ ] '' }x
    }
);

for my $case ( @bailz )
{
    my ( $name, $entry, $match ) = $case->@{ qw( name entry match ) };

    my @linez   = plan_lines Exercise::Toy->new, $entry;

    is scalar( grep { $_ =~ $match } @linez ), 1, $name;
}

done_testing;
