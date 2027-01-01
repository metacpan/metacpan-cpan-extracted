package DBIx::QuickORM::Handle;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/carp croak/;
use POSIX();
use Scalar::Util qw/blessed refaddr/;
use Storable qw/freeze thaw/;

use DBIx::QuickORM::AggregateRow();
use DBIx::QuickORM::Iterator();
use DBIx::QuickORM::Source::Join();
use DBIx::QuickORM::Value qw/sql binary raw/;
use DBIx::QuickORM::RowState();
use DBIx::QuickORM::WhereBuilder::Simple();
use DBIx::QuickORM::Util qw/rethrow_at user_call is_sql/;

use Object::HashBase qw{
    <orm
    <source
    <state
    +where
    +order_by
    +limit
    +offset
    +fields
    +row_class
    +canonical
    +iterator
    +group_by
    +having
    <mode
    +columns
    +no_cache
    +where_builders
    +temp_table
    +temp_view
    +one_iter
    +only_iter
    +arrays_as
    +pk_values
    +ignore_cache
    +replica
    +read_back
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Handle - Build a query, then read, update, or delete its rows.

=head1 DESCRIPTION

A handle is a query on a table, an SQL query, or tables joined together. Each
modifier, such as C<where()> or C<order_by()>, returns a new handle, so a handle
can be refined and reused freely. Reading methods run the query and return
its rows. Writing methods update or delete the rows it matches.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $h = $orm->handle('users')
        ->where({name => {-like => 'A%'}})
        ->order_by('name')
        ->limit(10);

    my $n   = $h->count;
    my @all = $h->all;

    while (my $user = $h->next) {
        my $name = $user->field('name');
    }

    my $user = $orm->handle('users')->find($id);
    $orm->handle('posts')->where({views => 0})->delete;

B<NOTES:>

=over 4

=item 1.

A modifier never changes the handle it is called on, and croaks if called in void context.

=item 2.

The query runs when you first read from the handle, not when you build it. See L</Reading> for which reads run it again.

=item 3.

By default, C<where()>, C<order_by()>, and C<having()> use the syntax of L<SQL::Abstract>. All three also take an C<sql()> marker. A string is SQL in C<where()> and C<having()>, and a field name in C<order_by()>. The C<where_builders> and C<sql_builder> options of L<DBIx::QuickORM> can change what they take.

=item 4.

Rows of a table with a primary key go through the row cache, unless the handle comes from C<no_cache()> or C<bare()>.

=back

=head1 ATTRIBUTES AND METHODS

=head2 Attributes

=over 4

=item $orm = $h->orm

Returns the L<DBIx::QuickORM> instance the handle runs its queries through.

=item $source = $h->source

Returns the source of the handle's query, an object that does L<DBIx::QuickORM::Role::Source>, such as a table, an SQL query, or a join.

=item $state = $h->state

Returns C<single> or C<multi> for a handle from C<follow_fk()>, or undef for any other handle. C<single> means that at most one row can match. C<multi> means that several rows can match, so C<only()> croaks.

B<NOTES:>

=over 4

=item 1.

C<where()>, C<and()>, C<or()>, and the join methods return a handle without a state.

=back

=item $mode = $h->mode

Returns the mode of the handle as a string, C<async>, C<aside>, or C<forked>, or undef for an ordinary handle.

=back

=cut

=pod

=head2 Building a query

A modifier returns a new handle with that setting replaced and no rows
fetched. Without a value, C<where()>, C<order_by()>, C<limit()>, C<offset()>,
C<fields()>, C<group_by()>, C<having()>, C<row_class()>, and
C<where_builders()> return the current setting instead.

    my $users  = $orm->handle('users');
    my $recent = $users->order_by({-desc => 'created'})->limit(5);    # $users is unchanged
    my $limit  = $recent->limit;                                      # 5

=over 4

=item $h2 = $h->where($where)

=item $where = $h->where

Sets the condition that rows must meet. It replaces any condition already on the handle.

B<Arguments:>

=over 4

=item 1.

$where - Required: A hashref or arrayref of conditions, an C<sql()> marker, or a string of SQL.

=back

With a hashref, rows must meet every condition in it. With an arrayref, rows
must meet at least one condition in it. Both use the syntax of
L<SQL::Abstract>:

    my $users = $orm->handle('users');
    my $posts = $orm->handle('posts');

    my $alice  = $users->where({name => 'Alice'});                       # "name" = ?
    my $silent = $users->where({email => undef});                        # "email" IS NULL
    my $mailed = $users->where({email => {'!=' => undef}});              # "email" IS NOT NULL
    my $like   = $users->where({name => {-like => 'A%'}});               # "name" LIKE ?
    my $range  = $posts->where({views => {'>=' => 10, '<' => 100}});     # both conditions
    my $listed = $users->where({id => [1, 2, 3]});                       # "id" IN ( ?, ?, ? )
    my $others = $users->where({id => {-not_in => [1, 2]}});             # "id" NOT IN ( ?, ? )
    my $either = $users->where([{name => 'Alice'}, {name => 'Bob'}]);    # "name" = ? OR "name" = ?

    # ( "id" = ? OR "email" IS NULL ) AND "name" = ?
    my $mixed = $users->where({
        name => 'Alice',
        -or  => [{id => 1}, {email => undef}],
    });

An arrayref of values under a field is an C<IN> list (see C<arrays_as_in()>).
An empty list matches no rows, and with C<-not_in> it matches every row.

A condition that holds nothing, such as C<{}>, C<[]>, or C<< {-or => []} >>,
matches every row.

To write the SQL yourself, use a string or an C<sql()> marker:

    use DBIx::QuickORM::Value qw/sql/;

    my $null  = $users->where('email IS NULL');                   # a string, used as written
    my $lower = $users->where(sql('lower(name) = ?', 'alice'));   # with a bind

    my @old = $users->where({created => {'<' => sql("now() - interval '30 days'")}})->all;

A handle as a value is a subquery, with its own binds:

    my $posters = $orm->handle('posts')->fields(['user_id'])->where({views => {'>' => 100}});

    my @popular = $users->where({id => $posters})->all;               # "id" IN ( SELECT "user_id" FROM "posts" WHERE ... )
    my @quiet   = $users->where({id => {-not_in => $posters}})->all;  # NOT IN

    $orm->handle('posts')->where({user_id => $users->fields(['id'])->where({name => 'Spam'})})->delete;

B<WARNING:> Hash keys in a C<where()> are written into the SQL as field names
and operators. Never pass a hash built from untrusted input, such as decoded
JSON or request parameters. For example, C<< {name => {'= name OR 1=1 OR name =' => 'x'}} >>
matches every row. Check such input at the boundary, and build the C<where()>
from the values you accept. L<SQL::Abstract> refuses only operator names that
hold C<;> or start with C<GO>.

B<NOTES:>

=over 4

=item 1.

A string is used as written. Never put untrusted input in it: pass values as binds with C<sql('... ?', $value)>. Text interpolated into the SQL can add more statements on PostgreSQL and SQL Server, and on MySQL and MariaDB if your connection turns multi-statements on. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

=item 2.

C<where()> also replaces the condition set by C<follow_fk()>. Use C<and()> to narrow a handle instead.

=item 3.

On a handle of your own SQL, that SQL becomes a subquery. MariaDB ignores an C<ORDER BY> in it unless it also has a C<LIMIT>, so call C<order_by()> on the handle. The SQL must not end in a semicolon.

=item 4.

A subquery selects only the fields you gave to C<fields()> on the subquery handle. The primary key is not added. The ORM does not check the subquery. The database reports an error if the subquery returns the wrong number of fields or rows.

=item 5.

Directly under a field, a subquery is an C<IN>. Under C<-in> or C<-not_in> it takes that operator, and under any other operator, such as C<'='>, it is put in parentheses.

=item 6.

Objects with a C<qorm_deflate()> method deflate themselves, here and in C<sql()> binds (L<DBIx::QuickORM::Manual::Values/"OBJECTS THAT DEFLATE THEMSELVES">).

=item 7.

SQL from C<sql()> gets no parentheses inside an C<-and> list. If it holds an C<OR>, write the parentheses in the SQL, or combine the conditions with C<and()>, which adds them.

=item 8.

For SQL with binds, use C<sql($sql, @binds)>. The form C<\[$sql, @binds]>, which C<handle()> on the ORM takes, dies here unless each bind is a C<< [$field => $value] >> pair.

=item 9.

On SQLite, cast a number that your own SQL compares with an expression: C<< sql('length(name) < CAST(? AS INTEGER)', 5) >>. Without the cast the condition can match every row, and C<delete()> then removes them all (L<DBIx::QuickORM::Manual::Dialects/"Numbers on SQLite">).

=item 10.

If a list starts with the text C<-and> or C<-or> and other values follow, that text is an operator that joins them, as in L<SQL::Abstract>. For a list from outside your program, write C<< {name => {-in => \@names}} >>, which looks for every text in the list.

=back

=back

=cut

sub where { shift->_modify(where => WHERE(), @_) }

=pod

=over 4

=item $h2 = $h->and($where)

=item $h2 = $h->or($where)

Returns a new handle that combines the current condition with a new condition.
With C<and()> rows must meet both, and with C<or()> rows must meet either.

B<Arguments:>

=over 4

=item 1.

$where - Required: A hashref or arrayref of conditions, an C<sql()> marker, or a string of SQL.

=back

    my $alice   = $orm->handle('users')->where({name => 'Alice'});
    my $emailed = $alice->and({email => {'!=' => undef}});    # both conditions
    my $either  = $alice->or({name => 'Bob'});                # either condition

When either condition is a string of SQL, the string is put in parentheses, so an C<OR> inside it stays grouped:

    # (name = 'Amy' OR name = 'Bob') AND email IS NOT NULL
    my $amy_or_bob = $orm->handle('users')
        ->where(q{name = 'Amy' OR name = 'Bob'})
        ->and({email => {'!=' => undef}});

B<NOTES:>

=over 4

=item 1.

Both croak if the handle has no condition, or an empty one. Use C<where()> there.

=back

=back

=cut

# Perl keywords, but fine as method names: they are only ever called as $h->and(...) and $h->or(...).
sub and { shift->_combine_where(and => @_) }
sub or  { shift->_combine_where(or  => @_) }

=pod

=over 4

=item $h2 = $h->order_by($order)

=item $order = $h->order_by

Sets the order of the rows.

B<Arguments:>

=over 4

=item 1.

$order - Required: A field name, an C<sql()> marker or C<\$sql> for an SQL expression, or an order in the syntax of the SQL builder (L<SQL::Abstract> by default).

=back

    use DBIx::QuickORM::Value qw/sql/;

    my @by_name = $orm->handle('users')->order_by('name')->all;
    my @newest  = $orm->handle('users')->order_by([{-desc => 'created'}, 'name'])->all;
    my @no_case = $orm->handle('users')->order_by(sql('LOWER(name)'))->all;

=back

=cut

sub order_by { shift->_modify(order_by => ORDER_BY(), @_) }

=pod

=over 4

=item $h2 = $h->limit($n)

=item $h2 = $h->offset($n)

=item $n = $h->limit

=item $n = $h->offset

C<limit()> sets the most rows to return, and C<offset()> sets how many rows to skip before them.

B<Arguments:>

=over 4

=item 1.

$n - Required: A count.

=back

    my @page_3 = $orm->handle('users')
        ->order_by('name')
        ->limit(20)
        ->offset(40)
        ->all;

To walk a large table, read it in parts by its key:

    my $last = 0;
    while (my @part = $orm->handle('posts')->where({id => {'>' => $last}})->order_by('id')->limit(1000)->all) {
        # ... use the rows in @part
        $last = $part[-1]->field('id');
    }

=back

=cut

sub limit  { shift->_modify(limit  => LIMIT(),  @_) }
sub offset { shift->_modify(offset => OFFSET(), @_) }

=pod

=over 4

=item $h2 = $h->fields(\@fields)

=item $h2 = $h->fields(\%computed)

=item $spec = $h->fields

C<\@fields> selects only those fields of the table. C<\%computed> selects
computed fields instead, and the rows are computed rows
(L<DBIx::QuickORM::AggregateRow>).

B<Arguments:>

=over 4

=item 1.

\@fields - Required: Field names. The primary key is always added.

=item 2.

\%computed - Required: Names of computed fields, each mapped to one of these specs:

=over 4

=item * 'field' - The field itself (C<alias.field> on a join), with its type and foreign keys.

=item * sql(...) or \'SQL' - An SQL expression, with no type and no foreign key.

=item * [$func, 'field'] - C<FUNC(field)>, or C<FUNC(*)> when given C<'*'>. C<min>, C<max>, and the functions in the C<like_aggregates> option of L<DBIx::QuickORM> keep the field's type and foreign keys. Other functions keep neither.

=item * {sql => sql(...), %keys} - An C<sql()> marker. The keys below set its type, declared type, and foreign keys.

=item * {agg => [$func, 'field'], %keys} - An aggregate, with the same keys.

=back

=back

=over 4

=item * like => 'field' - Optional, in a spec hashref: Take that field's type, declared type, and foreign keys.

=item * type => $type - Optional, in a spec hashref: The type to inflate with, given as a short name such as C<'JSON'> or as C<'+Full::Class'>.

=item * db_type => $db_type - Optional, in a spec hashref: Sets the declared database type. The type to inflate with is not changed.

=item * fk => $fk - Optional, in a spec hashref: A foreign key, given as a table name, C<[$table, $field]>, or C<< {$table => $field} >>.

=back

    my @users = $orm->handle('users')->fields(['name'])->all;    # name, plus the primary key
    my $email = $users[0]->field('email');                       # a field not fetched loads on first read

Computed fields:

    use DBIx::QuickORM::Value qw/sql/;

    my @per_user = $orm->handle('posts')
        ->group_by('user_id')
        ->order_by('user_id')
        ->fields({
            user_id => 'user_id',                    # with its type and foreign key
            posts   => [count => '*'],               # COUNT(*)
            titles  => sql('COUNT(DISTINCT title)'),
            views   => [sum => 'views'],
            latest  => {                             # MAX(id), followed to that post
                agg => [max => 'id'],
                fk  => 'posts',
            },
        })
        ->all;

    my $count  = $per_user[0]->field('posts');
    my $user   = $per_user[0]->follow_fk('users')->only;
    my $latest = $per_user[0]->follow_fk('posts')->only;

Setting the type and foreign keys:

    use DBIx::QuickORM::Value qw/sql/;

    my $stats = $orm->handle('users')
        ->fields({
            users  => \'COUNT(*)',
            newest => {
                sql     => sql('CAST(MAX(created) AS date)'),
                like    => 'created',                          # inflates to a DateTime
                db_type => 'date',
            },
            first  => {
                sql => sql('MIN(id)'),
                fk  => ['users', 'id'],
            },
            names  => {
                sql  => sql('json_agg(name ORDER BY name)'),
                type => 'JSON',                                # an arrayref
            },
        })
        ->only;

    my $day   = $stats->field('newest')->datetime_ref->ymd;
    my $names = $stats->field('names');                    # ['Alice', 'Bob', ...]
    my $first = $stats->follow_fk('users')->only;          # the first user's row

B<NOTES:>

=over 4

=item 1.

Without C<fields()>, a table handle selects the table's default fields, and a query handle selects every field of the query.

=item 2.

If no rows match, C<COUNT> returns 0, and other aggregates return NULL, so their fields are undef. With C<group_by()>, no matching rows means no groups, so no rows are returned.

=item 3.

Computed rows belong to no table. They have no primary key and never enter the row cache.

=item 4.

A grouped or computed handle returns L<DBIx::QuickORM::AggregateRow> objects unless C<row_class()>, C<data_only()>, or C<bare()> are set on the handle. If the table's row class is undef, it returns row data.

=item 5.

Croaks if given an unknown key, an unknown field, a function name that is not a word, or an C<fk> that names a table or field the ORM does not know.

=back

For more details see L<DBIx::QuickORM::Manual::Aggregates>.

=back

=cut

sub fields { shift->_modify(fields => FIELDS(), @_) }

=pod

=over 4

=item $h2 = $h->group_by(@fields)

=item $h2 = $h->having($condition)

=item \@fields = $h->group_by

=item $condition = $h->having

Groups the rows by the fields, and keeps the groups that meet the condition.
The rows are computed rows.

B<Arguments:>

=over 4

=item 1.

@fields - Required: Field names, as a list.

=item 2.

$condition - Required: A hashref or arrayref in the syntax of the SQL builder (L<SQL::Abstract> by default), an C<sql()> marker, or a string of SQL. It may name grouped and computed fields.

=back

    use DBIx::QuickORM::Value qw/sql/;

    # one row per user with more than two posts, holding user_id
    my @busy = $orm->handle('posts')
        ->group_by('user_id')
        ->having(sql('COUNT(*) > 2'))
        ->all;

    my @read = $orm->handle('posts')
        ->group_by('user_id')
        ->fields({
            user_id     => 'user_id',
            total_views => [sum => 'views'],
        })
        ->having({total_views => {'>' => 100}})
        ->all;

B<NOTES:>

=over 4

=item 1.

Without computed fields the handle selects the grouped fields.

=item 2.

On SQLite, a number that you bind does not compare correctly with SQL that you write yourself, in the condition or in C<fields()>. The condition then matches every group or no group. Write the number into the SQL, as in the first example, or cast it (L<DBIx::QuickORM::Manual::Dialects/"Numbers on SQLite">). An aggregate such as C<< [sum => 'views'] >> needs no cast.

=back

For more details see L<DBIx::QuickORM::Manual::Aggregates>.

=back

=cut

sub group_by {
    my $self = shift;
    return $self->{+GROUP_BY} unless @_;
    croak "group_by() takes field names" if grep { !defined($_) || ref($_) || !length($_) } @_;
    return $self->_modify(group_by => GROUP_BY(), [@_]);
}
sub having { shift->_modify(having => HAVING(), @_) }

=pod

=head2 Row objects, hashrefs, and the row cache

By default, reads return row objects, and the rows go into the row cache
(L<DBIx::QuickORM::Manual::Caching>). These methods change that:

    my $users = $orm->handle('users');

    my $data  = $users->data_only;       # hashrefs, copied from the row cache
    my $apart = $users->no_cache;        # row objects that stay out of the row cache
    my $bare  = $users->bare;            # hashrefs that stay out of the row cache
    my $fresh = $users->ignore_cache;    # find() reads the database, even for a row in the row cache

To read many rows that you will not write, use C<bare()>, the fastest of these
(L<DBIx::QuickORM::Manual::Optimizations/READING MANY ROWS>). If another process
may have changed a row that you look up by primary key, use C<ignore_cache()>.

B<NOTES:>

=over 4

=item 1.

By default, the copies from C<data_only()>, and the rows from C<no_cache()> and C<bare()>, are not canonical, so updating or deleting such a row croaks. Use C<cas_update()>, or pass C<< enforce_canon => 0 >> to the write (L<DBIx::QuickORM::Manual::Caching/ENFORCE_CANON>).

=item 2.

C<find()>, C<find_many()>, and C<refresh_row()> look in the row cache first on every handle except one from C<ignore_cache()>. To skip the row cache for one call, pass C<< cache => 0 >>. A row that they read on the main connection is added to the row cache, even on a handle from C<no_cache()> or C<bare()>.

=item 3.

C<cache()> undoes C<no_cache()> and C<bare()>, but a handle from C<bare()> keeps returning hashrefs. C<read_cache()> undoes C<ignore_cache()>.

=back

=over 4

=item $h2 = $h->row_class($class)

=item $h2 = $h->row_class(undef)

=item $class = $h->row_class

Sets the class this handle builds rows with. With undef, reads return plain hashrefs instead of row objects. Each hashref is a shallow copy, so you may change it.

B<Arguments:>

=over 4

=item 1.

$class - Required: A row class name, or undef for row data. The class is loaded if needed.

=back

    package My::User;
    use parent 'DBIx::QuickORM::Row';

    sub greeting { 'Hello, ' . $_[0]->field('name') }

    package main;

    my $user  = $orm->handle('users')->row_class('My::User')->find($id);
    my $hello = $user->greeting;

    my $data = $orm->handle('users')->row_class(undef)->find($id);    # a hashref

B<NOTES:>

=over 4

=item 1.

Croaks if the class cannot be loaded.

=item 2.

On a join handle only undef works. Croaks if given a class.

=back

For more details see L<DBIx::QuickORM::Manual::RowClasses>.

=back

=cut

sub row_class {
    my $self = shift;
    my ($class) = @_;
    if (@_ == 1 && defined($class) && !ref($class)) {
        local $@;    # a caller may still be reading $@ from an earlier failure
        eval { $self->{+ORM}->load_row_class($class); 1 } or rethrow_at([caller], 'row_class()', $@);
    }
    return $self->_modify(row_class => ROW_CLASS(), @_);
}

=pod

=over 4

=item $h2 = $h->data_only

=item $h2 = $h->data_only(canonical => 1)

Returns a handle whose rows are plain hashrefs. Each hashref is a shallow copy
of the row cache's hash, so you may change it.

B<Arguments:>

=over 4

=item * canonical => $bool - Optional: Return the row cache's own hashes instead of copies.

=back

    my @data = $orm->handle('users')->data_only->all;
    my $name = $data[0]->{name};
    $data[0]->{name} = 'Changed';    # changes nothing the ORM holds

C<update_row()> and C<delete_row()> accept the row cache's own hash:

    my $canon = $orm->handle('users')->data_only(canonical => 1)->find($id);
    $orm->update_row(users => $canon, {email => 'alice@example.org'});

B<NOTES:>

=over 4

=item 1.

Never change a hashref from C<< canonical => 1 >>.

=item 2.

If a value is a reference, such as a PostgreSQL array, the copy and the row cache share it. Never change its contents.

=item 3.

A copy does not keep the row in the row cache. Hold a row object or the canonical hash for that.

=item 4.

The row cache holds no rows of a table without a primary key, and no rows at all with the C<Scoped> or C<Unchecked> lookup table. The hashrefs are then not copies, so other reads on the same handle return the same hashrefs, and C<canonical> changes nothing.

=back

=back

=cut

sub data_only {
    my $self = shift;
    croak "data_only() takes only 'canonical => \$bool'" if @_ && !(@_ == 2 && $_[0] eq 'canonical');
    my %opts = @_;
    return $self->_modify(data_only => ROW_CLASS(), undef)->_modify(data_only => CANONICAL(), $opts{canonical} ? 1 : undef);
}

=pod

=over 4

=item $h2 = $h->read_back($mode)

=item $mode = $h->read_back

With an argument, returns a handle whose writes use this C<read_back> mode, in
place of the mode of the table or the ORM. Without an argument, returns the
handle's mode, or undef if the handle does not set a mode.

B<Arguments:>

=over 4

=item 1.

$mode - Required: C<'off'>, C<'compat'>, C<'strict'>, C<'txn'> or C<'full'>. A false value is C<'off'>. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $posts = $orm->handle('posts')->read_back('txn');
    my $post  = $posts->insert({user_id => $id, title => 'Draft'});    # read back with a SELECT

B<NOTES:>

=over 4

=item 1.

If you pass C<read_back> to a write, that mode is used instead of the handle's.

=item 2.

The mode applies only to writes that you call on the handle. If you later write through a returned row, such as with C<< $post->update >>, the mode of the table or the ORM is used.

=back

=back

=cut

sub read_back {
    my $self = shift;
    return $self->_modify(read_back => READ_BACK(), @_) unless @_ == 1;
    my ($mode, $bad) = DBIx::QuickORM::Connection->_read_back_mode($_[0]);
    croak $bad if $bad;
    return $self->_modify(read_back => READ_BACK(), $mode);
}

=pod

=over 4

=item $h2 = $h->no_cache

Returns a handle whose reads do not add rows to the row cache. The rows are not
canonical, and row objects that you already fetched stay as they are.

    my $fresh = $orm->handle('users')->no_cache;
    my @seen  = $fresh->all;                        # as fetched, not canonical
    my $user  = $fresh->where({id => $id})->one;    # the same for one row

C<find()>, C<find_many()>, and C<refresh_row()> still use the row cache. They
look there first, and they add a row that they read from the database. A row
object that you already fetched can then become stale.

For more details see L<DBIx::QuickORM::Manual::Caching>.

=back

=cut

sub no_cache { shift->_modify(no_cache => NO_CACHE(), 1, @_) }

=pod

=over 4

=item $h2 = $h->cache

Undoes C<no_cache()>, so reads go through the row cache again.

    my @canon = $fresh->cache->all;    # canonical rows

=back

=cut

sub cache { shift->_modify(cache => NO_CACHE(), 0, @_) }

=pod

=over 4

=item $h2 = $h->bare

Returns a handle whose rows are plain hashrefs, and whose reads skip the row
cache.

    my @bare = $orm->handle('users')->bare->all;
    $bare[0]->{name} = 'Changed';    # changes nothing the ORM holds

B<NOTES:>

=over 4

=item 1.

Other reads on the same handle return the same hashrefs.

=item 2.

To get row objects back, call C<row_class($class)>.

=back

=back

=cut

sub bare { shift->_modify(bare => NO_CACHE(), 1, @_)->_modify(bare => ROW_CLASS(), undef) }

=pod

=over 4

=item $h2 = $h->ignore_cache

Returns a handle whose lookups by primary key skip the row cache and read the
database. Use it when another process may have changed a row since your
process read it.

    my $users = $orm->handle('users')->ignore_cache;
    my $user  = $users->find($id);    # always queries the database

It applies to C<find()>, C<find_many()>, and C<refresh_row()>, and to C<one()>
and C<only()> on a handle from C<follow_fk()>. Rows read this way are still
added to the row cache.

B<NOTES:>

=over 4

=item 1.

A C<cache> option passed to the call is used instead of the handle's setting. With C<< db => 0 >>, C<find()> and C<find_many()> read only the row cache, on this handle too. They croak if one call passes both C<< cache => 0 >> and C<< db => 0 >>.

=item 2.

C<find_or_insert()> always reads the database.

=back

=item $h2 = $h->read_cache

Undoes C<ignore_cache()>, so lookups by primary key check the row cache again.

    my $cached = $users->read_cache->find($id);    # no query if the row is in the row cache

=back

=cut

sub ignore_cache { shift->_modify(ignore_cache => IGNORE_CACHE(), 1, @_) }

sub read_cache { shift->_modify(read_cache => IGNORE_CACHE(), undef, @_) }

=pod

=head2 Reading from a replica

=over 4

=item $h2 = $h->replica

=item $h2 = $h->replica($name)

=item $h2 = $h->replica($strategy, @names)

Returns a handle whose reads run on a read replica. See C<pool> in
L<DBIx::QuickORM> for setting replicas up.

    my $users = $orm->handle('users');

    my @all  = $users->replica->all;                         # replica_assignment chooses the replica
    my $n    = $users->replica('reports')->count;            # this replica, or croak
    my @some = $users->replica(rr => 'reports', 'audit')->all;    # round robin over these replicas

The C<first> strategy uses the first replica in the list that is up. C<any>
uses a random replica that is up, and C<rr> takes the next replica in turn on
each query. With no list, a
strategy covers every replica node in C<pool> order. A replica is chosen for
each query.

A replica may lag behind the primary. Rows read from one are not canonical, and they
are not added to the row cache. The only protection against lag is to call
C<refresh()> on a row, or to use C<cas_update()>, before you write it.

B<NOTES:>

=over 4

=item 1.

If every replica in a strategy's list is down, or the ORM has no replica nodes, the query runs on the main connection. If you name one replica and it is down, the query croaks. See L<DBIx::QuickORM::Manual::Replicas/WHEN A REPLICA IS DOWN>.

=item 2.

Methods that write, C<find_many()>, C<refresh_row()>, C<find_or_insert()>, C<temp_table()>, and C<temp_view()> croak on a replica handle. A replica handle cannot read a temporary table or view, so C<replica()> or C<join()> croaks there.

=item 3.

C<find()> takes only the C<cache> and C<db> options. It can return a copy of a row from the row cache, which is not canonical.

=item 4.

Inside a transaction, a replica normally does not see the transaction's own writes. See L<DBIx::QuickORM::Manual::Replicas/REPLICAS LAG> for the exceptions.

=item 5.

Croaks if a name is not a replica node in C<pool>.

=back

=item $h2 = $h->no_replica

Undoes C<replica()>, so reads run on the main connection and use the row cache again, unless C<no_cache()> was called on the handle.

    my $user = $users->replica->no_replica->find($id);    # canonical

=back

=cut

sub replica {
    my $self  = shift;
    my $choice;
    eval { $choice = $self->{+ORM}->_replica_choice(@_); 1 } or rethrow_at([caller], 'replica()', $@);
    if (my $temp = $self->{+SOURCE}->_temporary) {
        croak "replica() cannot read the temporary table or view '$temp', which exists only on the main connection";
    }
    my $clone = $self->_modify(replica => REPLICA(), $choice);
    delete $clone->{+NO_CACHE} if defined($clone->{+NO_CACHE}) && !$clone->{+NO_CACHE};
    croak "replica() returns a new handle and leaves this one unchanged, so calling it in void context does nothing" unless defined wantarray;
    return $clone;
}

sub no_replica { shift->_modify(no_replica => REPLICA(), undef, @_) }

=pod

=head2 Settings for conditions

=over 4

=item $h2 = $h->where_builders(\@builders)

=item \@builders = $h->where_builders

Sets the where builders this handle uses for its C<where()> condition, in
place of the ORM's C<where_builders> option.

B<Arguments:>

=over 4

=item 1.

\@builders - Required: Where builder class names or objects. Each must compose L<DBIx::QuickORM::Role::WhereBuilder>. A class is loaded if needed.

=back

    my $h = $orm->handle('users')
        ->where_builders(['DBIx::QuickORM::WhereBuilder::SQLAbstract'])
        ->where({name => 'Bob'});

B<NOTES:>

=over 4

=item 1.

With no arguments it returns the handle's own list, or undef if the handle uses the ORM's list.

=back

=back

=cut

sub where_builders {
    my $self = shift;
    my @args = @_ == 1 ? ($self->{+ORM}->_where_builders('where_builders()', $_[0])) : @_;
    return $self->_modify(where_builders => WHERE_BUILDERS(), @args);
}

=pod

=over 4

=item $h2 = $h->arrays_as_in

=item $h2 = $h->arrays_as_or

Set how an arrayref of values under a field in C<where()> is written. With
C<arrays_as_in()> it is an C<IN> list, and with C<arrays_as_or()> it is
equalities joined by C<OR>. The default comes from the C<arrays_as> option of
C<new()> in L<DBIx::QuickORM>. The default for that option is C<in>.

    my $ids = $orm->handle('users')->where({id => [1, 2, 3]});    # "id" IN ( ?, ?, ? )
    my $ors = $ids->arrays_as_or;                                 # ( "id" = ? OR "id" = ? OR "id" = ? )
    my $ins = $ors->arrays_as_in;                                 # IN again

B<NOTES:>

=over 4

=item 1.

When both are called, the last call takes effect.

=item 2.

Both lists match the same rows. A long C<OR> chain can be slow to plan, and SQLite refuses one past its expression depth limit.

=item 3.

C<IN> is used only for two or more plain values under a field. Other arrays stay C<OR> chains, such as those holding hashrefs or value markers.

=back

=back

=cut

sub arrays_as_in { shift->_modify(arrays_as_in => ARRAYS_AS(), 'in', @_) }

sub arrays_as_or { shift->_modify(arrays_as_or => ARRAYS_AS(), 'or', @_) }

=pod

=head2 Joins

=over 4

=item $h2 = $h->join($table, %opts)

=item $h2 = $h->left_join($table, %opts)

=item $h2 = $h->inner_join($table, %opts)

Joins another table to a table or join handle. C<join()> and C<inner_join()>
are inner joins. The rows are L<DBIx::QuickORM::JoinRow> objects.

Each table in a join is a component with a name of its own. The name is the
table name, unless you pass C<as>. In C<where()>, C<order_by()>, C<fields()>,
C<group_by()>, and C<having()>, write a field as C<component.field>, such as
C<author.name>.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table to join.

=back

=over 4

=item * as => $name - Optional: The name of the new component. The default is the table name.

=item * from => $name - Optional: The component that the link starts at. The default is the first table.

=item * link => \%link - Optional: The foreign key to join on, as a hashref of the form C<< {from_field => field} >>.

=item * via => \%via - Optional: Fields to join on when no foreign key links them, as a hashref of the form C<< {from_field => field} >>.

=back

    my @rows = $orm->handle('posts')
        ->join('users', as => 'author')
        ->where({
            'author.name' => 'Alice',
            'posts.views' => {'>' => 10},
        })
        ->order_by('posts.id')
        ->all;

    for my $row (@rows) {
        my $post   = $row->row('posts');
        my $author = $row->row('author');
        my $title  = $row->data->{'posts.title'};
    }

A left join keeps rows that match nothing:

    my @users = $orm->handle('users')
        ->left_join('posts')
        ->order_by('users.name')
        ->all;

    my @quiet = grep { !$_->row('posts') } @users;    # users without posts

The C<via> option joins on fields that have no foreign key:

    my @same = $orm->handle('users')
        ->inner_join(
            'users',
            as  => 'twin',
            via => {name => 'name'},
        )
        ->where('users.id <> twin.id')
        ->data_only
        ->all;

    my $twin = $same[0]->{'twin.name'};    # row data, keyed component.field

C<from> joins to a table already joined:

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # posts, their author, and whoever referred the author
    my @chain = $orm->handle('posts')
        ->join('users', as => 'author')
        ->left_join(
            'users',
            as   => 'referrer',
            from => 'author',
            link => {referred_by => 'id'},
        )
        ->all;

    my $referrer = $chain[0]->row('referrer');    # undef when nobody referred the author

B<NOTES:>

=over 4

=item 1.

Without C<link> or C<via> there must be exactly one foreign key between the two tables.

=item 2.

The write methods, such as C<update()> and C<delete()>, croak on a join handle. Write to the row of each table instead, from C<< $row->row($name) >>.

=item 3.

Croaks if given an unknown option, or an C<as> name that another component already uses.

=back

For more details see L<DBIx::QuickORM::Manual::Joins>.

=back

=cut

sub join       { shift->_join([caller], join       => @_) }
sub inner_join { shift->_join([caller], inner_join => @_) }
sub left_join  { shift->_join([caller], left_join  => @_) }

=pod

=head2 Reading

The first call of C<next()>, C<all()>, C<first()>, or C<last()> runs the query
and fetches every row into memory. The handle keeps the rows, and later reads
and every C<iter()> use them until you call C<clear()>. C<one()> and C<only()>
fetch at most one or two rows, so C<all()> after them runs the query again.

=over 4

=item $row = $h->first

=item $row = $h->last

Returns the first or last row, or undef when there are no rows.

    my $h = $orm->handle('users')->order_by('name');

    my $first = $h->first;    # runs the query
    my $last  = $h->last;     # same rows, no second query

B<NOTES:>

=over 4

=item 1.

B<C<first()> and C<last()> fetch every row of the query.> To fetch a single row, use C<one()>.

=back

=back

=cut

sub first { $_[0]->_croak_on_args('first') if @_ > 1; $_[0]->_iter->first }
sub last  { $_[0]->_croak_on_args('last')  if @_ > 1; $_[0]->_iter->last }

=pod

=over 4

=item @rows = $h->all

Returns every row.

    my @all = $orm->handle('users')->all;

=back

=cut

sub all { $_[0]->_croak_on_args('all') if @_ > 1; $_[0]->_iter->all }

=pod

=over 4

=item $row = $h->one

=item $row = $h->only

C<one()> returns a row of the query. C<only()> returns the row, and croaks if
the query returns more than one. Both return undef when there are no rows.

    my $newest = $orm->handle('posts')->order_by({-desc => 'id'})->one;
    my $bob    = $orm->handle('users')->where({email => 'bob@example.com'})->only;

B<NOTES:>

=over 4

=item 1.

C<one()> sends the query with C<LIMIT 1>, and C<only()> with C<LIMIT 2>. A smaller C<limit()> on the handle is used instead, and C<offset()> is kept. With C<limit(0)>, both return undef and send no query.

=item 2.

If the handle already has every row, such as after C<all()>, they use those rows and send no query. Otherwise each method keeps its own result until you call C<clear()>, and a later C<first()> or C<all()> sends the query again.

=item 3.

Without C<order_by()>, the database picks which row C<one()> returns. On a handle of your own SQL, leave the order out of the SQL and call C<order_by()> on the handle. C<one()> and C<only()> run that SQL as a subquery, and MariaDB ignores an C<ORDER BY> there unless it also has a C<LIMIT>.

=item 4.

If a C<follow_fk()> handle can match several rows, C<only()> croaks even when one row matches. Use C<one()>, or narrow the handle with C<and()> first.

=item 5.

On a C<follow_fk()> handle, both can return a row from the row cache without a query. See L<DBIx::QuickORM::Manual::Caching/READS>.

=back

=back

=cut

sub one  { $_[0]->_croak_on_args('one')  if @_ > 1; $_[0]->_read('first', ONE_ITER(),  1) }
sub only { $_[0]->_croak_on_args('only') if @_ > 1; $_[0]->_read('only',  ONLY_ITER(), 2) }

=pod

=over 4

=item $row = $h->next

=item $h->reset

C<next()> returns the row at the handle's own position and moves the position
on. It returns undef when there are no more rows. C<reset()> moves the position
back to the first row.

    my $h = $orm->handle('users')->order_by('name');

    my @names;
    while (my $user = $h->next) {
        push @names => $user->field('name');
    }

    $h->reset;
    my $again = $h->next;    # the first row again

=back

=cut

# next() runs once per row, so it calls _iter() only until the handle has its iterator.
sub next  { $_[0]->_croak_on_args('next')      if @_ > 1; ($_[0]->{+ITERATOR} // $_[0]->_iter)->next }
sub reset { croak "reset() takes no arguments" if @_ > 1; $_[0]->_iter->reset }

=pod

=over 4

=item $bool = $h->ready

Returns true when the rows have arrived. A background handle checks without waiting.

    my $h = $orm->handle('posts')->async;
    do_something_else() until $h->ready;
    my @posts = $h->all;

B<NOTES:>

=over 4

=item 1.

For an ordinary handle, it runs the query and always returns true.

=back

=back

=cut

sub ready { $_[0]->_croak_on_args('ready') if @_ > 1; $_[0]->_iter->ready }

=pod

=over 4

=item $it = $h->iter

Returns a new L<DBIx::QuickORM::Iterator> over the handle's rows, with a
position of its own.

    my $h = $orm->handle('posts')->order_by('id');

    my @pairs;
    my $outer = $h->iter;
    while (my $left = $outer->next) {
        my $inner = $h->iter;    # the same rows, no second query
        while (my $right = $inner->next) {
            push @pairs => [$left->field('id'), $right->field('id')];
        }
    }

=back

=cut

sub iter {
    my $self = shift;
    $self->_croak_on_args('iter') if @_;
    return DBIx::QuickORM::Iterator->_from_query($self->_iter->query, $self->{+STATE});
}

=pod

=over 4

=item $h->clear

Discards the rows kept by the handle, including rows kept by C<one()> and C<only()>, so the next read fetches them again.

    my $h      = $orm->handle('users');
    my @before = $h->all;

    $orm->insert(users => {name => 'New'});
    $h->clear;
    my @after = $h->all;    # includes New

B<NOTES:>

=over 4

=item 1.

Iterators already returned keep the old rows.

=item 2.

C<clear()> does not touch the row cache. To clear the row cache, call C<clear_cache()> on the ORM.

=back

=back

=cut

sub clear { delete @{$_[0]}{+ITERATOR, +ONE_ITER, +ONLY_ITER}; return }

=pod

=over 4

=item $n = $h->count

Returns how many rows match the condition, counted by the database.

    my $n = $orm->handle('users')->where({email => undef})->count;

B<NOTES:>

=over 4

=item 1.

C<count()> ignores the order, limit, and offset, and fetches no rows.

=item 2.

The count runs at once, whatever the handle's mode. It runs on the main connection, or on a replica connection for a handle from C<replica()>.

=item 3.

Croaks if the handle has C<group_by()> or C<having()>. Count the rows of each group with C<< fields({n => [count => '*']}) >>.

=back

=back

=cut

sub count {
    my $self = shift;
    $self->_croak_on_args('count') if @_;

    my @set = grep { defined $self->{$_} } GROUP_BY(), HAVING();
    croak "count() cannot count groups (the handle has a " . CORE::join(', ' => @set) . "). To count the rows of each group, use fields({n => [count => '*']}). To count the groups, count the rows that all() returns" if @set;

    my ($orm, $source) = @{$self}{+ORM, +SOURCE};
    my $rows;
    local $@;    # a caller may still be reading $@ from an earlier failure
    my $ok = eval {
        my ($conn) = $self->{+REPLICA} ? $self->_pick_replica : ($orm->connection);
        my $same   = $self->_same_sql_where;
        my @query  = ($source, $same ? $self->_kept_sql(count => $conn) : $self->_query_sql(count => $conn));
        $rows = $same ? $conn->_select_reused(@query) : $conn->select(@query);
        1;
    };
    $self->_rethrow($@) unless $ok;
    return (values %{$rows->[0]})[0];
}

=pod

=head2 Updating and deleting the rows a handle matches

These methods need a handle on one table. They croak on a query or join handle,
and on a handle with an order, limit, offset, C<group_by()>, or C<having()>.

The ORM cannot tell which rows such a write changed, so it removes every row of
the table from the row cache. The next C<find()> for each row reads the
database.

Afterward, C<update()> and C<delete()> croak on row objects that you already
fetched from the table. Call C<refresh()> on the row first, or use
C<cas_update()>. This applies with the default lookup table and while
C<enforce_canon> is on, which it is by default.

=over 4

=item $count = $h->update(\%changes)

Updates every row the handle matches, in one statement. Returns the number of
rows updated, as the database reports it.

B<Arguments:>

=over 4

=item 1.

\%changes - Required: Field names and their new values, in Perl form.

=back

    my $changed = $orm->handle('posts')->where({user_id => $id})->update({views => 0});

B<NOTES:>

=over 4

=item 1.

Without a condition it updates every row of the table.

=item 2.

Croaks if given a field that the table does not have.

=back

=back

=cut

sub update {
    my $self = shift;
    my ($changes) = @_;

    croak "update() takes one hashref of changes" unless @_ == 1 && ref($changes) eq 'HASH';

    my $table = $self->_bulk_table('update');
    my ($orm, $source) = @{$self}{+ORM, +SOURCE};

    my $count;
    local $@;
    my $ok = eval {
        my $conn = $orm->connection;
        $count = $conn->bulk_write($source, $orm->sql_builder->update($source, $conn->dialect, $conn->deflate($table, $changes), $self->_where_request));
        1;
    };
    $self->_rethrow($@) unless $ok;
    return $count;
}

=pod

=over 4

=item $count = $h->delete

=item $count = $h->delete(mark_deleted => 1)

Deletes every row the handle matches. Returns how many rows were deleted.

B<Arguments:>

=over 4

=item * mark_deleted => $bool - Optional: Tells row objects you already fetched that their row was deleted, so C<< $row->was_deleted >> returns true. Only the default C<Identity> lookup table does this.

=back

    my $deleted = $orm->handle('posts')->where({views => 0})->delete;

With C<mark_deleted>, row objects you already fetched know that their row was deleted:

    my $held = $orm->find(posts => $post_id);
    $orm->handle('posts')->where({views => 0})->delete(mark_deleted => 1);
    my $gone = $held->was_deleted;    # true if that post had no views

B<NOTES:>

=over 4

=item 1.

Without a condition it deletes every row of the table.

=item 2.

C<mark_deleted> needs a primary key. It reads the key of every deleted row, so a huge delete uses a lot of memory.

=item 3.

On MySQL, Oracle, and Exasol, and on SQL Server tables with triggers, C<mark_deleted> selects the keys before it deletes the rows. Both statements run in one transaction, which the ORM opens if none is open. L<DBIx::QuickORM::Manual::Dialects/RETURNING> lists the locks.

=back

=back

=cut

sub delete {
    my $self = shift;
    croak "delete() takes only 'mark_deleted => \$bool'" unless !@_ || (@_ == 2 && $_[0] eq 'mark_deleted');
    my %params = @_;

    my $table = $self->_bulk_table('delete');
    my ($orm, $source) = @{$self}{+ORM, +SOURCE};

    my $count;
    local $@;
    my $ok = eval {
        my $conn = $orm->connection;
        my $t    = $params{mark_deleted} ? $conn->_table($table) : undef;
        croak "delete(mark_deleted => 1) needs a primary key, and the table '$table' has none" if $t && !@{$t->{pk} // []};

        my ($builder, $dialect) = ($orm->sql_builder, $conn->dialect);
        my @where = $self->_where_request;
        my ($sql, $binds) = $builder->delete($source, $dialect, @where);

        my @mark = $t ? (mark_deleted => 1) : ();
        push @mark => (keys => [$builder->select($source, $dialect, fields => $t->{pk}, @where)]) if $t && !$dialect->supports_returning_delete($t);
        $count = $conn->bulk_write($source, $sql, $binds, @mark);
        1;
    };
    $self->_rethrow($@) unless $ok;
    return $count;
}

=pod

=head2 Finding and writing single rows

These methods find, insert, change, or delete the rows that you name in the
call, not the rows that the handle matches. They use the table, the row class,
and the C<read_back> mode of the handle:

    my $users = $orm->handle('users')->row_class('My::User');

    my $user = $users->find($id);
    my $new  = $users->insert({name => 'Hal'});

They croak on a query or join handle, and on a handle with a condition, order,
limit, offset, C<group_by()>, or C<having()>.

=over 4

=item $row = $h->insert(\%fields)

=item $row = $h->insert(\%fields, %opts)

Inserts a row into the handle's table and returns it as an object of the
handle's row class.

B<Arguments:>

=over 4

=item 1.

\%fields - Required: The new row's fields.

=item 2.

%opts - Optional: Any option of C<insert()> on the ORM. The C<read_back> option controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $post = $orm->handle('posts')->insert({user_id => $id, title => 'Draft'});

=back

=cut

sub insert { shift->_primitive(insert => @_) }

=pod

=over 4

=item \@rows = $h->insert_many(\@rows)

=item \@rows = $h->insert_many(\@rows, %opts)

Inserts several rows into the handle's table and returns them as objects of
the handle's row class.

B<Arguments:>

=over 4

=item 1.

\@rows - Required: An arrayref with one hashref of fields per row.

=item 2.

%opts - Optional: Any option of C<insert_many()> on the ORM.

=back

    my $count = $orm->handle('posts')->insert_many(
        [
            {user_id => $id, title => 'Post 1'},
            {user_id => $id, title => 'Post 2'},
        ],
        count => 1,
    );    # 2

For more details see L<DBIx::QuickORM::Manual::BulkInsert>.

=back

=cut

sub insert_many { shift->_primitive(insert_many => @_) }

=pod

=over 4

=item $row = $h->upsert(\%fields)

=item $row = $h->upsert(\%fields, %opts)

Writes a row of the handle's table by a unique key. If no row has the C<by>
values, it inserts the row. Otherwise it updates the stored row. Returns the
stored row as an object of the handle's row class.

B<Arguments:>

=over 4

=item 1.

\%fields - Required: The values to insert, including every C<by> field.

=item 2.

%opts - Optional: Any option of C<upsert()> on the ORM, such as C<by> and C<update>.

=back

    my $users = $orm->handle('users');
    my $ann   = $users->upsert({email => 'ann@example.com', name => 'Ann'}, by => ['email']);

=back

=cut

sub upsert { shift->_primitive(upsert => @_) }

=pod

=over 4

=item $rows = $h->upsert_many(\@rows)

=item $rows = $h->upsert_many(\@rows, %opts)

Writes many rows of the handle's table by a unique key. For each row, it
inserts the row if no stored row has the same C<by> values. Otherwise it
updates the stored row. Returns an arrayref of the stored rows, in input
order, as objects of the handle's row class.

B<Arguments:>

=over 4

=item 1.

\@rows - Required: The rows to write. Every row gives the same fields, including every C<by> field.

=item 2.

%opts - Optional: Any option of C<upsert_many()> on the ORM, such as C<by>, C<update> and C<count>.

=back

    my $users = $orm->handle('users')->upsert_many(
        [
            {email => 'ann@example.com', name => 'Ann D'},
            {email => 'di@example.com',  name => 'Di'},
        ],
        by => ['email'],
    );

=back

=cut

sub upsert_many { shift->_primitive(upsert_many => @_) }

=pod

=over 4

=item $row = $h->find($pk)

=item $row = $h->find($pk, %opts)

Returns the row of the handle's table with this primary key, or undef if no
row has that key. The row is built with the handle's row class. If the row is
in the row cache and has every field asked for, no query is sent. Pass
C<< cache => 0 >> to read the database.

B<Arguments:>

=over 4

=item 1.

$pk - Required: A single value, an arrayref of every key value, or a hashref of key fields (row data and row objects work).

=item 2.

%opts - Optional: Any option of C<find()> on the ORM. A handle from C<replica()> takes only C<cache> and C<db>.

=back

    my $users = $orm->handle('users');

    my $user = $users->find($id);              # a single value, for a single-field key
    $user = $users->find([$id]);               # an arrayref of the values
    $user = $users->find({id => $id});         # a hashref of the key fields

    my $data = $users->data_only->find($id);   # a hashref

B<NOTES:>

=over 4

=item 1.

An arrayref lists the values in the primary key's declared order.

=item 2.

Key values are deflated, so a C<DateTime> or a value marker works.

=item 3.

With a typed key, you can give the key in any form, such as a UUID in upper case.

=item 4.

Pass a text key exactly as the database stores it. Most databases tell upper and lower case apart. MySQL, MariaDB, and SQL Server do not by default, so C<find('abc')> can return the row stored as C<'ABC'>.

=item 5.

You may pass a row of another table or another ORM. Only its key values are used, and its values are never changed.

=item 6.

The handle's row class, C<data_only()>, and C<fields()> apply. Croaks if the handle has a C<where()>, C<order_by()>, C<limit()>, C<offset()>, C<group_by()>, C<having()>, or computed fields.

=back

For more details see L<DBIx::QuickORM::Manual::Keys>.

=back

=cut

sub find {
    my $self = shift;
    my ($pk, @args) = @_;
    my $table  = $self->_whole_table('find');
    my $fields = $self->{+FIELDS};
    croak "find() reads a table row, so the handle cannot have computed fields" if ref($fields) eq 'HASH';
    return $self->_replica_find($table, $pk, @args)                             if $self->{+REPLICA};
    # db => 0 can only mean read the cache, so on find() it overrides ignore_cache().
    my @ignore = $self->{+IGNORE_CACHE} && !(@args % 2) && do { my %o = @args; defined($o{db}) && !$o{db} }
        ? () : $self->_ignore_cache_arg(@args);
    return $self->{+ORM}->find($table, $pk, $self->_row_class_arg, ($fields ? (fields => $fields) : ()), @args, @ignore);
}

=pod

=over 4

=item \@rows = $h->find_many(\@keys)

=item \@rows = $h->find_many(\@keys, %opts)

Returns the rows of the handle's table with these primary keys, in as few
queries as possible. The arrayref has one slot per key, in the order given,
holding the row or undef if no row has that key. Use it to read the rows
for keys taken from other rows, such as the rows of another ORM.

B<Arguments:>

=over 4

=item 1.

\@keys - Required: The keys. Each key may be a single value, an arrayref of every key value, a hashref of key fields, row data, or a row object.

=back

=over 4

=item * cache => $bool - Optional: Pass 0 to read every row from the database, even when it is in the row cache. The default is 1, or 0 on a handle from C<ignore_cache()>.

=item * db => $bool - Optional: Pass 0 to return only rows in the row cache, with no query. The default is 1.

=item * fields => \@fields - Optional: The fields to read. The primary key is always read as well. If a row in the row cache has all of them, you get that whole row, with any other fields it has. The default is the handle's C<fields()>, or the table's default fields, even when a key is a row object that holds other fields.

=item * raw => $bool - Optional: When true, the keys are in database form already and are not deflated.

=back

=for highlighter language=perl

    my @posts = $orm->handle('posts')->all;
    my @ids   = map { $_->field('user_id') } @posts;
    my $users = $orm->handle('users')->find_many(\@ids);

    # $users->[$i] is the author of $posts[$i], or undef
    my $name = $users->[0]->field('name');

B<NOTES:>

=over 4

=item 1.

Rows already in the row cache come back without a query. The other keys are read in chunks, as many keys per query as the database allows.

=item 2.

If a key appears more than once, its row is read once, and each of its slots holds the same row object.

=item 3.

By default, MySQL, MariaDB, and SQL Server ignore case in text, and some of them also ignore trailing spaces. The key C<'abc'> can then find a row stored as C<'ABC'>. When that happens, C<find_many()> sends one more query for each key that did not exactly match a stored key. If you pass two forms of one key, such as C<'abc'> and C<'ABC'>, the form that does not match the stored key may get undef.

=item 4.

The rows follow the handle's row class, C<data_only()>, and C<fields()>. Croaks on a handle with computed fields, a background mode, or C<replica()>.

=item 5.

If you pass a row object of this ORM and the handle's table, and its row is gone, C<was_deleted()> on it then returns true. You may also pass rows of another table or another ORM. Only their key values are used, and their values are never changed.

=back

=back

=cut

sub find_many {
    my $self = shift;
    my $orm  = $self->{+ORM};
    my ($keys, @args) = @_;

    croak "find_many() takes an arrayref of keys" unless ref($keys) eq 'ARRAY';
    croak "Odd number of options to find_many()" if @args % 2;
    my %opts = @args;
    my $conn = $orm->connection;
    if (my $unknown = $conn->_unknown_params(find_many => \%opts)) { croak "Unknown argument(s) to find_many(): $unknown" }
    croak "find_many() needs 'cache' or 'db' to be true" unless ($opts{cache} // 1) || ($opts{db} // 1);

    my $table = $self->_whole_table('find_many');
    croak "find_many() cannot run on a replica handle. Call no_replica() on the handle first"                                         if $self->{+REPLICA};
    croak "find_many() returns its rows at once, so it cannot run on a handle with $self->{+MODE}(). Call sync() on the handle first" if $self->{+MODE};
    my $fields = $self->{+FIELDS};
    croak "find_many() reads table rows, so the handle cannot have computed fields" if ref($fields) eq 'HASH';
    $opts{fields} //= $fields                                                       if $fields;
    # db => 0 can only mean read the cache, so it overrides ignore_cache().
    $opts{cache} //= 0 if $self->{+IGNORE_CACHE} && ($opts{db} // 1);

    my $canon = $conn->_find_many($table, [map { ref($_) ? $orm->_key_source($table, $_) : $_ } @$keys], %opts);
    my $build = $orm->_row_builder($table, $self->_row_class_arg) or return $canon;
    my %built;
    return [map { defined($_) ? ($built{refaddr($_)} //= $build->($_)) : undef } @$canon];
}

=pod

=over 4

=item $row = $h->refresh_row($row_or_data)

=item $row = $h->refresh_row($row_or_data, %opts)

Returns the row of the handle's table with this primary key, or undef if no
row has that key. If the row is in the row cache and has every field asked for,
no query is sent. Pass C<< cache => 0 >> to read the database.

B<Arguments:>

=over 4

=item 1.

$row_or_data - Required: A row, its row data, or a primary key.

=item 2.

%opts - Optional: Any option of C<refresh_row()> on the ORM.

=back

    my $users = $orm->handle('users');
    my $user  = $users->refresh_row($users->find($id), cache => 0);    # read from the database

B<NOTES:>

=over 4

=item 1.

You may pass a row of another table or another ORM. Only its key values are used, and its values are never changed. The call then returns a different row object.

=back

=back

=cut

sub refresh_row {
    my $self = shift;
    $self->_primitive(refresh_row => @_, $self->_ignore_cache_arg(@_[1 .. $#_]));
}

=pod

=over 4

=item $row = $h->update_row($row_or_data, \%changes)

=item $row = $h->update_row($row_or_data, \%changes, %opts)

Updates one row of the handle's table and returns it.

B<Arguments:>

=over 4

=item 1.

$row_or_data - Required: A row, or its row data.

=item 2.

\%changes - Required: Field names and their new values.

=item 3.

%opts - Optional: Any option of C<update_row()> on the ORM. The C<read_back> option controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $posts = $orm->handle('posts');
    my $post  = $posts->insert({user_id => $id, title => 'Draft'});

    $posts->update_row($post, {title => 'Final'});

=back

=cut

sub update_row { shift->_primitive(update_row => @_) }

=pod

=over 4

=item $count = $h->delete_row($row_or_data)

=item $count = $h->delete_row($row_or_data, %opts)

Deletes one row of the handle's table. Returns how many rows were deleted.

B<Arguments:>

=over 4

=item 1.

$row_or_data - Required: A row, or its row data.

=item 2.

%opts - Optional: Any option of C<delete_row()> on the ORM.

=back

    $posts->delete_row($post);

=back

=cut

sub delete_row {
    my $self  = shift;
    my $orm   = $self->{+ORM};
    my $table = $self->_row_table('delete_row');
    return $orm->_delete_row([caller], $table, @_);
}

=pod

=over 4

=item $row = $h->find_or_insert(\%fields)

=item $row = $h->find_or_insert(\%fields, by => \@fields, %opts)

Creates the row in the handle's table if it does not exist, otherwise fetches
it.

B<Arguments:>

=over 4

=item 1.

\%fields - Required: The fields to find by, and to insert with.

=item 2.

%opts - Optional: Any option of C<find_or_insert()> on the ORM.

=back

=over 4

=item * by => \@fields - Optional: The fields to find the row by. The default is the primary key.

=back

    my $users = $orm->handle('users');

    my $gil = $users->find_or_insert(
        {
            name  => 'Gil',
            email => 'gil@example.com',
        },
        by => ['email'],
    );

    # found, so no insert and no name needed
    my $same = $users->find_or_insert({email => 'gil@example.com'}, by => ['email']);

=back

=cut

sub find_or_insert {
    my $self = shift;
    my ($fields, @args) = @_;
    return $self->{+ORM}->_find_or_insert([caller], $self->_row_table('find_or_insert'), $fields, $self->_row_class_arg, $self->_read_back_arg, @args);
}

=pod

=head2 Temporary tables

=over 4

=item $temp = $h->temp_table

=item $temp = $h->temp_table(name => $name, pk => \@fields)

=item $temp = $h->temp_view(%opts)

Returns a temporary table or view holding the handle's query, and keeps it on
this handle. The first call creates it. Later calls with no arguments return
the kept table or view.

B<Arguments:>

=over 4

=item * name => $name - Optional: The name of the table or view. A generated name is the default.

=item * pk => \@fields - Optional: The primary key of the table or view.

=item * rebuild => 1 - Optional: Create the kept table or view again, with the options that first created it.

=back

    my $h = $orm->handle('posts')->where({views => 0});

    my $t    = $h->temp_table(name => 'unread', pk => ['id']);
    my $kept = $h->temp_table;    # the same table, not a new one
    my @rows = $t->handle->all;

    my $v = $h->temp_view;    # a view of the same query, kept beside the table

Once the table is gone, C<rebuild> creates it again:

    $t->drop;
    my $live = $h->temp_table->is_live ? $h->temp_table : $h->temp_table(rebuild => 1);

B<NOTES:>

=over 4

=item 1.

With no arguments it returns the kept table or view, even after it is dropped.

=item 2.

Croaks if given C<name> or C<pk> while the kept table or view exists. Once it is dropped, passing C<name> or C<pk> creates a new table or view.

=item 3.

Croaks if given C<rebuild> while the kept table or view exists, on a handle that has kept no table or view, or together with C<name> or C<pk>.

=item 4.

A new handle returned by a modifier has no kept temporary table or view. C<clear()> does not discard the kept one.

=item 5.

C<temp_table()> currently works on PostgreSQL, MySQL, MariaDB, SQLite, and DuckDB. C<temp_view()> works on the same databases, except that MySQL and MariaDB have no temporary views. Other dialects may add support later.

=back

For more details see L<DBIx::QuickORM::Manual::TempTables>.

=back

=cut

sub temp_table {
    my $self = shift;
    return eval { $self->_temp(table => @_) } // $self->_rethrow($@);
}

sub temp_view {
    my $self = shift;
    return eval { $self->_temp(view => @_) } // $self->_rethrow($@);
}

=pod

=head2 Running in the background

=over 4

=item $h2 = $h->async

=item $h2 = $h->aside

=item $h2 = $h->forked

Returns a handle that runs its query in the background. C<iter()> and
C<ready()> return at once, and the reads wait for the rows. C<async()> runs the
query on the ORM's own connection, C<aside()> on a second connection, and
C<forked()> in a child process.

    my $it = $orm->handle('posts')->async->iter;    # the query starts, iter returns at once
    do_something_else() until $it->ready;
    my @posts = $it->all;

    my $aside  = $orm->handle('posts')->aside->iter;     # on a second connection
    my $forked = $orm->handle('posts')->forked->iter;    # in a child process
    $orm->insert(users => {name => 'Busy'});             # the ORM's own connection stays free
    my @all = ($aside->all, $forked->all);

B<NOTES:>

=over 4

=item 1.

An C<async()> query keeps the ORM's connection busy. Any other query on that connection croaks until C<ready()> returns true or you read a row.

=item 2.

C<async()> and C<aside()> currently work on PostgreSQL, MySQL, and MariaDB. Other dialects may add support later.

=item 3.

C<aside()> and C<forked()> open a second connection to the database. They croak on DuckDB, on an in-memory SQLite database, on an ORM given a C<dbh>, and on a temporary table or view.

=item 4.

C<aside()> and C<forked()> queries see only committed data. Inside a transaction, starting the query or reading its rows croaks, unless you call C<no_cache()>, C<bare()>, or C<replica()> on the handle first.

=item 5.

If the handle and all iterators of a background query are freed before the rows are read, the query is canceled. On PostgreSQL the cancel aborts an open transaction. MySQL and MariaDB wait for the rows and discard them.

=item 6.

If the forked child fails, reading the results throws C<The forked query failed: ...>.

=item 7.

If you fork while a PostgreSQL C<async> query is pending, the child may crash on exit (L<https://github.com/bucardo/dbdpg/issues/218>).

=back

For more details see L<DBIx::QuickORM::Manual::Background>.

=back

=cut

sub async  { $_[0]->_croak_on_args('async')  if @_ > 1; $_[0]->_run_mode('async') }
sub aside  { $_[0]->_croak_on_args('aside')  if @_ > 1; $_[0]->_run_mode('aside') }
sub forked { $_[0]->_croak_on_args('forked') if @_ > 1; $_[0]->_run_mode('forked') }

=pod

=over 4

=item $bool = $h->can_async

=item $bool = $h->can_aside

=item $bool = $h->can_forked

Returns true if the handle can run in that mode. The check covers the database,
the ORM, and temporary tables. It does not look for an open transaction, where
C<aside()> and C<forked()> can still croak.

    my $posts = $orm->handle('posts');
    my $h     = $posts->can_forked ? $posts->forked : $posts->sync;

    my $given = DBIx::QuickORM->new(dbh => $dbh);
    my $async = $given->handle('posts')->can_async;    # true: its own connection
    my $aside = $given->handle('posts')->can_aside;    # false: no second connection

B<NOTES:>

=over 4

=item 1.

If the check has to open the main connection, or the replica that you named, and that fails, it croaks with the connect error.

=back

=back

=cut

sub can_async  { $_[0]->_croak_on_args('can_async')  if @_ > 1; $_[0]->_cannot_run('async')  ? 0 : 1 }
sub can_aside  { $_[0]->_croak_on_args('can_aside')  if @_ > 1; $_[0]->_cannot_run('aside')  ? 0 : 1 }
sub can_forked { $_[0]->_croak_on_args('can_forked') if @_ > 1; $_[0]->_cannot_run('forked') ? 0 : 1 }

=pod

=over 4

=item $h2 = $h->maybe_async

=item $h2 = $h->maybe_aside

=item $h2 = $h->maybe_forked

Returns a handle in that mode where the mode can run. Otherwise it returns the handle with its mode unchanged.

    my @all = $orm->handle('posts')->maybe_forked->all;

B<NOTES:>

=over 4

=item 1.

These methods do not look for an open transaction. Inside a transaction, starting an C<aside()> or C<forked()> query or reading its rows still croaks, unless you call C<no_cache()>, C<bare()>, or C<replica()> on the handle first.

=item 2.

If the check has to open the main connection, or the replica that you named, and that fails, these methods croak with the connect error. They do not return the handle unchanged.

=back

=back

=cut

sub maybe_async  { $_[0]->_croak_on_args('maybe_async')  if @_ > 1; $_[0]->_run_mode('async',  1) }
sub maybe_aside  { $_[0]->_croak_on_args('maybe_aside')  if @_ > 1; $_[0]->_run_mode('aside',  1) }
sub maybe_forked { $_[0]->_croak_on_args('maybe_forked') if @_ > 1; $_[0]->_run_mode('forked', 1) }

=pod

=over 4

=item $h2 = $h->sync

Returns the same query with no background mode.

    my $aside = $orm->handle('posts')->aside;
    my $now   = $aside->sync;    # $now->mode is undef

    my $t = $orm->temp_table($aside->sync);    # a temporary table needs an ordinary handle

=back

=cut

sub sync { shift->_modify(sync => MODE(), undef, @_) }

# Without this check, all({id => 1}) would ignore the condition and return every row. If the handle has a condition,
# such as the link of a follow_fk() handle, the message names and(), since where() would replace that condition.
sub _croak_on_args {
    my $self     = shift;
    my ($method) = @_;
    my $add      = defined($self->{+WHERE}) ? 'and' : 'where';
    croak "$method() takes no arguments. Put a condition in $add(), such as \$h->$add({id => 1})->$method";
}

sub _iter {
    my $self = shift;
    return $self->{+ITERATOR} //= $self->_new_iter;
}

# Reads a row for one() or only(). When the handle's full result set is cached, it reads that. Otherwise it gets an
# iterator over at most $max rows and keeps it in the slot.
sub _read {
    my $self = shift;
    my ($method, $slot, $max) = @_;

    my $it = $self->{+ITERATOR} // ($self->{$slot} //= $self->_new_iter($max));
    return $it->$method;
}

sub _new_iter {
    my $self = shift;
    my ($max) = @_;

    local $@;    # a caller may still be reading $@ from an earlier failure
    my $query = eval { $self->_send($max) } // $self->_rethrow($@);
    return DBIx::QuickORM::Iterator->_from_query($query, $self->{+STATE});
}

# Passes on an error from building or sending the SQL, with the user's call added to it.
sub _rethrow {
    my $self = shift;
    my ($err) = @_;

    my $call = user_call() or die $err;
    (my $method = $call->[3]) =~ s/.*:://;
    rethrow_at($call, "$method()", $err);
}

# Sends the query. With $max, at most that many rows are read.
sub _send {
    my $self = shift;
    my ($max) = @_;

    my ($orm, $source, $mode, $replica, $key, $limit) = @{$self}{+ORM, +SOURCE, +MODE, +REPLICA, +PK_VALUES, +LIMIT};

    # _fk_handle() gives an empty key to a handle that follows a NULL.
    return {rows => []} if ($key && !%$key) || ($max && defined($limit) && $limit eq '0');

    # A follow_fk() handle by the full primary key reads the row from the row cache when it is there, and from the
    # database when it is not. _fk_handle() keeps the values only when they are in database form.
    if ($max && $key && !$self->{+IGNORE_CACHE}) {
        my $canon = $orm->connection->_row_by_pk($source->table, $key);
        return {rows => [$canon // ()], build => $orm->_row_builder($source->table, $self->_row_class_arg)};
    }

    my ($conn, $chosen) = $replica ? $self->_replica_connection : ($orm->connection);
    $max = undef if $max && defined($limit) && $limit < $max;    # the handle's own limit is lower
    my $same    = $self->_same_sql_where && !$self->_computed && !grep { defined $self->{$_} } LIMIT(), OFFSET();
    my @query   = ($source, $same ? $self->_kept_sql(select => $conn, $max) : $self->_query_sql(select => $conn, $max));
    my $results = $self->_results;

    unless ($mode) {
        my ($rows, $build) = $results->($same ? $conn->_select_reused(@query) : $conn->select(@query));
        return {rows => $rows, build => $build};
    }

    # An aside or forked query reads on another connection, so its rows lack the transaction's uncommitted writes. Inside
    # a transaction it may run only when the handle skips the row cache, so those rows never reach the cache. A replica
    # query follows this rule in every mode, and _replica_connection() has already checked whether it may start.
    my $guard = ($mode ne 'async' || $replica) && !($self->{+NO_CACHE} // $replica);
    croak "$mode() cannot start a query while a transaction is open. Call no_cache() on the handle first, or start the query before the transaction or after it ends"
        if $guard && !$replica && @{$conn->txns};

    my @like = $chosen ? (node => $chosen) : ();
    my $pending =
          $mode eq 'async' ? $conn->select(@query, async => 1)
        : $mode eq 'aside' ? $self->_aside($conn, \@like, @query)
        :                    $self->_forked($conn, \@like, @query);
    my $collect = $pending->{collect};
    my $blocked = $guard ? sub { @{$orm->connection->txns} ? "This $mode() query cannot be read while a transaction is open. Read it after the transaction ends, or start it from a handle with no_cache()" : undef } : undef;
    return {pending => {%$pending, collect => sub { $results->($collect->()) }, blocked => $blocked}};
}

# Called straight from the public method, so caller(1) is the user's call, and a refusal croaks there.
sub _primitive {
    my $self = shift;
    my ($method, $arg, @args) = @_;
    my @changes = $method eq 'update_row' ? (shift @args) : ();
    my $orm     = $self->{+ORM};
    my $frame   = [(caller(1))[0 .. 2]];
    my $table   = $self->_row_table($method);
    $arg = $orm->_key_source($table, $arg) if $method eq 'refresh_row';
    return $orm->_primitive([$frame, $method], $method, $table, $arg, @changes, $self->_row_class_arg, ($method eq 'refresh_row' ? () : $self->_read_back_arg), @args);
}

# The handle's read_back mode as an option of a write. An option given to the call comes after it, and wins.
sub _read_back_arg { exists($_[0]->{+READ_BACK}) ? (read_back => $_[0]->{+READ_BACK}) : () }

# These pass their own value to _modify(), and any argument of the user comes after it.
my %NO_ARGS = map { $_ => 1 } qw/arrays_as_in arrays_as_or bare cache ignore_cache no_cache no_replica read_cache sync/;

sub _modify {
    my $self = shift;
    my ($method, $key, @args) = @_;
    return $self->{$key} unless @args;
    if (@args > 1) {
        croak "$method() takes no arguments" if $NO_ARGS{$method};
        my $such = $key eq WHERE() || $key eq HAVING() ? ", such as {id => 1}" : $key eq FIELDS() || $key eq ORDER_BY() ? ", such as ['id', 'name']" : '';
        croak "$method() takes one argument$such";
    }

    my ($value) = @args;
    croak "fields() takes an arrayref of field names or a hashref of computed fields" if $key eq FIELDS()    && !$self->_fields_ok($value);
    croak "row_class() takes a class name or undef"                                   if $key eq ROW_CLASS() && ref($value);

    my %clone = (%$self, $key => $value);
    delete @clone{+ITERATOR, +ONE_ITER, +ONLY_ITER, +TEMP_TABLE, +TEMP_VIEW};
    delete $clone{+CANONICAL} if $key eq ROW_CLASS();
    delete $clone{+PK_VALUES} if $key ne ROW_CLASS() && $key ne CANONICAL() && $key ne IGNORE_CACHE() && $key ne READ_BACK();
    delete $clone{+STATE}     if $key eq WHERE()  || $key eq SOURCE();
    delete $clone{+COLUMNS}   if $key eq FIELDS() || $key eq SOURCE() || $key eq GROUP_BY();

    my $clone = bless(\%clone, ref($self));
    $clone->_columns if $key eq FIELDS() && ref($value) eq 'HASH';
    croak "$method() returns a new handle and leaves this one unchanged, so calling it in void context does nothing" unless defined wantarray;
    return $clone;
}

sub _combine_where {
    my $self = shift;
    my ($op, @args) = @_;
    croak "$op() takes one condition" unless @args == 1;

    my $old  = $self->{+WHERE};
    my $type = ref($old);
    croak "$op() needs a where to combine with, and this handle has none. Use where() instead"
        if !defined($old) || ($type eq 'HASH' && !%$old) || ($type eq 'ARRAY' && !@$old) || ($type eq '' && $old eq '');

    return $self->_modify($op, WHERE(), $self->{+ORM}->sql_builder->combine_where(op => $op, left => $old, right => $args[0]));
}

sub _join {
    my $self = shift;
    my ($frame, $method, $table, @args) = @_;
    my $type = $method eq 'left_join' ? 'left' : 'inner';

    croak "Odd number of options to $method()" if @args % 2;
    my %opts    = @args;
    my @unknown = sort grep { !m/^(?:as|from|link|via)\z/ } keys %opts;
    croak "Unknown argument(s) to $method(): " . CORE::join(', ' => @unknown) . ". It takes: as, from, link, via" if @unknown;
    croak "A join needs the table to join" unless defined($table) && length($table);

    my $orm    = $self->{+ORM};
    my $map    = $orm->db_map;
    my $source = $self->{+SOURCE};
    unless ($source->isa('DBIx::QuickORM::Source::Join')) {
        croak "Joins start from a table handle" unless $source->isa('DBIx::QuickORM::Source::Table');
        $source = DBIx::QuickORM::Source::Join->new(db_map => $map, components => [{as => $source->table, table => $source->table}]);
    }

    croak "A replica handle cannot join the temporary table or view '$table', which exists only on the main connection. Call no_replica() first"
        if $self->{+REPLICA} && ($map->table_ref($table) // {})->{temp};

    my $link = $orm->_link_for($frame, $map, $source->component_table($opts{from}), $table, {link => delete $opts{link}, via => delete $opts{via}, join => $source});
    return $self->_modify($method, SOURCE(), $source->extend($type, $table, %opts, link => $link, _db_map => $map));
}

sub _run_mode {
    my $self = shift;
    my ($mode, $maybe) = @_;

    my $reason = $self->_cannot_run($mode);
    croak $reason if $reason && !$maybe;
    return $self->_modify(($maybe ? "maybe_$mode" : $mode), MODE(), $reason ? $self->{+MODE} : $mode);
}

sub _cannot_run {
    my $self = shift;
    my ($mode) = @_;

    # Check the connection the query will run on. On a replica handle that is the first replica that is up, or the
    # main connection when every replica is down. The 'first' strategy replaces the handle's, so the check takes no
    # round-robin turn from the query.
    my $choice = $self->{+REPLICA};
    $choice = {%$choice, strategy => 'first'} if $choice && $choice->{list};
    my ($conn)  = $choice ? $self->_pick_replica($choice) : ($self->{+ORM}->connection);
    my $dialect = $conn->dialect;
    my $name    = $dialect->name;
    return "The $name dialect has no async queries, so $mode() cannot run"                                                                            if $mode ne 'forked' && !$dialect->supports_async;
    return "No second connection can reach this $name database, so $mode() cannot run"                                                                if $mode ne 'async'  && !$dialect->supports_second_connection($conn->dbh);
    return "This ORM was given a 'dbh', so it cannot open the second connection $mode() needs. Build the ORM with 'connect' or 'credentials' instead" if $mode ne 'async'  && !$self->{+ORM}->_can_connect;

    if ($mode ne 'async' && (my $temp = $self->{+SOURCE}->_temporary)) {
        return "The temporary table or view '$temp' exists only on this connection, so the second connection $mode() needs cannot read it";
    }
    return undef;
}

my %TEMP_ARGS = map { $_ => 1 } qw/name pk rebuild/;

sub _temp {
    my $self = shift;
    croak "temp_$_[0]() on a handle takes only name => value options" unless @_ % 2;
    my ($kind, %opts) = @_;
    my $method = "temp_$kind";
    $self->_croak_on_replica($method);
    my @bad = sort grep { !$TEMP_ARGS{$_} } keys %opts;
    croak "$method() got unknown option(s): " . CORE::join(', ' => @bad) . ". It takes: " . CORE::join(', ' => sort keys %TEMP_ARGS) if @bad;

    my $slot = $kind eq 'table' ? TEMP_TABLE() : TEMP_VIEW();
    my $kept = $self->{$slot};
    my $live = $kept && $kept->[0]->is_live;

    if (delete $opts{rebuild}) {
        croak "$method(rebuild => 1) takes no 'name' or 'pk': it builds the kept temporary $kind again as it was" if %opts;
        croak "$method(rebuild => 1): this handle has no temporary $kind to rebuild" unless $kept;
        croak "$method(rebuild => 1): the temporary $kind '" . $kept->[0]->name . "' still exists" if $live;
        %opts = %{$kept->[1]};
    }
    elsif (!%opts) {
        return $kept->[0] if $kept;
    }
    elsif ($live) {
        croak "$method(): this handle already keeps the temporary $kind '" . $kept->[0]->name . "', which still exists";
    }

    my $internal = "_$method";
    my $temp     = $self->{+ORM}->$internal(1, $self, %opts);
    $self->{$slot} = [$temp, {%opts}];
    return $temp;
}

sub _aside {
    my $self = shift;
    my ($conn, $like, @query) = @_;

    my $orm     = $self->{+ORM};
    my $aside   = $orm->_connect_like($conn, @$like);
    my $pending = $aside->select(@query, async => 1);
    my $close   = sub { $aside->dbh->disconnect };
    return {
        ready   => $pending->{ready},
        collect => sub {
            my $rows;
            my $ok  = eval { $rows = $pending->{collect}->(); 1 };
            my $err = $@;
            $close->();
            die $err unless $ok;
            return $rows;
        },
        cancel => sub {
            eval { $pending->{cancel}->(); 1 } or warn $@;
            $close->();
        },
    };
}

sub _forked {
    my $self = shift;
    my ($conn, $like, @query) = @_;

    my $orm = $self->{+ORM};

    require Atomic::Pipe;
    my ($reader, $writer) = Atomic::Pipe->pair;
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $out = eval {
            $reader->close;
            my $child = $orm->_connect_like($conn, @$like);
            my $rows  = $child->select(@query);
            $child->dbh->disconnect;
            +{rows => $rows};
        } || +{error => "$@"};
        eval { $writer->write_message(freeze($out)); $writer->close; 1 } or warn $@;
        POSIX::_exit(0);
    }
    $writer->close;

    my $msg;
    my $reap = sub { local $?; waitpid($pid, 0) };
    return {
        ready => sub {
            $reader->blocking(0);
            $msg //= $reader->read_message;
            my $ready = defined($msg) || $reader->eof;    # eof() reads too, so it must not block either
            $reader->blocking(1);
            return $ready;
        },
        collect => sub {
            $msg //= $reader->read_message;
            $reap->();
            die "The forked query ended without sending its result\n" unless defined $msg;
            my $out = thaw($msg);
            die "The forked query failed: $out->{error}" . ($out->{error} =~ m/\n\z/ ? '' : "\n") if defined $out->{error};
            return $out->{rows};
        },
        cancel => sub { kill('KILL', $pid); $reap->() },
    };
}

sub _results {
    my $self = shift;
    my ($orm, $source) = @{$self}{+ORM, +SOURCE};
    my @build  = $self->_row_class_arg;
    my $cached = !($self->{+NO_CACHE} // $self->{+REPLICA});
    return sub { $source->results($orm, $_[0], $cached, @build) }
        unless $self->_computed;

    # A subclass of AggregateRow needs the columns too, and may have an init() of its own.
    my $class = $self->{+ROW_CLASS};
    if (defined($class) && $class->isa('DBIx::QuickORM::AggregateRow')) {
        my $columns = $self->_columns;
        return sub { ($_[0], sub { $class->new(orm => $orm, source => $source, columns => $columns, row_data => $_[0]) }) };
    }
    return sub { ($_[0], $orm->_row_builder(undef, @build)) }
        if exists $self->{+ROW_CLASS};
    return sub { ($_[0], undef) }
        unless defined $orm->_row_class($source->table);

    # Blessed directly: init() only checks arguments, and those are known to be good here.
    my $columns = $self->_columns;
    return sub { ($_[0], sub { bless({orm => $orm, source => $source, columns => $columns, row_data => $_[0]}, 'DBIx::QuickORM::AggregateRow') }) };
}

sub _select_request {
    my $self   = shift;
    my $source = $self->{+SOURCE};

    my $given = $self->{+FIELDS};
    if ($self->_computed) {
        my $columns = $self->_columns;
        $given = {map { ($_ => $columns->{$_}->{expr}) } keys %$columns};
    }

    my %request = $self->_where_request;
    my $fields  = $source->select_fields($given);
    $request{+FIELDS} = $fields if defined $fields;
    for my $key (ORDER_BY(), LIMIT(), OFFSET(), GROUP_BY(), HAVING()) { $request{$key} = $self->{$key} if defined $self->{$key} }
    # HAVING is built by the same where builder, so it needs arrays_as even when there is no where().
    $request{arrays_as} //= $self->{+ARRAYS_AS} // $self->{+ORM}->arrays_as if defined $request{+HAVING};
    return %request;
}

sub _where_request {
    my $self  = shift;
    my $where = $self->{+WHERE};
    return () unless defined $where;
    return (where => $where, where_builders => $self->{+WHERE_BUILDERS} // $self->{+ORM}->where_builders, arrays_as => $self->{+ARRAYS_AS} // $self->{+ORM}->arrays_as);
}

# Returns the handle's SELECT, for the where() of another handle. The binds are deflated here, by the fields of this
# handle, and returned without a field name, so the outer query sends them as they are. When fields are listed, the
# primary key is not added to them, since only building rows needs it.
sub _subquery {
    my $self = shift;
    my ($orm, $source) = @{$self}{+ORM, +SOURCE};
    my $conn    = $orm->connection;
    my %request = $self->_select_request;
    $request{fields} = $self->{+FIELDS} if ref($self->{+FIELDS}) eq 'ARRAY';
    my ($sql, $binds) = $orm->sql_builder->select($source, $conn->dialect, %request);
    $sql .= "\n" if $source->isa('DBIx::QuickORM::Source::Query');    # the newline ends a trailing -- comment

    my $fields = $source->field_records;
    my @binds;
    for my $bind (@{$conn->_resolve_binds($source, $binds)}) {
        my ($name, $value) = @$bind;
        my $field = defined($name) ? $fields->{$name} : undef;
        $value = binary($value) if defined($value) && !ref($value) && $field && ($field->{affinity} // '') eq 'binary';
        push @binds => [undef, $value];
    }

    return ($sql, \@binds);
}

# True when no value of the where is written into the SQL text, so that one prepared statement serves every set of
# values. An undef value becomes IS NULL, so the text changes with which fields are undef, but never with their values.
# Raw strings, sql(), IN lists, and a query source's own SQL can hold values in their text, and each would add another
# statement to the cache. The handle's own limit and offset are written into the SQL, so _send() checks them.
sub _same_sql_where {
    my $self = shift;
    return 0 if $self->{+SOURCE}->isa('DBIx::QuickORM::Source::Query');
    my $where = $self->{+WHERE};
    return 1 unless defined $where;
    return DBIx::QuickORM::WhereBuilder::Simple->can_build_where($where);
}

# Returns the SQL of a select or count, and its binds. $limit is the number of rows that one() or only() needs.
sub _query_sql {
    my $self = shift;
    my ($kind, $conn, $limit) = @_;
    my %request = $kind eq 'count' ? $self->_where_request : $self->_select_request;
    $request{+LIMIT} = $limit if defined($limit) && $conn->dialect->supports_limit;
    return $self->{+ORM}->sql_builder->$kind($self->{+SOURCE}, $conn->dialect, %request);
}

# Returns the SQL of a select or count whose text holds no values, and its binds. With the default builders, the text
# for a table ordered by at most one field depends only on names and on $limit, so it is built once and kept on the
# connection.
sub _kept_sql {
    my $self = shift;
    my ($kind, $conn,   $limit) = @_;
    my ($orm,  $source, $where) = @{$self}{+ORM, +SOURCE, +WHERE};
    return $self->_query_sql(@_) unless ref($source) eq 'DBIx::QuickORM::Source::Table' && $orm->_default_builders && !$self->{+WHERE_BUILDERS};

    my ($fields, $order) = $kind eq 'count' ? () : @{$self}{+FIELDS, +ORDER_BY};
    my @names = sort keys %{$where // {}};
    my @order = ref($order) eq 'HASH' && keys(%$order) == 1 ? %$order : $order // ();
    my $known = $source->field_records;
    return $self->_query_sql(@_) if grep { !$known->{$_} } @names, @order ? $order[-1] // '' : ();

    my $shape = CORE::join("\0" => "handle $kind", $source->table, $limit // '', $fields ? (fields => @$fields) : (), CORE::join("\x01" => '', @order), map { defined($where->{$_}) ? $_ : "\x01$_" } @names);
    my $sql   = $conn->_statement($shape, sub { ($self->_query_sql($kind, $conn, $limit))[0] });
    return ($sql, [map { [$_ => $where->{$_}] } grep { defined $where->{$_} } @names]);
}

sub _computed {
    my $self = shift;
    return 1 if ref($self->{+FIELDS}) eq 'HASH';
    return defined($self->{+GROUP_BY}) || defined($self->{+HAVING}) ? 1 : 0;
}

sub _fields_ok {
    my $self = shift;
    my ($value) = @_;
    return !grep { !$self->_is_name($_) } @$value if ref($value) eq 'ARRAY';
    return ref($value) eq 'HASH' && %$value ? 1 : 0;
}

sub _columns {
    my $self = shift;
    return $self->{+COLUMNS} if $self->{+COLUMNS};

    my $given = $self->{+FIELDS};
    if (ref($given) ne 'HASH') {
        my $names = $given // $self->{+GROUP_BY} // [];
        croak "A handle with having() needs group_by() or fields to select" unless @$names;
        $given = {map { $_ => $_ } @$names};
    }

    my %like  = map { (lc($_) => 1) } qw/min max/, @{$self->{+ORM}->like_aggregates // []};
    my $table = $self->{+SOURCE}->table;
    my %columns;
    for my $name (keys %$given) {
        # A column is named for itself, not for the field whose facts it took.
        my $column = $columns{$name} = $self->_column($name, $given->{$name}, \%like);
        $column->{name} = $name;
        delete $column->{table};
        $column->{table} = $table if defined $table;
    }

    return $self->{+COLUMNS} = \%columns;
}

my %COLUMN_KEYS = map { $_ => 1 } qw/sql agg type db_type fk like/;

sub _column {
    my $self = shift;
    my ($name, $spec, $like) = @_;

    return {expr => $spec, $self->_field_facts($name, $spec)} if $self->_is_name($spec);
    $spec = sql($$spec) if ref($spec) eq 'SCALAR';    # \"SQL" is sql("SQL")
    $spec = is_sql($spec) ? {sql => $spec} : ref($spec) eq 'ARRAY' ? {agg => $spec} : $spec;
    croak "The computed field '$name' must be a field name, an sql() marker, \\'SQL', [func, field], or a hashref" unless ref($spec) eq 'HASH';

    my @unknown = sort grep { !$COLUMN_KEYS{$_} } keys %$spec;
    croak "Unknown key(s) for the computed field '$name': " . CORE::join(', ' => @unknown) . ". The keys are: " . CORE::join(', ' => sort keys %COLUMN_KEYS) if @unknown;
    croak "The computed field '$name' needs exactly one of 'sql' or 'agg'" unless exists($spec->{sql}) xor exists($spec->{agg});

    my %column;
    if (exists $spec->{sql}) {
        croak "'sql' of the computed field '$name' must be an sql() marker" unless is_sql($spec->{sql});
        $column{expr} = $spec->{sql};
    }
    else {
        my $agg = $spec->{agg};
        my ($func, $field) = ref($agg) eq 'ARRAY' && @$agg == 2 ? @$agg : ();
        croak "The computed field '$name' must name a function and a field, such as [max => 'created'] or [count => '*']" unless $self->_is_name($func) && $self->_is_name($field);
        croak "The computed field '$name' names the function '$func', which is not a word (/^\\w+\$/)" unless $func =~ m/^\w+\z/;
        # _field_facts() also checks that the field exists. '*' is not a field, so it has no facts.
        my %facts = $field eq '*' ? () : $self->_field_facts($name, $field);
        %column = (expr => [uc($func), $field], $like->{lc $func} && !defined($spec->{like}) ? %facts : ());
    }

    %column = (%column, $self->_field_facts($name, $spec->{like})) if defined $spec->{like};

    if (defined $spec->{db_type}) {
        delete @column{qw/size time/};    # field_facts() below sets them again when the db_type has them
        %column = (%column, %{$self->{+ORM}->connection->dialect->field_facts($spec->{db_type})});
    }

    $column{fk} = $self->_column_fk($name, $spec->{fk}) if exists $spec->{fk};
    if (defined $spec->{type}) {
        # A new type can change whether inflating returns the value unchanged, so passthrough is computed again.
        my $type = $column{orm_type} = $self->{+ORM}->require_type($spec->{type}, "computed field '$name'");
        delete $column{passthrough};
        $column{passthrough} = 1 if $type->can('inflate_is_identity') && $type->inflate_is_identity(\%column);
    }

    return \%column;
}

sub _field_facts {
    my $self = shift;
    my ($name, $field) = @_;

    croak "The computed field '$name' must name a field" unless $self->_is_name($field);

    my $source  = $self->{+SOURCE};
    my $records = $source->field_records;
    return () unless %$records;
    my $record = $records->{$field} or croak "The computed field '$name' names '$field', which is not a field of the handle's source" . ($field =~ m/[^\w.]/ ? ". Write a function as [count => '*'], and any other expression as sql('price * 2')" : '');

    my ($alias, $short) = $field =~ m/^(?:(.+)\.)?([^.]+)\z/;
    my $table = $source->table                                 // $source->component_table($alias);
    my $fks   = $self->{+ORM}->db_map->table_ref($table)->{fk} // {};

    my %fk;
    for my $other (keys %$fks) {
        my @to = map { $_->{$short} } grep { keys(%$_) == 1 && exists $_->{$short} } @{$fks->{$other}};
        $fk{$other} = [map { +{$name => $_} } @to] if @to;
    }

    return (%$record, %fk ? (fk => \%fk) : ());
}

sub _column_fk {
    my $self = shift;
    my ($name, $fk) = @_;

    my $type  = ref($fk);
    my @parts = $type eq 'ARRAY' ? @$fk : $type eq 'HASH' ? %$fk : $type ? () : ($fk);
    my $ok    = (@parts == 1 && !$type) || (@parts == 2 && $type);
    croak "'fk' of the computed field '$name' must be a table, [table, field], or {table => field}" unless $ok && !grep { !$self->_is_name($_) } @parts;

    my ($table, $field) = @parts;
    my $t = $self->{+ORM}->db_map->table_ref($table) or croak "'fk' of the computed field '$name' names the table '$table', which is not in the database map" . $self->{+ORM}->_absent_note($table);
    unless (defined $field) {
        my $pk = $t->{pk};
        croak "'fk' of the computed field '$name' names the table '$table', whose primary key is not a single field. Write ['$table', 'field'] to name the field" unless $pk && @$pk == 1;
        $field = $pk->[0];
    }
    croak "'fk' of the computed field '$name' names '$table.$field', which is not a field" unless $t->{fields}->{$field};

    return {$table => [{$name => $field}]};
}

sub _is_name { defined($_[1]) && !ref($_[1]) && length($_[1]) ? 1 : 0 }

# find() and refresh_row() on an ignore_cache() handle read the database, unless the call passes its own cache argument.
sub _ignore_cache_arg {
    my $self = shift;
    return () unless $self->{+IGNORE_CACHE};
    return () if !(@_ % 2) && defined {@_}->{cache};    # an undef cache means the handle's default
    return (cache => 0);
}

sub _row_class_arg {
    my $self = shift;
    return () unless exists $self->{+ROW_CLASS};
    return (row_class => $self->{+ROW_CLASS}, $self->{+CANONICAL} ? (canonical => 1) : ());
}

sub _table {
    my $self     = shift;
    my ($action) = @_;
    my $table    = $self->{+SOURCE}->table;
    croak "$action() needs a handle on a table, not a query or join" unless defined $table;
    return $table;
}

sub _bulk_table {
    my $self = shift;
    my ($action) = @_;
    $self->_croak_on_replica($action);
    my $table = $self->_table($action);
    my @set   = grep { defined $self->{$_} } ORDER_BY(), LIMIT(), OFFSET(), GROUP_BY(), HAVING();
    croak "$action() cannot honor the handle's " . CORE::join(', ' => @set) if @set;
    return $table;
}

sub _row_table {
    my $self = shift;
    my ($action) = @_;
    $self->_croak_on_replica($action);
    return $self->_whole_table($action);
}

sub _whole_table {
    my $self     = shift;
    my ($action) = @_;
    my $table    = $self->_table($action);
    my @set      = grep { defined $self->{$_} } WHERE(), ORDER_BY(), LIMIT(), OFFSET(), GROUP_BY(), HAVING();
    croak "$action() works on the whole table, but the handle has a " . CORE::join(', ' => @set) if @set;
    return $table;
}

sub _croak_on_replica {
    my $self = shift;
    my ($action) = @_;
    return unless $self->{+REPLICA};
    croak "$action() cannot run on a replica handle, which only reads. Call no_replica() on the handle first";
}

# Picks the replica connection for a query. A replica handle adds its rows to the row cache only after cache(), and
# then it cannot read while the main connection has a transaction open.
sub _replica_connection {
    my $self = shift;
    my $orm  = $self->{+ORM};
    croak "This replica handle adds its rows to the row cache, because cache() was called after replica(), so it cannot read while a transaction is open. Call no_cache() on it, or read after the transaction ends"
        if defined($self->{+NO_CACHE}) && !$self->{+NO_CACHE} && @{$orm->connection->txns};
    return $self->_pick_replica;
}

# Returns the Connection and the replica's record from $orm->_replica_connection(). It uses the replica choice passed
# in, or the handle's choice by default.
sub _pick_replica {
    my $self = shift;
    my ($choice) = @_;
    return $self->{+ORM}->_replica_connection($choice // $self->{+REPLICA});
}

my %REPLICA_FIND_ARGS = map { $_ => 1 } qw/cache db/;

# find() on a replica handle. A row from the row cache comes back as a copy, so the row is never canonical, wherever it
# came from. The key values are deflated here, so the query takes them through raw().
sub _replica_find {
    my $self = shift;
    my ($table, $pk, @args) = @_;
    croak "Odd number of options to find()" if @args % 2;
    my %opts = @args;
    my @bad  = sort grep { !$REPLICA_FIND_ARGS{$_} } keys %opts;
    croak "find() on a replica handle takes only 'cache' and 'db', got: " . CORE::join(', ' => @bad) if @bad;

    my $db    = $opts{db}    // 1;
    my $cache = $opts{cache} // ($self->{+IGNORE_CACHE} && $db ? 0 : 1);
    croak "find() needs 'cache' or 'db' to be true" unless $cache || $db;

    # The main connection checks the key and holds the row cache. Only the query reads the replica.
    my $orm   = $self->{+ORM};
    my $conn  = $orm->connection;
    my $given = blessed($pk) && $pk->can('row_data') ? $pk->row_data : ref($pk) eq 'HASH' ? $pk : undef;
    $conn->_refuse_blocked(fetch => $table, $given, 1) if $given && DBIx::QuickORM::RowState->blocked($given);
    my $key = $conn->_pk_values($table, $pk);

    if ($cache) {
        # A cached row missing a field to read is a miss when the database may be read.
        my $canon = $conn->lookup->lookup($table, $conn->_plain($key));
        return $orm->_row($table, {%$canon}, $self->_row_class_arg) if $canon && (!$db || !grep { !exists $canon->{$_} } @{$self->{+FIELDS} // $conn->_default_fields($table)});
    }
    return undef unless $db;

    my %where = map { ($_ => raw($key->{$_})) } keys %$key;
    return ref($self)->new(orm => $orm, source => $self->{+SOURCE}, replica => $self->{+REPLICA}, no_cache => 1, where => \%where, ($self->{+FIELDS} ? (fields => $self->{+FIELDS}) : ()), $self->_row_class_arg)->one;
}

no Importer;    # imported functions are not methods

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
