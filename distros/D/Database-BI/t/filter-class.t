use strict;
use warnings;
use Test::More;
use Test::Mojo;

use Database::BI::Filter;

# Database::BI::Filter is the one reading of a "col:op:val" filter.  These
# tests hold its parts; t/filter.t and the route tests hold what the pages do
# with it.

my $F = 'Database::BI::Filter';

subtest 'parse: what is a filter at all' => sub {
	for my $spec (undef, '', 'col', 'col:', ':eq:x', [], {}) {
		is $F->parse($spec), undef,
			'not a filter: ' . (defined $spec ? (ref $spec || "'$spec'") : 'undef');
	}
	my $f = $F->parse('when:between:2026-01-01 09:00:2026-01-02');
	isa_ok $f, $F;
	is $f->column, 'when', 'the column';
	is $f->op, 'between', 'the operator';
	is $f->value, '2026-01-01 09:00:2026-01-02', 'the value keeps its colons';
	is "$f", 'when:between:2026-01-01 09:00:2026-01-02', 'it reads as the spec it came from';
	is $F->parse('a:empty')->value, '', 'no value is the empty string';
	is $F->parse($f), $f, 'a filter parses as itself';
	is_deeply [ map { "$_" } $F->parse_all('a:eq:1', 'junk', undef, 'b:gt:2') ],
		[ 'a:eq:1', 'b:gt:2' ], 'parse_all drops what is not a filter, in order';
};

subtest 'known operators' => sub {
	is_deeply [ $F->operators ],
		[ qw(eq ne contains starts lt le gt ge empty notempty between in differ) ], 'the list';
	ok $F->parse("a:$_:1")->known, "$_ is known" for $F->operators;
	ok !$F->parse("a:$_:1")->known, "$_ is not" for qw(EQ Lt gtx nosuch);
	my $rows = [ { a => 1 }, { a => 2 } ];
	my $kept = $F->parse('a:EQ:1')->apply($rows);
	is_deeply $kept, $rows, 'an unknown operator keeps every row';
	isnt $kept, $rows, 'in a new array';
};

subtest 'columns, bounds and lists' => sub {
	is_deeply [ $F->parse('a:differ:b')->columns ], [ 'a', 'b' ], 'differ names two columns';
	is_deeply [ $F->parse('a:eq:b')->columns ], ['a'], 'the rest one';
	is_deeply [ $F->parse('t:between:2026-01-01 09:00:2026-01-01 10:00')->bounds ],
		[ '2026-01-01 09:00', '2026-01-01 10:00' ], 'a timestamp range splits between the times';
	is_deeply [ $F->parse('n:between:5:10')->bounds ], [ 5, 10 ], 'a number range at the colon';
	is_deeply [ $F->parse('n:between:5')->bounds ], [], 'one bound is none';
	is_deeply [ $F->parse('n:eq:5:10')->bounds ], [], 'only between has bounds';
	is_deeply [ $F->parse('c:in:["x",null,5,["y"]]')->in_list ], [ 'x', '', 5 ], 'an in list: scalars, null as empty';
	is_deeply [ $F->parse('c:in:notjson')->in_list ], [], 'text that is not a list lists nothing';
};

subtest 'apply' => sub {
	my @rows = map { { i => $_->[0], v => $_->[1], w => $_->[2] } } (
		[ 0, '10',         'x' ],
		[ 1, '9',          'X' ],
		[ 2, '$1,200',     ''  ],
		[ 3, 'abc',        'abc' ],
		[ 4, '',           undef ],
		[ 5, '2026-01-15 09:30', 'a' ],
		[ 6, '1/15/2026',  'b' ],
		[ 7, '2026-01-16', 'c' ],
	);
	my $kept = sub { [ map { $_->{i} } @{ $F->parse($_[0])->apply(\@rows) } ] };
	is_deeply $kept->('v:gt:9'),               [ 0, 2 ],    'gt compares numbers, currency read';
	is_deeply $kept->('v:lt:abc'),             [],          'an order on a word matches nothing';
	is_deeply $kept->('v:between:1200:9'),     [ 0, 1, 2 ], 'a number range in either order';
	is_deeply $kept->('v:eq:2026-01-15'),      [ 5, 6 ],    'a date matches its timestamps and M/D/YYYY';
	# A cell that is no time compares as its text: '9' and 'abc' sort after 2026.
	is_deeply $kept->('v:ge:2026-01-15 10:00'), [ 1, 3, 7 ], 'a time compares to the second';
	is_deeply $kept->('v:between:2026-01-16:2026-01-15'), [ 5, 6, 7 ], 'a date range in either order';
	is_deeply $kept->('v:eq:ABC'),             [ 3 ],       'text ignores case';
	is_deeply $kept->('v:contains:B'),         [ 3 ],       'contains';
	is_deeply $kept->('v:starts:$1'),          [ 2 ],       'starts';
	is_deeply $kept->('v:empty'),              [ 4 ],       'empty';
	is_deeply $kept->('w:notempty'),           [ 0, 1, 3, 5, 6, 7 ], 'notempty: undef is empty';
	is_deeply $kept->('v:in:["ABC","9"]'),     [ 1, 3 ],    'in ignores case';
	ok $F->parse("v:eq:\x{e9}vian")->matches({ v => "\x{c9}vian" }), 'case is folded outside ASCII too';
	is_deeply $kept->('v:differ:w'),           [ 0, 1, 2, 5, 6, 7 ], 'differ: identical text goes';
	ok $F->parse('v:gt:9')->matches({ v => 10 }), 'matches one row';
	ok !$F->parse('v:gt:9')->matches({ v => 9 }), 'and refuses one';
};

subtest 'criterion' => sub {
	my %want = (
		'a:eq:x'       => { -like => 'x' },
		'a:eq:'        => { -like => '' },
		'a:ne:0'       => { -not_like => '0' },
		'a:contains:x' => { -like => '%x%' },
		'a:starts:x'   => { -like => 'x%' },
		'a:lt:1'       => { '<' => 1 },
		'a:ge:-2.5'    => { '>=' => -2.5 },
	);
	is_deeply $F->parse($_)->criterion, $want{$_}, "$_ goes to SQL" for sort keys %want;
	is $F->parse($_)->criterion, undef, "$_ stays in Perl"
		for 'a:eq:5%', 'a:contains:a_b', 'a:eq:2026-01-01', 'a:gt:$5', 'a:empty',
			'a:between:1:2', 'a:in:[1]', 'a:differ:b', 'a:EQ:x';
};

subtest 'a request is parsed once' => sub {
	my $t = Test::Mojo->new('Database::BI');
	my $tx = $t->ua->build_tx(GET => '/?f=a:eq:1&f=junk&f=b:gt:2');
	my $c  = $t->app->build_controller($tx);
	ok Database::BI::Controller::Dashboard::_filter_request($c), 'known operators pass';
	my $parsed = $c->stash('_request_filters');
	is_deeply [ map { "$_" } @$parsed ], [ 'a:eq:1', 'b:gt:2' ], 'and are kept, parsed';
	is Database::BI::Controller::Dashboard::_request_filters($c), $parsed, 'the readers get that list';
	$c->stash(range_specs => [ 'd:ge:2026-01-01' ]);
	is_deeply [ map { "$_" } @{ Database::BI::Controller::Dashboard::_filters($c) } ],
		[ 'a:eq:1', 'b:gt:2', 'd:ge:2026-01-01' ], 'the time range follows them';

	$t->get_ok('/view/sales?f=region:EQ:North')->status_is(400)
		->content_like(qr/EQ/, 'an unknown operator is still refused');
};

done_testing();
