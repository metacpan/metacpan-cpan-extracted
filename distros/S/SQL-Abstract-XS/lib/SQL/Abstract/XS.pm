package SQL::Abstract::XS;

# Copyright (C) 2026, Sebastian Riedel.
#
# This program is free software, you can redistribute it and/or modify it under the same terms as Perl itself.

use 5.016;
use strict;
use warnings;

our $VERSION = '1.02';

require XSLoader;
XSLoader::load('SQL::Abstract::XS', $VERSION);

1;

=encoding utf8

=head1 NAME

SQL::Abstract::XS - Very fast SQL generation

=head1 SYNOPSIS

  use SQL::Abstract::XS;

  my $sql = SQL::Abstract::XS->new;

  # "SELECT * FROM users WHERE id = ?", 23
  $sql->select('users', '*', {id => 23});

  # "SELECT id, name FROM users WHERE ( active = ? AND role IN ( ?, ? ) )  ORDER BY name DESC LIMIT ?", 1, 'admin',
  #   'editor', 10
  $sql->select('users', ['id', 'name'], {active => 1, role => {-in => ['admin', 'editor']}},
    {order_by => {-desc => 'name'}, limit => 10});

  # "INSERT INTO users (email, name) VALUES (?, ?)  ON CONFLICT (email) DO UPDATE SET name = ? RETURNING id",
  #   'sri@example.com', 'sri', 'sri'
  $sql->insert('users', {name => 'sri', email => 'sri@example.com'},
    {on_conflict => [email => {name => 'sri'}], returning => 'id'});

  # "UPDATE users SET name = ? WHERE id = ?", 'sri', 23
  $sql->update('users', {name => 'sri'}, {id => 23});

  # "DELETE FROM users WHERE id = ?", 23
  $sql->delete('users', {id => 23});

=head1 DESCRIPTION

L<SQL::Abstract::XS> generates SQL from Perl data structures, like L<SQL::Abstract> does, with the PostgreSQL features
of L<SQL::Abstract::Pg> built in. It is written in C and generates a typical statement in less than half a
microsecond, which is about 250 times faster. That makes generating SQL about as fast as not generating it:

                        SQL::Abstract::Pg  SQL::Abstract::XS  SQL written by hand
  Generate a statement            91.4 us            0.36 us                    -
  SELECT with Mojo::Pg            95.1 us            36.0 us              35.8 us
  UPDATE with Mojo::Pg           131.6 us            37.7 us              36.1 us

The first line is the average of eight typical statements, the other two are whole queries for one row to a local
PostgreSQL server. See L</"PERFORMANCE">.

For everything both modules accept, the SQL and the bind values are exactly the same as those of L<SQL::Abstract::Pg>
1.01 with L<SQL::Abstract> 2.000004, down to the whitespace. For other databases than PostgreSQL there are
L</"DIALECTS">. What the two modules do not have in common:

=over 2

=item * There is only SQL generation. No expansion and rendering phases to hook into, no custom operators, no plugins
and nothing to override in a subclass.

=item * Input that makes no sense is an error here, where the original would often generate something anyway. See
L</"DIFFERENCES">.

=item * No Perl code runs while a statement is generated, and no input can make it crash. See L</"SECURITY">.

=back

All features are explained with examples in L<SQL::Abstract::XS::Tutorial>.

=head1 MOJO::PG AND MOJO::SQLITE

L<Mojo::Pg> and L<Mojo::SQLite> both let you replace the generator they use.

  use Mojo::Pg;
  use SQL::Abstract::XS;

  my $pg = Mojo::Pg->new('postgresql://postgres@/test');
  $pg->abstract(SQL::Abstract::XS->new(array_datatypes => 1, name_sep => '.', quote_char => '"'));
  $pg->db->select('users', '*', {id => 23});

  use Mojo::SQLite;
  use SQL::Abstract::XS;

  my $sqlite = Mojo::SQLite->new('sqlite:test.db');
  $sqlite->abstract(SQL::Abstract::XS->new(dialect => 'SQLite', name_sep => '.', quote_char => '"'));
  $sqlite->db->select('users', '*', {id => 23});

These are the options the two use themselves, plus the L</"dialect"> for SQLite. See L</"DIALECTS"> for what works
with which database.

=head1 OPTIONS

L</"new"> takes these options, all of them optional. Options that are C<undef> are not set, and neither are those that
are C<0> or an empty string, unless it says otherwise below.

=head2 array_datatypes

  my $sql = SQL::Abstract::XS->new(array_datatypes => 1);

  # "INSERT INTO users (roles) VALUES (?)", ['admin', 'editor']
  $sql->insert('users', {roles => ['admin', 'editor']});

Array references in L</"insert"> and L</"update"> are values, for databases with array types like PostgreSQL. They
always are, the option only exists so that the options of L<Mojo::Pg> can be used as they are. Turning it off with
C<0> or an empty string is an error.

=head2 bindtype

  my $sql = SQL::Abstract::XS->new(bindtype => 'columns');

  # "SELECT * FROM users WHERE ( age > ? AND name = ? )", ['age', 18], ['name', 'sri']
  $sql->select('users', '*', {name => 'sri', age => {'>' => 18}});

With C<columns> every value comes with the name of its column, for drivers that need to know which type to bind it as.
Values of literal SQL have to be in this form too then, as in C<\['age E<gt> ?', [age =E<gt> 18]]>. Defaults to
C<normal>.

=head2 case

  my $sql = SQL::Abstract::XS->new(case => 'lower');

  # "select * from users where name like ?", 'sri%'
  $sql->select('users', '*', {name => {-like => 'sri%'}});

Keywords and operators in C<lower> or C<upper> case, defaults to C<upper>. Names and literal SQL are never changed.

=head2 cmp

  my $sql = SQL::Abstract::XS->new(cmp => 'like');

  # "SELECT * FROM users WHERE name LIKE ?", 'sri%'
  $sql->select('users', '*', {name => 'sri%'});

Operator to compare a column with a value that comes without one, defaults to C<=>.

=head2 dialect

  my $sql = SQL::Abstract::XS->new(dialect => 'SQLite');

  # "SELECT * FROM users  LIMIT -1 OFFSET ?", 20
  $sql->select('users', '*', undef, {offset => 20});

Database to write SQL for, C<Pg> or C<SQLite>, defaults to C<Pg>. These are the names of the L<DBI> drivers, and case
matters. It changes no other option, so names are still only quoted if you set L</"quote_char">. See L</"DIALECTS">
for everything that depends on it.

=head2 escape_char

  my $sql = SQL::Abstract::XS->new(quote_char => '"', escape_char => '\\');

  # 'SELECT * FROM "odd\\"name"'
  $sql->select('odd"name');

What a L</"quote_char"> inside of a name is escaped with. Defaults to the quote character itself, which is what SQL
wants.

=head2 logic

  my $sql = SQL::Abstract::XS->new(logic => 'and');

  # "SELECT * FROM users WHERE ( active = ? AND role = ? )", 1, 'admin'
  $sql->select('users', '*', [active => 1, role => 'admin']);

How conditions in an array are combined, C<and> or C<or>, defaults to C<or>.

=head2 name_sep

  my $sql = SQL::Abstract::XS->new(name_sep => '.', quote_char => '"');

  # 'SELECT "users"."name" FROM "public"."users"'
  $sql->select('public.users', ['users.name']);

Separator between the parts of a name, which are quoted one by one. Without it names are split at dots, but columns
in joins are not recognized as coming with their table. With an empty string a name is quoted as a whole.

  my $whole = SQL::Abstract::XS->new(name_sep => '', quote_char => '"');

  # 'SELECT * FROM "odd.name"'
  $whole->select('odd.name');

=head2 quote_char

  my $sql = SQL::Abstract::XS->new(quote_char => '"');

  # 'SELECT "name" FROM "users" WHERE "id" = ?', 23
  $sql->select('users', ['name'], {id => 23});

  my $brackets = SQL::Abstract::XS->new(quote_char => ['[', ']']);

  # "SELECT [name] FROM [users]"
  $brackets->select('users', ['name']);

Character to quote table and column names with, or an array with two of them if they open and close differently.
Names are not quoted by default, and then they are checked for what could be an attempt to inject SQL instead. See
L</"SECURITY">.

=head2 sqlfalse

  my $sql = SQL::Abstract::XS->new(sqlfalse => 'FALSE');

  # "SELECT * FROM users WHERE FALSE"
  $sql->select('users', '*', {id => {-in => []}});

SQL for a condition that can never be true, defaults to C<0=1>.

=head2 sqltrue

  my $sql = SQL::Abstract::XS->new(sqltrue => 'TRUE');

  # "SELECT * FROM users WHERE TRUE"
  $sql->select('users', '*', {id => {-not_in => []}});

SQL for a condition that is always true, defaults to C<1=1>.

=head1 DIALECTS

Where databases have different ways to write the same thing, the L</"dialect"> picks the right one. That is all it
does: B<a dialect changes how something is written, never whether it is allowed>. What a database does not have is
still generated, and it is the database that complains.

  Feature                                 Pg        SQLite
  offset without limit                    OFFSET ?  LIMIT -1 OFFSET ?
  limit, with or without offset           yes       yes
  on_conflict                             yes       yes, since 3.24
  returning                               yes       yes, since 3.35
  Right and full joins                    yes       yes, since 3.39
  Many rows, all with the same columns    yes       yes
  Many rows with different columns        yes       no, DEFAULT is not a value
  for                                     yes       no, there are no row locks
  Operators like ILIKE, ~* and @>         yes       no
  Arrays as values                        yes       no, there are no array types
  -json with Mojo::Pg and Mojo::SQLite    yes       yes

SQL in this table is what a dialect writes differently, C<yes> and C<no> say if the database has the feature. What is
not listed works with both.

=head2 Pg

  my $sql = SQL::Abstract::XS->new(dialect => 'Pg');

  # "SELECT * FROM users  ORDER BY id OFFSET ?", 20
  $sql->select('users', '*', undef, {order_by => 'id', offset => 20});

PostgreSQL, the default, and exactly what L<SQL::Abstract::Pg> generates.

=head2 SQLite

  my $sql = SQL::Abstract::XS->new(dialect => 'SQLite');

  # "SELECT * FROM users  ORDER BY id LIMIT -1 OFFSET ?", 20
  $sql->select('users', '*', undef, {order_by => 'id', offset => 20});

SQLite has no C<OFFSET> without a C<LIMIT>, and a negative one means that there is none. What to use for the features
it does not have:

=over 2

=item * Many rows with different columns: give all rows the same columns, with C<undef> for C<NULL>, or insert them
one by one.

=item * C<for>: leave it out. SQLite does not lock rows but the whole database, with a transaction.

=item * C<-ilike>: C<-like>, which ignores the case of ASCII characters in SQLite.

=item * Arrays: C<-json>, with L<Mojo::SQLite>. Do not rely on an error here, drivers can take an array reference for
a string.

=back

=head1 METHODS

All methods but L</"new"> and L</"values"> return the statement followed by its bind values in list context, and only
the statement in scalar context. They throw an exception for input they cannot make a statement of, see L</"ERRORS">.

=head2 new

  my $sql = SQL::Abstract::XS->new;
  my $with_options = SQL::Abstract::XS->new(quote_char => '"', name_sep => '.');
  my $with_hash    = SQL::Abstract::XS->new({quote_char => '"', name_sep => '.'});

Construct a new L<SQL::Abstract::XS> object with L</"OPTIONS">. Objects cannot be changed once they have been made,
and can be used for as many statements and from as many threads as you like.

=head2 select

  my ($stmt, @bind) = $sql->select($table);
  my ($stmt, @bind) = $sql->select($table, $fields, $where, $order);
  my ($stmt, @bind) = $sql->select($table, $fields, $where, \%options);

Generate a C<SELECT> statement. The table can be a name, a reference to literal SQL, or an array of them that can also
contain joins. The fields can be a string that is used as it is, or an array of names, C<[$name =E<gt> $alias]> pairs
and references to literal SQL, and default to C<*>.

  # "SELECT users.name, posts.title AS headline FROM users JOIN posts ON (posts.user_id = users.id) WHERE
  #   posts.published = ?", 1
  $sql->select(['users', ['posts', user_id => 'id']], ['users.name', ['posts.title' => 'headline']],
    {'posts.published' => 1});

The last argument is what to order by, or a hash with these options, all of them optional:

  # "SELECT role, count(*) FROM users WHERE active = ?  GROUP BY role HAVING count(*) > ? ORDER BY role LIMIT ?
  #   OFFSET ? FOR UPDATE", 1, 5, 10, 20
  $sql->select('users', ['role', \'count(*)'], {active => 1}, {
    group_by => ['role'],
    having   => \['count(*) > ?', 5],
    order_by => 'role',
    limit    => 10,
    offset   => 20,
    for      => 'update'
  });

=head2 insert

  my ($stmt, @bind) = $sql->insert($table, \%values);
  my ($stmt, @bind) = $sql->insert($table, \@values);
  my ($stmt, @bind) = $sql->insert($table, [\%values, \%values]);
  my ($stmt, @bind) = $sql->insert($table, \%values, \%options);

Generate an C<INSERT> statement for a hash of column names and values, an array of values for all columns in the
order of the table, or an array of hashes for many rows at once.

Whatever a value is, a string, a number, C<undef>, an object, an array or a hash, it is a bind value and never SQL. So
data that comes from somewhere else, like decoded JSON, can be inserted as it is. There are three exceptions:
references to literal SQL (C<\'now()'> and C<\['lower(?)', $name]>), C<{-json =E<gt> $value}> for L<Mojo::Pg>, which
becomes C<{json =E<gt> $value}>, and C<{-value =E<gt> $value}>, which becomes C<$value>.

  # "INSERT INTO users (email, name) VALUES (?, ?), (?, DEFAULT)", 'sri@example.com', 'sri', 'jan@example.com'
  $sql->insert('users', [{name => 'sri', email => 'sri@example.com'}, {email => 'jan@example.com'}]);

These options are available:

  # "INSERT INTO users (name) VALUES (?)  ON CONFLICT DO NOTHING RETURNING id, created", 'sri'
  $sql->insert('users', {name => 'sri'}, {on_conflict => undef, returning => ['id', 'created']});

=head2 update

  my ($stmt, @bind) = $sql->update($table, \%values);
  my ($stmt, @bind) = $sql->update($table, \%values, $where);
  my ($stmt, @bind) = $sql->update($table, \%values, $where, \%options);

Generate an C<UPDATE> statement. Values are what they are for L</"insert">, and the only option is C<returning>.

  # "UPDATE users SET logins = logins + 1, seen = now() WHERE id = ? RETURNING logins", 23
  $sql->update('users', {logins => \'logins + 1', seen => \'now()'}, {id => 23}, {returning => 'logins'});

=head2 delete

  my ($stmt, @bind) = $sql->delete($table);
  my ($stmt, @bind) = $sql->delete($table, $where);
  my ($stmt, @bind) = $sql->delete($table, $where, \%options);

Generate a C<DELETE> statement. The only option is C<returning>.

  # "DELETE FROM users WHERE active = ? RETURNING *", 0
  $sql->delete('users', {active => 0}, {returning => '*'});

=head2 where

  my ($stmt, @bind) = $sql->where($where);
  my ($stmt, @bind) = $sql->where($where, $order);

Generate only a C<WHERE> clause and what can follow it, to add it to a statement of your own. Starts with a space and
is an empty string if there are no conditions.

  # " WHERE ( ( active = ? AND age > ? ) ) ORDER BY name", 1, 18
  $sql->where({active => 1, age => {'>' => 18}}, 'name');

=head2 values

  my @bind = $sql->values(\%values);

The bind values L</"insert"> and L</"update"> would return for a hash, without the statement.

=head1 DIFFERENCES

Where L<SQL::Abstract::XS> accepts something, it generates what L<SQL::Abstract::Pg> generates. But it accepts less,
and a few things it gets right that the original gets wrong.

Not supported at all:

=over 2

=item * The options C<convert>, C<injection_guard>, C<special_ops>, C<unary_ops> and everything else that is not
listed in L</"OPTIONS">. An unknown option is an error, and so is an unknown option for a statement.

=item * Methods other than those listed in L</"METHODS">, statements made of clauses (C<select({from =E<gt> ...})>),
expanders, renderers, clauses and plugins.

=item * The names of the tree nodes L<SQL::Abstract> uses internally as operators: C<-op>, C<-bind>, C<-literal>,
C<-row>, C<-list>, C<-values>, C<-keyword> and the names of statements (C<-select>, C<-insert>, C<-update>,
C<-delete>). A function with one of these names can still be called with C<-func>.

=item * Function names that end with a digit as operators. L<SQL::Abstract> turns C<-md5> into C<MD(?)>. Use
C<-func =E<gt> ['md5', ...]>.

=item * C<undef> in the lists of C<-in> and C<-not_in>, which the original turns into a comparison with C<NULL>.

=back

An error here, quietly something else in the original:

=over 2

=item * Conditions that are a plain string or number, C<undef> or empty expressions as operands (C<{-not =E<gt>
undef}>), columns without conditions (C<{name =E<gt> {}}>), a condition without a value at the end of an array, and
operators in places where they make no sense (C<{name =E<gt> {-asc =E<gt> 1}}>).

=item * Names that are empty, have empty parts (C<users..id>), contain C<NUL> bytes, or are only punctuation
(C<{'*' =E<gt> 1}>).

=item * Operators that are empty, longer than 64 characters or contain anything but printable ASCII characters.

=item * Empty literal SQL, empty lists of fields or tables, empty C<group_by>, C<having> and C<returning>, and
L</"insert"> and L</"update"> without values.

=item * Fields that are a reference to literal SQL or a hash. Use C<[\'count(*)']>.

=item * Tables that are not a name or literal SQL, arrays of tables for L</"insert">, L</"update"> and L</"delete">,
joins after a table that is literal SQL unless both columns come with their table, and join types that do not look
like C<-left>.

=item * Expressions with empty parts for C<-between>, and column names that start with a dash in L</"insert">.

=item * C<order_by> hashes with more than one key or keys other than C<-asc> and C<-desc>, C<undef> in a list to
order by, and arrays nested more than two levels deep.

=item * References where a number is expected (C<limit>, C<offset>), and where a string is expected.

=item * Tied arrays and hashes, tied values inside of data structures, references to code and globs, data
structures nested more than 100 levels deep or with more than 16 million expressions, and statements with more than
65535 bind values. See L</"SECURITY">.

=back

Different on purpose:

=over 2

=item * Values in L</"insert"> and L</"update"> are always bind values, there is no C<hashref_expressions> option and
L</"array_datatypes"> cannot be turned off. This is what L<SQL::Abstract> does by default since version 2.000004.

=item * C<{-json =E<gt> $value}> as a value in L</"insert"> and L</"update"> becomes C<{json =E<gt> $value}>, as it
did with older versions of L<SQL::Abstract>. With version 2.000004 L<SQL::Abstract::Pg> 1.01 does not get to see it,
and the hash is passed on as it is.

=item * An empty string for C<returning> in L</"update"> and L</"delete"> is no C<RETURNING> clause. The original
generates C<RETURNING ""> for it with an empty L</"name_sep">.

=item * Bind values of literal SQL in C<returning>, and in C<order_by> if it is in an options hash, are returned. The
original loses them.

=item * Hash keys that start with a character that is not ASCII are column names. The original takes some of them for
operators, depending on how Perl has stored the string.

=item * Only ASCII whitespace counts when names without L</"quote_char"> are checked for a line that starts with
C<GO>. The original also takes other whitespace there, depending on how Perl has stored the string.

=item * Arguments are never modified, and no warnings are ever emitted.

=item * Exceptions are plain strings that end with the place of the call, and most have different text.

=back

=head1 ERRORS

All methods throw an exception, a plain string, as soon as they find something they cannot generate SQL for. Names
from the input are cut off after 60 bytes and control characters in them are replaced, so a message is always one
line.

  # Column "name" has an empty hash for a condition at example.pl line 23.
  my $stmt = eval { $sql->select('users', '*', {name => {}}) };

There are no warnings, and nothing is generated for half of the input: a statement is either what you asked for or an
exception.

=head1 SECURITY

Values always become placeholders, never part of the statement. In L</"insert"> and L</"update"> that includes
arrays and hashes, so no data can turn into SQL there. What ends up in the statement is:

=over 2

=item * Literal SQL, which is everything passed as a reference to a string (C<\'now()'>), and all fields passed as
one string (C<'id, name'>). It is used as it is. Never put anything in it that you have not written yourself.

=item * Names of tables and columns. With L</"quote_char"> they are quoted, and quote characters in them escaped.
Without it they are checked like operators.

=item * Operators and function names. They are refused if they contain a semicolon, a line that starts with C<GO>,
anything that is not printable ASCII, or are longer than 64 characters. This is the protection L<SQL::Abstract> has,
and it does not make it safe to use input from a user as an operator, or as the key of a hash. Passing a whole hash
from a request to L</"select"> lets its author choose the operators.

=back

Statements generated with tainted names, literal SQL or options are tainted. Bind values are returned as they are.

The generator itself is built to take whatever it is given:

=over 2

=item * No Perl code runs while a statement is generated. Tied arguments are fetched once, before anything else.
Inside of data structures tied values, tied arrays and tied hashes are an error. Objects are bind values and never
asked for a string, a number or anything else, so overloading cannot interfere.

=item * Data structures can be nested 100 levels deep, which circular structures exceed. Both are an error and not a
stack overflow.

=item * A statement can have 65535 bind values and be one gigabyte long, which is what PostgreSQL takes. Data that
uses the same array or hash in many places can ask for more than any amount of memory holds, and is an error too.
So is data that takes more than 16 million expressions to walk, even if no SQL comes of it.

=item * An exception leaves nothing behind, no memory and no state.

=item * Strings with and without the UTF-8 flag can be mixed, and bytes stay bytes.

=item * Objects have no state that changes, and can be shared between threads.

=back

All of this is tested, some of it with random statements. See F<docs/Design.md> in the distribution.

Please report security issues privately through
L<GitHub|https://github.com/mojolicious/sql-abstract-xs/security/advisories/new>, and do not use the public issue
tracker. Reports need to be written in your own words and include a reproducer, see
L<SECURITY.md|https://github.com/mojolicious/sql-abstract-xs/blob/main/SECURITY.md> for details.

=head1 PERFORMANCE

Measured with Perl 5.42, L<SQL::Abstract> 2.000004 and PostgreSQL 19 on an Apple M4 Max, with F<xt/bench.pl> and
F<xt/bench-pg.pl> from the repository. Times are microseconds for one statement, generated from arguments that already
exist.

                      SQL::Abstract::XS  SQL::Abstract::Pg  faster
  Select by key                    0.18               51.3    287x
  Select typical                   0.56              134.2    241x
  Select with join                 0.41               98.8    240x
  Select with or                   0.43              103.1    241x
  Insert                           0.37               87.6    239x
  Insert upsert                    0.45              120.9    267x
  Update                           0.30               91.3    304x
  Delete                           0.18               43.7    246x

Returning a finished statement and its values from a plain Perl sub takes 0.14 microseconds on average, so there is
not much left to gain. Against a database on the same machine, one query for one row with L<Mojo::Pg>:

                      SQL::Abstract::Pg  SQL::Abstract::XS  SQL written by hand
  Select by key                 95.1 us            36.0 us              35.8 us
  Update by key                131.6 us            37.7 us              36.1 us

=head1 ACKNOWLEDGEMENTS

Everything that makes this module useful comes from L<SQL::Abstract>: the idea of writing queries as Perl data
structures, the notation for them, and more than twenty years of deciding what every combination should mean. It was
written by Nathan Wiger and maintained for many years by Matt S Trout, with the help of the many people named in its
documentation. This module only generates the same statements faster. It was written by following their code method
by method, and it is tested against their module and their test suite.

Thank you!

In memory of Matt S Trout.

=head1 SEE ALSO

L<SQL::Abstract::XS::Tutorial>, L<SQL::Abstract>, L<SQL::Abstract::Pg>, L<Mojo::Pg>, L<Mojo::SQLite>,
L<https://github.com/mojolicious/sql-abstract-xs>.

=head1 AUTHOR

Sebastian Riedel

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026, Sebastian Riedel.

This program is free software, you can redistribute it and/or modify it under the same terms as Perl itself.

It follows the code of L<SQL::Abstract>, which is copyright (C) 2001-2026 by Nathan Wiger and the SQL::Abstract
contributors, and available under the same terms.

=cut
