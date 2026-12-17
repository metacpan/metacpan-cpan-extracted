#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use JSON                                  ();
use Monitoring::Sneck::DangerNoodle::YAML qw(load_yaml);

# what comes back
my $yaml = "run_timeout: 60\nenabled: true\nstream: false\nname: \"caf\xc3\xa9\"\n\xc3\xa9: x\nlist: [ a, 1 ]\n";
my ( $parsed, $error ) = load_yaml($yaml);
is( $error, undef, 'no error' );
ok( JSON::is_bool( $parsed->{enabled} ) && $parsed->{enabled}, 'true is a JSON boolean' );
ok( JSON::is_bool( $parsed->{stream} )  && !$parsed->{stream}, 'false is a JSON boolean, and false' );
is( $parsed->{name}, "caf\xc3\xa9", 'strings are UTF-8 bytes' );
ok( !utf8::is_utf8( $parsed->{name} ), 'not characters' );
ok( exists( $parsed->{"\xc3\xa9"} ),   'keys too' );
is( $parsed->{run_timeout}, '60', 'numbers as strings' );
is_deeply( $parsed->{list}, [ 'a', '1' ], 'lists' );

# empty is an empty mapping
foreach my $empty ( '', "# just a comment\n", "---\n" ) {
	is_deeply( [ load_yaml($empty) ], [ {}, undef ], 'empty: ' . JSON->new->allow_nonref->encode($empty) );
}

# an alias to a plain value is a copy, so is fine
is_deeply( ( load_yaml("a: &x 1\nb: *x\n") )[0], { a => '1', b => '1' }, 'alias to a plain value' );

# objects are never made
is( ref( ( load_yaml("a: !!perl/hash:Foo { x: 1 }\n") )[0]{a} ), 'HASH', 'a blessing tag gives a plain mapping' );

# refused
foreach my $bad (
	[ "a: [\n",                     qr/\Adid not find expected node content/,     'syntax' ],
	[ "a:\n\tb: 1\n",               qr/cannot start any token/,                   'tabs' ],
	[ "a: caf\xe9\n",               qr/UTF-8/,                                    'not UTF-8' ],
	[ "a: 1\n---\nb: 2\n",          qr/\Ait has more than one document\z/,        'two documents' ],
	[ "a: 1\n---\n",                qr/\Ait has more than one document\z/,        'a empty second document' ],
	[ "- a\n",                      qr/\Athe top level is not a mapping/,         'a list' ],
	[ "hello\n",                    qr/\Athe top level is not a mapping/,         'a string' ],
	[ "a:\n",                       qr/\A"a" has no value\z/,                     'no value' ],
	[ "a: ~\n",                     qr/\A"a" has no value\z/,                     '~' ],
	[ "a: null\n",                  qr/\A"a" has no value\z/,                     'null' ],
	[ "a:\n  b: [ 1, ~ ]\n",        qr/\A"a\.b\[1\]" has no value\z/,             'a nested null, by path' ],
	[ "a: &x { b: 1 }\nc: *x\n",    qr/\A"c" is a alias, which is not allowed\z/, 'alias to a mapping' ],
	[ "a: &x [ 1 ]\nc: *x\n",       qr/\A"c" is a alias/,                         'alias to a list' ],
	[ "a: &x [ *x ]\n",             qr/\A"a\[0\]" is a alias/,                    'a loop' ],
	[ "a: &a [x,x]\nb: [*a,*a]\n",  qr/is a alias/,                               'many aliases' ],
	[ "a: !!perl/code \"{ 1 }\"\n", qr/\A"a" is not a plain value\z/,             'code' ],
	[ "a: !!perl/regexp foo\n",     qr/\A"a" is not a plain value\z/,             'regexp' ],
	[ "a: 1\na: 2\n",               qr/\Aduplicate key 'a'/,                      'a key given twice' ],
	[ "a:\n  b: 1\n  b: 2\n",       qr/\Aduplicate key 'b'/,                      'a nested key given twice' ],
	[ "a: *x\n",                    qr/\Ano anchor for alias 'x'\z/,              'a alias to no anchor' ],
	)
{
	my ( $refused, $why ) = load_yaml( $bad->[0] );
	is( $refused, undef, 'refused: ' . $bad->[2] );
	like( $why, $bad->[1], 'why: ' . $bad->[2] );
	unlike( $why // '', qr/\n/, 'on one line: ' . $bad->[2] );
} ## end foreach my $bad ( [ "a: [\n", qr/\Adid not find expected node content/...]])

done_testing;
