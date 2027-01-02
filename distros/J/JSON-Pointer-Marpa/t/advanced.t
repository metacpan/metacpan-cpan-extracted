## no critic (ProhibitComplexRegexes)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'JSON::Pointer::Marpa' },
  qw( dies is like plan );

plan 20;

# "get" (hash)
is CLASS->get( { foo => 'bar' }, '' ), { foo => 'bar' }, "'' is '{ foo => 'bar' }'";
is CLASS->get( { foo => 'bar' }, '/foo' ), 'bar', "'/foo' is 'bar'";
is CLASS->get( { foo => { bar => 42 } }, '/foo/bar' ), 42, "'/foo/bar' is '42'";
is CLASS->get( { foo => { 23  => { baz => 0 } } }, '/foo/23' ), { baz => 0 }, "'/foo/23' is '{ baz => 0 }'";
is CLASS->get(
  {
    operator => {
      '-' => { name => 'minus',  type => 'number' },
      '.' => { name => 'concat', type => 'string' }
    }
  },
  '/operator/-'
  ),
  { name => 'minus', 'type' => 'number' },
  "'/operator/-' is '{ name => 'minus', type => 'number' }'";

# "get" (mixed)
is CLASS->get( { foo => { bar => [ 1, 2,     3 ] } }, '/foo/bar' ),   [ 1, 2, 3 ], "'/foo/bar' is '[ 1, 2, 3 ]'";
is CLASS->get( { foo => { bar => [ 0, undef, 3 ] } }, '/foo/bar/0' ), 0,           "'/foo/bar/0' is '0'";
is CLASS->get( { foo => { bar => [ 0, undef, 3 ] } }, '/foo/bar/1' ), undef,       "'/foo/bar/1' is 'undef'";
is CLASS->get( { foo => { bar => [ 0, undef, 3 ] } }, '/foo/bar/2' ), 3,           "'/foo/bar/2' is '3'";
like dies {
  CLASS->get( { foo => { bar => [ 0, undef, 3 ] } }, '/foo/bar/1/baz' )
}, qr/Currently referenced type '' isn't a JSON object\n\z/, 'undef is referenced with a non-numeric token';
like dies {
  CLASS->get( { foo => { bar => [ 0, undef, 3 ] } }, '/foo/bar/6' )
},
  qr/JSON array has been accessed with an index \d+ that is greater than or equal to the size of the array\n\z/,
  'array index out of bounds (former implementation has returned undef)';

# "get" (encoded)
is CLASS->get( { '♥' => [ 0, 1 ] }, '#/%E2%99%A5/0' ), 0, "'#/%E2%99%A5/0' is '0' (Black Heart Suit)";
is CLASS->get( [ { '^foob ar' => 'foo' } ], '/0/^foob ar' ),   'foo', "'/0/^foob ar' is 'foo'";
is CLASS->get( [ { 'foob ar'  => 'foo' } ], '#/0/foob%20ar' ), 'foo', "'#/0/foob%20ar' is 'foo'";
like dies {
  CLASS->get( [ { 'foo/bar' => 'bar' } ], '#/0/foo%2Fbar' )
}, qr/JSON object has been accessed with a member .* that does not exist\n\z/, ##
  'object member does not exist (former implementation has returned undef)';
is CLASS->get( [ { 'foo/bar'     => 'bar' } ],  '/0/foo~1bar' ),            'bar',  "'/0/foo~1bar' is 'bar'";
is CLASS->get( [ { 'foo/bar/baz' => 'yada' } ], '/0/foo~1bar~1baz' ),       'yada', "'/0/foo~1bar~1baz' is 'yada'";
is CLASS->get( [ { 'foo~/bar'    => 'bar' } ],  '/0/foo~0~1bar' ),          'bar',  "'/0/foo~0~1bar' is 'bar'";
is CLASS->get( [ { 'foo~/bar'    => 'bar' } ],  '#/0/foo%7E%30%7E%31bar' ), 'bar',  "'#/0/foo%7E%30%7E%31bar' is 'bar'";
is CLASS->get( [ { 'f~o~o~/b~'   => { 'a~' => { 'r' => 'baz' } } } ] => '/0/f~0o~0o~0~1b~0/a~0/r' ),
  'baz', "'/0/f~0o~0o~0~1b~0/a~0/r' is 'baz'"
