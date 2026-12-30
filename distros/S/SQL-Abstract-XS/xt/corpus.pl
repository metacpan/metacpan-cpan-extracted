# The statements the test suite is built from, in sections named after the test file they end up in. Each line is a
# method call on a generator object, as Perl code, so every run gets fresh data. "W ..." is short for a WHERE clause
# and "O ..." for what follows it in a SELECT.
#
#   ## strict  SQL::Abstract::XS may reject this even though SQL::Abstract::Pg accepts it (never different SQL)
#   ## fixed   SQL::Abstract::XS deliberately generates something else, see "DIFFERENCES" in the documentation
#
# xt/differential.t compares all of it with SQL::Abstract::Pg, with all sets of options, and xt/pin.pl writes the
# results to t/ as literal SQL: with the first set of options (the one of Mojo::Pg), unless the file is listed below.
# xt/dialects.t compares the dialects with each other.
use strict;
use warnings;

my @quoting = (
  [array_datatypes => 1, name_sep => '.', quote_char => '"'],
  [name_sep => '.', quote_char => '"'],
  [],
  [name_sep    => '.',  quote_char => '`', case => 'lower'],
  [name_sep    => '.',  quote_char => ['[', ']']],
  [name_sep    => '.',  quote_char => '"', escape_char => '\\'],
  [name_sep    => '::', quote_char => '"'],
  [name_sep    => '',   quote_char => '"'],
  [quote_char  => '"'],
  [name_sep    => '.'],
  [escape_char => '', quote_char => '', name_sep => '.', case => 'upper'],
);
my @options = (
  [name_sep        => '.', quote_char => '"', logic      => 'and',  cmp      => 'like'],
  [name_sep        => '.', quote_char => '"', logic      => 'AND',  cmp      => 'NOT LIKE', case => 'lower'],
  [name_sep        => '.', quote_char => '"', logic      => 'or',   cmp      => '!='],
  [name_sep        => '.', quote_char => '"', cmp        => '<',    bindtype => 'normal'],
  [name_sep        => '.', quote_char => '"', sqltrue    => 'TRUE', sqlfalse => 'FALSE'],
  [name_sep        => '.', quote_char => '"', bindtype   => 'columns'],
  [array_datatypes => 1,   name_sep   => '.', quote_char => '"', bindtype => 'columns', case => 'lower'],
  [{array_datatypes => 1, name_sep => '.', quote_char => '"'}],
);

# SQL::Abstract::Pg has no dialects, so these are compared with our own Pg dialect in xt/dialects.t
my @dialects = (
  [name_sep => '.', quote_char => '"', dialect => 'SQLite'],
  [name_sep => '.', quote_char => '"', dialect => 'SQLite', case => 'lower'],
);
my %sets = ('08-options' => [@options, @dialects], '09-quoting' => \@quoting);

my (@sections, $cases);
for my $line (split /\n/, do { local $/; <DATA> }) {
  next if $line =~ /^\s*(?:#|$)/;
  if ($line =~ /^\[(.+)\]$/) { push @sections, [$1, $cases = []]; next }
  my $tag  = $line =~ s/\s+## (strict|fixed)$// ? $1 : '';
  my $code = $line;
  $code = "select('t', '*', $1)"        if $line =~ /^W (.+)$/;
  $code = "select('t', '*', undef, $1)" if $line =~ /^O (.+)$/;
  push @$cases, {code => $code, tag => $tag};
}
close DATA;

{sections => \@sections, sets => [@quoting, @options], dialects => \@dialects, sets_for => \%sets};

__DATA__
[01-select]
select('users')
select('users', '*')
select('users', undef)
select('users', '')
select('users', 0)
select('users', 'count(*)')
select('users', 'id, name')
select('users', ['id'])
select('users', ['id', 'name'])
select('users', ['users.id', 'users.*', '*'])
select('users', [[id => 'user_id']])
select('users', ['id', [name => 'n'], 'email'])
select('users', [\'count(*)'])
select('users', [\'count(*) AS total', 'role'])
select('users', [\['? AS answer', 42], 'id'])
select('users', [[\'count(*)' => 'total']])
select('users', [['a.b' => 'c.d']])
select('users', []) ## strict
select('users', [undef]) ## strict
select('users', [['id']])
select('users', [['a', 'b', 'c']]) ## strict
select('users', [{}])
select('users', [[undef, 'a']]) ## strict
select('users', \'count(*)') ## strict
select('users', {a => 1}) ## strict
select(\'users u')
select('users u')
select('public.users')
select(['users'])
select(['users', 'posts'])
select(['users', \'posts p'])
select([\'users u', \'posts p'], ['u.id'])
select(['users', ['posts', user_id => 'id']])
select(['users', ['posts', 'users.id' => 'posts.user_id']])
select(['users', ['posts', user_id => 'id', kind => 'kind']])
select(['users', ['posts', user_id => 'id'], ['comments', post_id => 'id']])
select(['users', [-left => 'posts', user_id => 'id']])
select(['users', [-right => 'posts', user_id => 'id']])
select(['users', [-inner => 'posts', user_id => 'id']])
select(['users', ['-left outer' => 'posts', user_id => 'id']])
select(['users', [-full => 'posts', user_id => 'id', a => 'b', 'posts.c' => 'users.d']])
select(['users', 'roles', ['posts', user_id => 'id']])
select([['posts', user_id => 'id'], 'users'])
select([\'users u', ['posts', 'posts.user_id' => 'u.id']]) ## strict
select(['users', ['posts']])
select(['users', ['posts', 'a']])
select(['users', [left => 'posts', a => 'b']]) ## strict
select(['users', ['-left; drop' => 'posts', a => 'b']]) ## strict
select([['posts', a => 'b']]) ## strict
select([\'users u', ['posts', user_id => 'id']]) ## strict
select([]) ## strict
select(undef) ## strict
select(['users', undef]) ## strict
select({}) ## strict
select({from => 'users'}) ## strict
select('users', '*', undef)
select('users', '*', {})
select('users', '*', [])
select('users', '*', {id => 1})
select('users', '*', {id => 1}, 'id')
select('users', '*', {id => 1}, undef)
select('users', '*', undef, {})
select('users', ['id', 'name'], {active => 1, role => {-in => ['admin', 'editor']}}, {order_by => {-desc => 'id'}, limit => 10, offset => 20})
select(['users', ['posts', user_id => 'id']], ['users.name', 'posts.title'], {'users.id' => 23, 'posts.published' => 1}, {order_by => 'posts.id', limit => 5})
select('users', undef, {-or => [{name => {-like => 'sri%'}}, {email => {-like => 'sri%'}}], deleted => undef})

[02-where]
W {a => 1}
W {a => 1, b => 2}
W {a => 1, b => 2, c => 3}
W {c => 1, a => 2, b => 3}
W {a => undef}
W {a => 'x', b => undef}
W {a => ''}
W {a => 0}
W {a => \'IS NOT NULL'}
W {a => \'= now()'}
W {a => \['> ?', 5]}
W {a => \['BETWEEN ? AND ?', 1, 2], b => 3}
W {'t.a' => 1}
W {'*' => 1} ## strict
W {a => [1, 2, 3]}
W {a => [1]}
W {a => []}
W {a => [undef]}
W {a => [1, undef]}
W {a => ['-and', 1, 2]}
W {a => ["-and\n", 1, 2]}
W {'go x' => [], x => 1}
W {'go x' => {-in => []}, x => 1}
W {'a;b' => {-not_in => []}, x => 1}
W {'go x' => {'!=' => []}, x => 1}
W {'go x' => {-not_like => ['-and']}, x => 1}
W {'a;b' => {-like => []}, x => 1}
W {a => ["-OR\n", 1, 2]}
W {a => ["-and\n\n", 1, 2]}
W {a => {'>' => ["-and\n", 1, 2]}}
W {a => ['-or', 1, 2]}
W {a => ['-AND', 1, 2]}
W {a => [-and => {'>' => 1}, {'<' => 5}]}
W {a => [-or => {'<' => 1}, {'>' => 5}]}
W {a => [{'>' => 1}, {'<' => 5}]}
W {a => [1, [2, 3]]}
W {a => [1, \'= b']}
W {a => [1, {-in => [2, 3]}]}
W {a => ['-and']} ## strict
W {a => {'=' => 1}}
W {a => {'!=' => 1}}
W {a => {'<>' => 1}}
W {a => {'<' => 1}}
W {a => {'>' => 1, '<' => 10}}
W {a => {'>=' => 1, '<=' => 10, '!=' => 5}}
W {a => {-like => 'x%'}}
W {a => {like => 'x%'}}
W {a => {LIKE => 'x%'}}
W {a => {-not_like => 'x%'}}
W {a => {'not like' => 'x%'}}
W {a => {'NOT LIKE' => 'x%'}}
W {a => {'not  like' => 'x%'}}
W {a => {'not_ like' => 'x%'}}
W {a => {-ilike => 'x%'}}
W {a => {-not_ilike => 'x%'}}
W {a => {-rlike => 'x'}}
W {a => {'~' => '^x'}}
W {a => {'~*' => '^x'}}
W {a => {'!~' => '^x'}}
W {a => {'@>' => 'x'}}
W {a => {'<@' => 'x'}}
W {a => {'&&' => 'x'}}
W {a => {'->>' => 'x'}}
W {a => {'-' => 1}}
W {a => {'--' => 1}}
W {a => {'is distinct from' => 1}}
W {a => {-is_distinct_from => 1}}
W {a => {'similar to' => 'x'}}
W {a => {'> now() - interval' => '1 day'}}
W {a => {'=' => undef}}
W {a => {'!=' => undef}}
W {a => {'<>' => undef}}
W {a => {-is => undef}}
W {a => {-is_not => undef}}
W {a => {is => undef}}
W {a => {'is not' => undef}}
W {a => {'IS NOT' => undef}}
W {a => {-not => undef}}
W {a => {-like => undef}}
W {a => {-not_like => undef}}
W {a => {-is_like => undef}}
W {a => {-not_rlike => undef}}
W {a => {'<' => undef}}
W {a => {-is => 1}}
W {a => {-is => \'TRUE'}}
W {a => {-is => {-value => undef}}}
W {a => {-value => undef}}
W {a => {-value => 1}}
W {a => {-value => [1, 2]}}
W {a => {-value => {b => 1}}}
W {a => {'=' => {-value => undef}}}
W {a => {'!=' => {-value => undef}}}
W {a => {'>' => {-value => 5}}}
W {a => {-ident => 'b'}}
W {a => {-ident => 't.b'}}
W {a => {'>' => {-ident => 'b'}}}
W {a => {-ident => undef}}
W {a => {-ident => ['t', 'b']}} ## strict
W {a => {'=' => \'now()'}}
W {a => {'>' => \['now() - ?::interval', '1 day']}}
W {a => {'=' => [1, 2]}}
W {a => {'!=' => [1, 2]}}
W {a => {'!=' => [-and => 1, 2]}}
W {a => {-like => ['a%', 'b%']}}
W {a => {-not_like => [-and => 'a%', 'b%']}}
W {a => {'=' => []}}
W {a => {'!=' => []}}
W {a => {-like => []}}
W {a => {-not_like => []}}
W {a => {'>' => []}}
W {a => {'=' => [undef]}}
W {a => {'=' => [1, undef]}}
W {a => {'=' => [[1, 2], 3]}}
W {a => {'=' => ['-or', 1]}}
W {a => {'=' => ['-and']}}
W {a => {-in => [1, 2, 3]}}
W {a => {-in => [1]}}
W {a => {-in => []}}
W {a => {-not_in => [1, 2]}}
W {a => {-not_in => []}}
W {a => {'not in' => [1]}}
W {a => {'NOT IN' => [1]}}
W {a => {in => [1]}}
W {a => {-in => 5}}
W {a => {-in => \'(SELECT id FROM t)'}}
W {a => {-in => \'SELECT id FROM t'}}
W {a => {-in => \'((SELECT id FROM t))'}}
W {a => {-in => \'(1), (2)'}}
W {a => {-in => \' ( 1, (2 + 3) ) '}}
W {a => {-in => \'(a) + (b)'}}
W {a => {-in => \'((a) + (b))'}}
W {a => {-in => \'(()'}}
W {a => {-in => \'(a \) b)'}}
W {a => {-in => \'(((1)))'}}
W {a => {-in => \'((1) + (2))'}}
W {a => {-in => \'(((1) + (2)))'}}
W {a => {-in => \'((1)) + ((2))'}}
W {a => {-in => \'( ( (1), (2) ) )'}}
W {a => {-in => \'(( (1), (2) ) + 3)'}}
W {a => {-in => \'((a \) b))'}}
W {a => {-in => \'((a) \)'}}
W {a => {-in => \'((a)) )'}}
W {a => {-in => \'( ((a))'}}
W {a => {-in => \'((((((((((1))))))))))'}}
W {a => {-in => \'((((((((((1) + (2))))))))))'}}
W {a => {-in => \'(((((((((((1) + (2)))))))))) + 3)'}}
W {a => {-not_in => \['((SELECT ?) + (SELECT ?))', 1, 2]}}
W {a => {-in => \['(SELECT id FROM t WHERE x = ?)', 5]}}
W {a => {-not_in => \['SELECT id FROM t WHERE x = ?', 5]}}
W {a => {-in => [\'now()', 1]}}
W {a => {-in => [{-ident => 'b'}, {-value => 2}]}}
W {a => {-in => [{-upper => 'x'}]}}
W {a => {-in => [[1, 2]]}}
W {a => {-in => undef}}
W {a => {-in => [1, undef]}} ## strict
W {a => {-in => {}}} ## strict
W {a => {-in => \''}} ## strict
W {a => {-in => \'()'}} ## strict
W {a => {-between => [1, 2]}}
W {a => {-between => [{-lower => 'x', -upper => 'y'}, 2]}}
W {a => {-between => [{-or => {}, -lower => 'x', -upper => 'y'}, 2]}}
W {a => {-not_between => [1, {-nest => undef, -lower => 'x'}]}}
W {a => {-between => [{-and => [], -lower => 'x'}, 2]}} ## strict
W {a => {-not_between => [1, 2]}}
W {a => {'not between' => [1, 2]}}
W {a => {-between => \'1 AND 2'}}
W {a => {-between => \['? AND ?', 1, 2]}}
W {a => {-between => [\'now()', \'now() + 1']}}
W {a => {-between => [\'1 AND 2']}}
W {a => {-between => [{-ident => 'b'}, {-value => 5}]}}
W {a => {-between => [1]}}
W {a => {-between => [1, 2, 3]}}
W {a => {-between => [1, undef]}}
W {a => {-between => 1}}
W {a => {-between => []}}
W {a => {-between => [{}, 1]}}
W {a => {-and => [1, 2]}}
W {a => {-or => [1, 2]}}
W {a => {-and => [{'>' => 1}, {'<' => 5}]}}
W {a => {-or => {'<' => 1, '>' => 5}}}
W {a => {-and => {'>' => 1}}}
W {a => {-or => []}} ## strict
W {a => {-and => {}}} ## strict
W {a => {-or => 1}}
W {a => {}} ## strict
W {a => {-json => {b => 1}}}
W {a => {-json => [1, 2]}}
W {a => {-json => undef}}
W {a => {'=' => {-json => [1]}}}
W {a => {'@>' => {-json => {b => 1}}}}
W {a => {'=' => {-lower => 'X'}}}
W {a => {'=' => {-coalesce => ['x', \'now()']}}}
W {a => {'>' => {-func => ['now']}}}
W {a => {-nest => 1}} ## strict
W {a => {-bind => ['a', 1]}} ## strict
W {a => {-asc => 1}} ## strict
W {a => {-not => 1}} ## strict
W {a => {-bool => 1}}
W {a => {-func => 1}}
W {a => {-like2 => 1}} ## strict
W {a => {'' => 1}} ## strict
W {a => {'; drop table' => 1}}
W {a => {"\x{e9}" => 1}} ## strict
W {a => {"like\tx" => 1}} ## strict
W {a => {'=' => {}}} ## strict
W {a => {'=' => {b => 1}}}
W {a => {'=' => {b => 1, c => 2}}}
W {a => bless({}, 'Foo')}
W {a => {'>' => bless([], 'Foo')}}
W {a => \\'x'}
W {a => sub {1}}
W {a => \*STDOUT}
W {-or => [{a => {-in => [1, 2]}, b => {-between => [1, 2]}}, {-and => [c => {-like => 'x%'}, -not => {d => undef}]}]}

[02-where]
W {-and => [{a => 1}, {b => 2}]}
W {-or => [{a => 1}, {b => 2}]}
W {-and => [a => 1, b => 2]}
W {-or => [a => 1, b => 2]}
W {-or => {a => 1, b => 2}}
W {-and => {a => 1, b => 2}}
W {-or => {a => 1}}
W {-and => [a => 1]}
W {-and => []}
W {-or => []}
W {-and => {}}
W {-or => {}}
W {-and => [], a => 1}
W {-and => [], -or => {}}
W {-and => [], -or => {}, -nest => undef}
W {a => 1, -or => {-and => [], -or => []}}
W [-and => {-and => [], -or => {}}, a => 1]
W {-or => {}, a => 1}
W {-and => [{}, []]}
W {-and => [[], {a => 1}]}
W {-and => [{}, {a => 1}]}
W {-and => [-and => [], a => 1]}
W {-and => [-or => {}, a => 1]}
W {-and => [-or => {}, -and => []]}
W {-and => [-or => {-nest => undef}, a => 1]}
W {-or => [-and => [a => 1, b => 2], -and => [c => 3, d => 4]]}
W {-or => [-and => {a => 1, b => 2}, {c => 3}], e => 5}
W {-and => [-or => [a => 1, b => 2], -or => [c => 3, d => 4]]}
W {-AND => [a => 1, b => 2]}
W {-Or => [a => 1, b => 2]}
W {-and => [\'a = 1', \['b = ?', 2]]}
W {-and => [a => 1, [b => 2, c => 3]]}
W {-and => 1}
W {-and => undef}
W {-and2 => [a => 1]} ## strict
W {-not => {a => 1}}
W {-not => {a => 1, b => 2}}
W {-not => [a => 1, b => 2]}
W {-not => \'a = b'}
W {-not => 'x'}
W {-not => undef} ## strict
W {-not => {}} ## strict
W {-not_bool => 'active'}
W {-bool => 'active'}
W {-bool => 't.active', a => 1}
W {-bool => \'a OR b'}
W {-bool => {a => 1}}
W {-bool => undef}
W {-not_bool => {a => 1, b => 2}}
W {-not_bool => {}} ## strict
W {-nest => {a => 1, b => 2}}
W {-nest => [a => 1, b => 2]}
W {-nest => \'a = b'}
W {-nest => undef}
W {-nest => {}, a => 1}
W {-ident => 'a'}
W {-ident => undef}
W {-value => 1}
W {-value => undef}
W {-json => [1]}
W {-lower => 'x'}
W {-coalesce => ['x', 'y']}
W {-now => []}
W {-now => undef} ## strict
W {-func => ['now']}
W {-func => ['coalesce', {-ident => 'a'}, 0]}
W {-func => ['COALESCE', \'a', 'x']}
W {-func => ['a;b']} ## strict
W {-func => []} ## strict
W {-func => 'now'}
W {-not_lower => 'x'}
W {-not_not_bool => 'x'}
W {-not_and => [a => 1, b => 2]}
W {-not_or => {a => 1, b => 2}}
W {-not_ => 1} ## strict
W {-not_in => [1]} ## strict
W {-in => ['a', 1, 2]} ## strict
W {-between => ['a', 1, 2]} ## strict
W {-is => ['a', undef]} ## strict
W {-op => ['=', {-ident => 'a'}, 1]} ## strict
W {-literal => ['a = 1']} ## strict
W {-row => [1, 2]} ## strict
W {-list => [1, 2]} ## strict
W {-asc => 'a'} ## strict
W {-is_null => 'a'} ## strict
W {-bind => ['a', 1]} ## strict
W {-values => [1]} ## strict
W {-select => {from => 't'}} ## strict
W {'-foo bar' => 'x'}
W {'-foo;bar' => 'x'}
W {'-go x' => 'x'}
W {-md5 => 'x'} ## strict
W {'' => 1}
W {'' => \'a = b'} ## strict
W {'=' => ['a', 1]} ## strict
W {'-' => 1} ## strict
W [a => 1]
W [a => 1, b => 2]
W [{a => 1}, {b => 2}]
W [{a => 1, b => 2}, {c => 3}]
W [{a => 1}]
W [[a => 1, b => 2], [c => 3]]
W [-and => [a => 1, b => 2], c => 3]
W [-or => {a => 1, b => 2}, c => 3]
W [\'a = b', \['c = ?', 1]]
W [\'a = b']
W [{}, []]
W [{}, a => 1]
W [[], a => 1]
W [a => 1, {}]
W [a => undef]
W [a => [1, 2], b => {'>' => 1}]
W [-and => {}, -or => []]
W [-and => {}, -or => [], a => 1]
W ['a'] ## strict
W [a => 1, 'b'] ## strict
W [undef]
W ['']
W ['', 1]
W [1, 2]
W [bless({}, 'Foo')]
W [\\'x']
W [sub {1}]
W \'a = b'
W \['a = ? AND b = ?', 1, 2]
W \'' ## strict
W \undef ## strict
W 'a = 1' ## strict
W 5 ## strict
W bless({}, 'Foo') ## strict

[03-order]
O 'a'
O 'a.b'
O \'a DESC NULLS LAST'
O \['a = ? DESC', 1]
O ['a', 'b']
O []
O ['a', \'b DESC']
O {-asc => 'a'}
O {-desc => 'a'}
O {-ASC => 'a'}
O {-Desc => 'a'}
O {-asc => ['a', 'b']}
O {-desc => \'lower(a)'}
O {-desc => \['a = ?', 1]}
O [{-asc => 'a'}, {-desc => 'b'}]
O ['a', {-desc => ['b', 'c']}, \'d']
O [['a', 'b'], 'c']
O [[['a']]] ## strict
O {-asc => [['a', 'b'], 'c']}
O {-asc => []}
O [{-asc => []}, 'a']
O {-asc => undef} ## strict
O [undef] ## strict
O ['a', undef] ## strict
O {-asc => {-desc => 'a'}} ## strict
O {-asc => 'a', -desc => 'b'}
O {-asc => 'a', limit => 1}
O {-ascending => 'a'} ## strict
O {foo => 'a'} ## strict
O ''
O 0
O '0'
O 1
O bless({}, 'Foo') ## strict
O {}
O {order_by => 'a'}
O {order_by => ['a', {-desc => 'b'}]}
O {order_by => {-desc => 'a'}}
O {order_by => \'a DESC'}
O {order_by => \['a = ? DESC', 1], limit => 5} ## fixed
O {order_by => []}
O {order_by => ''} ## strict
O {order_by => '0'}
O {order_by => undef}
O {order_by => {limit => 1}} ## strict
O {limit => 10}
O {limit => 10, offset => 20}
O {offset => 5}
O {limit => undef, offset => undef}
O {limit => '10'}
O {limit => 0}
O {limit => \'ALL'} ## strict
O {limit => [1]} ## strict
O {group_by => ['a']}
O {group_by => ['a', 'b.c']}
O {group_by => \'a, b'}
O {group_by => [\'lower(a)', 'b']}
O {group_by => []} ## strict
O {group_by => 'a'}
O {group_by => {}}
O {group_by => [undef]} ## strict
O {group_by => ['a'], having => {'count(*)' => {'>' => 5}}}
O {group_by => ['a'], having => \['count(*) > ?', 5]}
O {group_by => ['a'], having => {a => 1, b => 2}}
O {group_by => ['a'], having => [a => 1, b => 2]}
O {having => {}} ## strict
O {having => 'count(*) > 5'} ## strict
O {for => 'update'}
O {for => \'share'}
O {for => \'update skip locked'}
O {for => 'share'}
O {for => 'UPDATE'}
O {for => []}
O {for => undef}
O {group_by => ['a'], having => {b => 1}, order_by => 'c', limit => 1, offset => 2, for => 'update'}
select('t', '*', {a => 1}, {order_by => 'a', limit => 1})
select('t', '*', {a => 1}, ['a', {-desc => 'b'}])
select('t', '*', [a => 1, b => 2], {-desc => 'a'})

[04-insert]
insert('t', {a => 1})
insert('t', {a => 1, b => 2, c => 3})
insert('t', {b => 1, a => 2})
insert('t', {a => undef})
insert('t', {a => \'now()'})
insert('t', {a => \['? + 1', 5]})
insert('t', {a => [1, 2]})
insert('t', {a => ['now() + ?', 1]})
insert('t', {a => []})
insert('t', {a => {-json => {b => 1}}})
insert('t', {a => {json => {b => 1}}})
insert('t', {a => {b => 1, -c => 2}})
insert('t', {a => {}})
insert('t', {a => {-value => [1, 2]}})
insert('t', {a => {-value => {-ident => 'b'}}})
insert('t', {a => {-value => 1, -json => 2}})
insert('t', {a => {-JSON => 1}})
insert('t', {a => {-ident => 'b'}})
insert('t', {a => {-lower => 'X'}})
insert('t', {a => {-func => ['now']}})
insert('t', {a => {-lower => 'x', -upper => 'y'}})
insert('t', {a => 1}, {on_conflict => [a => {a => {-lower => 'x'}, b => [1], c => {-json => [1]}}]})
insert('t', {a => bless({}, 'Foo')})
insert('t', {'a.b' => 1, 'c"d' => 2})
insert('t', {-a => 1}) ## strict
insert('t', {}) ## strict
insert('t', [1, 2, 3])
insert('t', [1, undef, \'now()', {-json => [1]}])
insert('t', [[1, 2], 3])
insert('t', [{-json => [1]}, 2])
insert('t', []) ## strict
insert('t', [{}])
insert('t', [{-lower => 'x'}, [1]])
insert('t', [{a => 1}])
insert('t', [{a => 1, b => 2}, {a => 3, b => 4}])
insert('t', [{a => 1}, {b => 2}])
insert('t', [{a => 1}, {}])
insert('t', [{a => 1, b => \'now()'}, {a => undef, c => {-json => [1]}}, {c => [1, 2]}])
insert('t', [{a => 1}, 2])
insert('t', [{a => 1}, undef])
insert('t', [{a => 1}, {-b => 2}]) ## strict
insert('t', \'DEFAULT VALUES')
insert('t', \['(?, ?)', 1, 2])
insert('t', \['SELECT a FROM u WHERE b = ?', 1], {returning => 'id'})
insert('t', \'') ## strict
insert('t', 'x')
insert('t', undef) ## strict
insert(\'t AS x', {a => 1})
insert('s.t', {a => 1})
insert(['a', 'b'], {a => 1}) ## strict
insert(undef, {a => 1}) ## strict
insert('t', {a => 1}, {})
insert('t', {a => 1}, undef)
insert('t', {a => 1}, {returning => 'id'})
insert('t', {a => 1}, {returning => '*'})
insert('t', {a => 1}, {returning => ['id', 'a']})
insert('t', {a => 1}, {returning => \'id AS x'})
insert('t', {a => 1}, {returning => [\'id AS x', 'a']})
insert('t', {a => 1}, {returning => \['id + ?', 1]}) ## fixed
insert('t', {a => 1}, {returning => undef})
insert('t', {a => 1}, {returning => 0})
insert('t', {a => 1}, {returning => ''})
insert('t', {a => 1}, {returning => []}) ## strict
insert('t', {a => 1}, {returning => {}}) ## strict
insert('t', {a => 1}, {on_conflict => undef})
insert('t', {a => 1}, {on_conflict => \'DO NOTHING'})
insert('t', {a => 1}, {on_conflict => \'(a) DO UPDATE SET a = EXCLUDED.a'})
insert('t', {a => 1}, {on_conflict => \['(a) DO UPDATE SET a = ?', 2]})
insert('t', {a => 1}, {on_conflict => [a => {a => 2}]})
insert('t', {a => 1}, {on_conflict => [['a', 'b'] => {a => 2, b => \'EXCLUDED.b'}]})
insert('t', {a => 1}, {on_conflict => [a => {a => 2}], returning => 'id'})
insert('t', {a => 1}, {on_conflict => undef, returning => ['id']})
insert('t', {a => 1}, {on_conflict => [a => {a => undef, b => {-json => [1]}, c => [1, 2]}]})
insert('t', {a => 1}, {on_conflict => [\'(a) WHERE b' => {a => 2}]})
insert('t', {a => 1}, {on_conflict => [a => {}]}) ## strict
insert('t', {a => 1}, {on_conflict => [[] => {a => 1}]}) ## strict
insert('t', {a => 1}, {on_conflict => [undef, {a => 1}]}) ## strict
insert('t', {a => 1}, {on_conflict => ['a']})
insert('t', {a => 1}, {on_conflict => ['a', {a => 1}, 'x']}) ## strict
insert('t', {a => 1}, {on_conflict => [[], []]})
insert('t', {a => 1}, {on_conflict => {}})
insert('t', {a => 1}, {on_conflict => 'x'})
insert('t', {a => 1}, {foo => 1}) ## strict
insert('t', {a => 1}, 'x')
insert('t', [{a => 1}, {a => 2}], {on_conflict => undef, returning => 'id'})
insert('users', {name => 'sri', email => 's@example.com', role => 'admin', active => 1}, {on_conflict => [email => {name => 'sri'}], returning => 'id'})

[05-update-delete]
update('t', {a => 1})
update('t', {a => 1, b => 2})
update('t', {a => undef})
update('t', {a => \'a + 1'})
update('t', {a => \['a + ?', 1]})
update('t', {a => [1, 2]})
update('t', {a => ['a + ?', 1]})
update('t', {a => {-json => [1]}})
update('t', {a => {-value => {b => 1}}})
update('t', {a => {-ident => 'b'}})
update('t', {a => {-lower => 'X'}})
update('t', {a => {b => 1}})
update('t', {a => {-lower => 'x', -upper => 'y'}})
update('t', {a => {-json => 1, b => 2}})
update('t', {a => {}})
update('t', {a => []})
update('t', {a => bless([], 'Foo')})
update('t', {'t.a' => 1})
update('t', {-a => 1})
update('t', {}) ## strict
update('t', [a => 1])
update('t', undef)
update('t', {a => 1}, {id => 1})
update('t', {a => 1}, {id => 1, b => {'>' => 2}})
update('t', {a => 1}, undef, {returning => 'id'})
update('t', {a => 1}, {id => 1}, {returning => ['id', 'a']})
update('t', {a => 1}, {id => 1}, {returning => \'*'})
update('t', {a => 1}, {id => 1}, {returning => \['a + ?', 1]})
update('t', {a => 1}, {id => 1}, {returning => undef})
update('t', {a => 1}, {id => 1}, {returning => ''}) ## fixed
update('t', {a => 1}, {id => 1}, {returning => 0})
update('t', {a => 1}, {id => 1}, {})
update('t', {a => 1}, {id => 1}, {where => {x => 1}}) ## strict
update('t', {a => 1}, {id => 1}, {on_conflict => undef}) ## strict
update(\'t AS x', {a => 1})
update(['a', 'b'], {a => 1}) ## strict
update('t', {a => 1}, 'id = 1') ## strict
delete('t')
delete('t', undef)
delete('t', {})
delete('t', {id => 1})
delete('t', {id => [1, 2]}, {returning => '*'})
delete('t', {id => 1}, {returning => ['id']})
delete('t', {id => 1}, {returning => ''}) ## fixed
delete('t', {id => 1}, {returning => 0})
delete('t', {id => 1}, {returning => undef})
delete('t', \'id = 1')
delete('t', 'id = 1') ## strict
delete(\'t x', {id => 1})
delete('t', {id => 1}, {foo => 1}) ## strict
delete(['a', 'b'], {id => 1}) ## strict

[07-methods]
where({a => 1})
where({a => 1, b => 2})
where({a => 1}, 'a')
where({a => 1}, {-desc => 'a'})
where({a => 1}, {order_by => 'a', limit => 5})
where(undef, 'a')
where(undef)
where()
where({})
where([])
where({-and => []}, ['a'])
where([a => 1, b => 2], ['a', 'b'])
where(\'a = b')
where('a = b') ## strict
where({a => 1}, {group_by => ['a'], having => {b => 1}})
where({a => 1}, '')
where({a => 1}, 0)
values({a => 1, b => 2})
values({b => 1, a => undef})
values({a => [1, 2]})
values({a => \'now()'})
values({a => \['? + ?', 1, 2]})
values({a => {-json => [1]}})
values({a => {-value => 1}, b => {c => 1}, d => {-lower => 'x'}, e => {}})
values({a => bless({}, 'Foo')})
values(undef)
values({})
values()
values([1])
values(1)

[08-options]
W {a => 1, b => [1, 2]}
W [a => 1, b => 2]
W [a => 1, [b => 2, c => 3], {d => 4, e => 5}]
W {a => [-and => 1, 2], b => [-or => 3, 4]}
W {a => {'=' => [1, 2]}, b => {-like => 'x'}}
W {a => undef, b => {'!=' => undef}}
W {a => {-in => []}, b => {-not_in => []}}
W {a => []}
W {a => {-between => [1, 2]}, b => {-in => [1, 2]}}
W {-or => [a => 1, b => 2], c => [3, 4]}
W {-not => {a => 1}, -bool => 'b'}
W {a => {-ident => 'b'}, c => {-value => [1]}, e => {-json => [1]}}
W {a => \['= ?', 2]}
W {a => \['= ?', [x => 2]]}
W {a => {-in => \['(SELECT ?)', [y => 1]]}, b => {-between => \['? AND ?', [b => 1], [b => 2]]}}
W {a => {'>' => {-lower => 'X'}}}
W {a => {-like => ['x', 'y']}, b => {-not_like => ['x', 'y']}}
select('t', ['a', [b => 'c']], {a => 1}, {group_by => ['a'], having => {b => [1, 2]}, order_by => {-desc => 'a'}, limit => 5, offset => 10, for => 'update'})
select(['t', [-left => 'u', t_id => 'id']], '*', [a => 1, b => 2], ['a', {-asc => 'b'}])
insert('t', {a => 1, b => [1, 2], d => undef})
insert('t', {c => \['? + ?', 1, 2]})
insert('t', {c => \['? + ?', [c => 1], [c => 2]]})
insert('t', {a => [1, 2]}, {on_conflict => [a => {a => [3]}], returning => 'id'})
insert('t', [{a => 1}, {b => [2]}])
insert('t', [1, [2]])
update('t', {a => [1, 2], c => {-json => [1]}}, {id => [1, 2]}, {returning => '*'})
update('t', {b => \['? + 1', [b => 1]]}, {id => 1})
delete('t', [a => 1, b => {-in => [1, 2]}])
where({a => 1, b => [1, 2]}, {-desc => 'a'})
values({a => 1, b => [1, 2]})
values({c => \['?', [c => 1]]})
O {offset => 5}
O {limit => undef, offset => 0}
O {limit => 0, offset => 5}
O {order_by => 'a', offset => 5, for => 'update'}
O {offset => [1]} ## strict
where({a => 1}, {offset => 5})
insert('t', {a => 1}, {on_conflict => undef})

[09-quoting]
W {'a"b' => 1}
W {'a`b' => 1}
W {'a]b' => 1}
W {'a[b' => 1}
W {'a\\b' => 1}
W {'a""b' => 1}
W {'"' => 1} ## strict
W {'a"' => 1}
W {'a.b.c' => 1}
W {'a.*' => 1}
W {'a b' => 1}
W {'a;b' => 1}
W {"a\nb" => 1}
W {'go x' => 1}
W {"a\ngo x" => 1}
W {"a\n GO\tx" => 1}
W {'gopher' => 1}
W {'a.go x' => 1} ## strict
W {'a..b' => 1} ## strict
W {'.a' => 1} ## strict
W {'a.' => 1} ## strict
W {'.' => 1} ## strict
W {"a\0b" => 1} ## strict
W {"n\x{e4}me" => 1}
W {"\x{442}\x{435}" => "\x{263a}"}
W {"n\x{e4}me" => 1, "\x{442}\x{435}" => 2}
W {"\x{442}" => 1, "x\x{e4}" => 2, "z" => 3, "\x{e4}\x{442}" => 4, "\x{e4}x" => 5}
W {"\x{e4}" => 1} ## fixed
W {"a\x{e4}" => \"= '\x{442}'"}
W {a => \"= '\x{442}'", "b\x{e4}" => 1}
W [a => "caf\x{e9}", "b\x{e4}" => 1, -not => {"\x{442}" => 1}, "c\x{e4}" => 2]
W {-or => ["b\x{e4}" => 1, "c\x{e4}" => [1, 2], -and => ["\x{442}" => 1, "d\x{e4}" => 1]]}
update('t', {a => ["caf\x{e9}"]}, ["b\x{e4}" => 1, "\x{442}" => \'= 1'], {returning => ["\x{e4}"]})
insert('t', {"b\x{e4}" => 1, "\x{442}" => 2, "z\x{e4}" => 3}, {returning => ["\x{e4}"]})
select("t\x{e4}", ["b\x{e4}"], undef, {order_by => ["c\x{e4}", "\x{442}"]})
W {"\x{263a}" => 1} ## fixed
select("t\x{e4}", ["\x{442}"], {a => 1})
select('t', "\x{442} AS x")
select('t', ['a"b', ['c"d' => 'e"f']], {'g"h' => 1}, {order_by => 'i"j', group_by => ['k"l']})
select(['a"b', ['c"d', 'e"f' => 'g"h']])
insert('a"b', {'c"d' => 1}, {returning => 'e"f', on_conflict => ['g"h' => {'i"j' => 1}]})
update('a"b', {'c"d' => 1}, {'e"f' => 1}, {returning => ['g"h']})
delete('a"b', {'c"d' => 1}, {returning => ['e"f']})
select('t', ['a;b'])
select('a;b')
select('t', '*', undef, {group_by => ['a;b']})
select('t', '*', undef, {order_by => 'a;b'})
select(['a', ['b', 'c;d' => 'e']])
insert('t', {a => 1}, {returning => 'a;b'})
update('t', {'a;b' => 1})
