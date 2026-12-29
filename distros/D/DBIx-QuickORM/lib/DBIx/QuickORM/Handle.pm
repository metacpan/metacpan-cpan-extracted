package DBIx::QuickORM::Handle;
use strict;
use warnings;

our $VERSION = '0.000041';

use Atomic::Pipe();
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
use DBIx::QuickORM::Util qw/rethrow_at is_sql/;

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

The query runs on the first read. Its rows stay on the handle until you call C<clear()>, and every read and every C<iter()> shares them. C<one()> and C<only()> fetch at most one or two rows instead, unless the rows are already there.

=item 3.

C<where()> accepts a hashref or arrayref of conditions, an C<sql()> marker, or a string of SQL. The C<where_builders> option of L<DBIx::QuickORM> can change the accepted forms. C<order_by()> and C<having()> use the syntax of the SQL builder set by C<sql_builder> in L<DBIx::QuickORM>, which is L<SQL::Abstract> by default.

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

Returns the state of the handle as a string, C<single> or C<multi>. Returns undef if no state is set.

B<NOTES:>

=over 4

=item 1.

See L<DBIx::QuickORM::Iterator> for what each state allows.

=item 2.

If you call C<where()>, C<and()>, C<or()>, or a join method, the new handle has no state.

=back

=item $mode = $h->mode

Returns the mode of the handle as a string, C<async>, C<aside>, or C<forked>, or undef for an ordinary handle.

=back

=cut

sub init {
    my $self = shift;
    croak "An 'orm' is required"                                    unless $self->{+ORM};
    croak "A 'source' is required (a DBIx::QuickORM::Role::Source)" unless blessed($self->{+SOURCE}) && $self->{+SOURCE}->DOES('DBIx::QuickORM::Role::Source');
}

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

Sets the condition rows must meet. It replaces any condition already on the handle.

B<Arguments:>

=over 4

=item 1.

$where - Required: A hashref or arrayref of conditions, an C<sql()> marker, or a string of SQL.

=back

    use DBIx::QuickORM::Value qw/sql/;

    my $users  = $orm->handle('users');
    my $alice  = $users->where({name => 'Alice'});
    my $either = $users->where([{name => 'Alice'}, {name => 'Bob'}]);    # an arrayref is OR
    my $lower  = $users->where(sql('lower(name) = ?', 'alice'));         # SQL with binds
    my $silent = $users->where('email IS NULL');                         # SQL used as written

    my @old = $users->where({created => {'<' => sql("now() - interval '30 days'")}})->all;

An arrayref of values under a field is an C<IN> list (see C<arrays_as_in()>):

    my @some = $users->where({id => [1, 2, 3]})->all;    # "id" IN ( ?, ?, ? )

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

A string is used as written. Never put untrusted input in it: pass values as binds with C<sql('... ?', $value)>. Text interpolated into the SQL can add more statements on PostgreSQL and SQL Server, and on MySQL, Percona and MariaDB if your connection turns multi-statements on. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

=item 2.

C<where()> also replaces the condition set by C<follow_fk()>. Use C<and()> to narrow a handle instead.

=item 3.

On a handle of an SQL query, the query becomes a subquery.

=item 4.

A subquery selects only the fields you gave to C<fields()> on the subquery handle. The primary key is not added. The ORM does not check the subquery. The database reports an error if the subquery returns the wrong number of fields or rows.

=item 5.

Directly under a field, a subquery is an C<IN>. Under C<-in> or C<-not_in> it takes that operator, and under any other operator, such as C<'='>, it is put in parentheses.

=item 6.

Objects with a C<qorm_deflate()> method deflate themselves, here and in C<sql()> binds (L<DBIx::QuickORM::Manual::Values/"OBJECTS THAT DEFLATE THEMSELVES">).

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

$order - Required: A field name, or an order in the syntax of the SQL builder (L<SQL::Abstract> by default).

=back

    my @by_name = $orm->handle('users')->order_by('name')->all;
    my @newest  = $orm->handle('users')->order_by([{-desc => 'created'}, 'name'])->all;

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

=item * [$func, 'field'] - C<FUNC(field)>. C<min> and C<max> keep the field's type and foreign keys. Other functions keep neither. With C<'*'> the SQL is C<FUNC(*)>.

=item * {sql => sql(...) or agg => [$func, 'field'], %keys} - An C<sql()> marker or an aggregate, with its type, declared type, and foreign keys set by the keys below.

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

C<min> and C<max> keep the field's type and foreign keys. So do the aggregate functions listed in the ORM's C<like_aggregates> option.

=item 3.

If no rows match, C<COUNT> returns 0, and other aggregates return NULL, so their fields are undef. With C<group_by()>, no matching rows means no groups, so no rows are returned.

=item 4.

Computed rows belong to no table. They have no primary key and never enter the row cache.

=item 5.

A grouped or computed handle returns L<DBIx::QuickORM::AggregateRow> objects unless C<row_class()>, C<data_only()>, or C<bare()> are set on the handle. If the table's row class is undef, it returns row data.

=item 6.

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
        ->having(sql('COUNT(*) > ?', 2))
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

SQLite sends a bind as text, which an aggregate never matches. Cast it: C<< sql('COUNT(*) > CAST(? AS INTEGER)', $n) >>.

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
    $self->{+ORM}->load_row_class($_[0]) if @_ == 1 && defined($_[0]) && !ref($_[0]);
    return $self->_modify(row_class => ROW_CLASS(), @_);
}

=pod

=over 4

=item $h2 = $h->data_only

=item $h2 = $h->data_only(canonical => 1)

Rows come back as plain hashrefs. Each
hashref is a shallow copy of the row cache's hash, so you may change it.

B<Arguments:>

=over 4

=item * canonical => $bool - Optional: Return the row cache's own hashes instead of copies.

=back

    my @data = $orm->handle('users')->data_only->all;
    my $name = $data[0]->{name};
    $data[0]->{name} = 'Changed';    # changes nothing the ORM holds

With C<< canonical => 1 >> you get the hashes kept in the row cache, which
C<update_row()> and C<delete_row()> accept:

    my $canon = $orm->handle('users')->data_only(canonical => 1)->find($id);
    $orm->update_row(users => $canon, {email => 'alice@example.org'});

B<NOTES:>

=over 4

=item 1.

The rows still go through the row cache. Only the hashrefs handed to you are copies.

=item 2.

A copy is not canonical. If you pass a copy to C<update_row()> or C<delete_row()>, the call croaks while C<enforce_canon> is on. It is on inside a transaction, and outside one it follows C<enforce_canon()> on the ORM, which is on by default. Pass C<< enforce_canon => 0 >> to the call to skip the check. The same is true for a hashref from C<bare()>.

=item 3.

With C<< canonical => 1 >>, the hashrefs are the row cache's own. Never change them.

=item 4.

The copy is shallow. A value that is a reference, such as a PostgreSQL array, is shared with the row cache's hash.

=item 5.

A copy does not keep the row in the row cache. Hold a row object or the canonical hash for that.

=item 6.

C<bare()> also returns hashrefs you may change. It is faster, since it skips the row cache.

=item 7.

If the table has no primary key, or the lookup table caches nothing (C<Scoped>, C<Unchecked>), every read returns new hashrefs. Nothing is copied, and C<< canonical => 1 >> changes nothing.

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

Returns a handle whose reads skip the row cache. Rows come back as fetched. Row objects you already fetched, and the row cache,
are not changed.

    my $fresh = $orm->handle('users')->no_cache;
    my @seen  = $fresh->all;            # as fetched, not canonical
    my $user  = $fresh->find($id);      # find still returns the canonical row

B<NOTES:>

=over 4

=item 1.

Rows from a C<no_cache()> handle are not canonical, so the write methods croak on them unless you pass C<< enforce_canon => 0 >>.

=item 2.

C<find()> and C<refresh_row()> still use the row cache on a C<no_cache()> handle. Pass them C<< cache => 0 >>, or call C<ignore_cache()>, to read from the database.

=back

For more details see L<DBIx::QuickORM::Manual::Caching>.

=back

=cut

sub no_cache {
    my $self = shift;
    croak "no_cache() takes no arguments" if @_;
    return $self->_modify(no_cache => NO_CACHE(), 1);
}

=pod

=over 4

=item $h2 = $h->cache

Undoes C<no_cache()>, so reads go through the row cache again.

    my @canon = $fresh->cache->all;    # canonical rows

=back

=cut

sub cache {
    my $self = shift;
    croak "cache() takes no arguments" if @_;
    return $self->_modify(cache => NO_CACHE(), 0);
}

=pod

=over 4

=item $h2 = $h->bare

Rows come back as plain hashrefs of the values read from the database. Running the
handle's query does not add them to the row cache.

    my @bare = $orm->handle('users')->bare->all;
    $bare[0]->{name} = 'Changed';    # changes nothing the ORM holds

B<NOTES:>

=over 4

=item 1.

Other reads on the same handle return the same hashrefs.

=item 2.

C<find()> and C<refresh_row()> still use the row cache on a C<bare()> handle. Pass them C<< cache => 0 >>, or call C<ignore_cache()>, to read from the database.

=item 3.

Call C<row_class($class)> to get row objects back, and C<cache()> to use the row cache again.

=back

=back

=cut

sub bare {
    my $self = shift;
    croak "bare() takes no arguments" if @_;
    return $self->_modify(bare => ROW_CLASS(), undef)->_modify(bare => NO_CACHE(), 1);
}

=pod

=over 4

=item $h2 = $h->ignore_cache

Returns a handle whose lookups by primary key skip the row cache and read the
database. Use it when another process may have changed a row since your
process read it.

    my $users = $orm->handle('users')->ignore_cache;
    my $user  = $users->find($id);    # always queries the database

It covers C<find()>, C<find_many()>, and C<refresh_row()>, and C<one()> and
C<only()> on a handle from C<follow_fk()>. Rows read this way are still added to the row cache.

B<NOTES:>

=over 4

=item 1.

A C<cache> argument passed to C<find()>, C<find_many()>, or C<refresh_row()> takes precedence over C<ignore_cache()>. So does C<< db => 0 >> passed to C<find()> or C<find_many()>, since it can only mean reading the row cache. C<find()> and C<find_many()> croak when one call passes both C<< cache => 0 >> and C<< db => 0 >>.

=item 2.

C<find_or_insert()> always reads the database, so C<ignore_cache()> does not change it.

=item 3.

C<no_cache()> controls whether reads are added to the row cache. C<ignore_cache()> controls whether lookups by primary key check it first. C<bare()> does not set C<ignore_cache()>.

=back

=item $h2 = $h->read_cache

Undoes C<ignore_cache()>, so lookups by primary key check the row cache again.

    my $cached = $users->read_cache->find($id);    # no query if the row is in the row cache

=back

=cut

sub ignore_cache {
    my $self = shift;
    croak "ignore_cache() takes no arguments" if @_;
    return $self->_modify(ignore_cache => IGNORE_CACHE(), 1);
}

sub read_cache {
    my $self = shift;
    croak "read_cache() takes no arguments" if @_;
    return $self->_modify(read_cache => IGNORE_CACHE(), undef);
}

=pod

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

If a replica fails to connect, the strategy warns once and skips that replica for 30 seconds. When every replica in the strategy's list is down, or the ORM has no replica nodes, the query runs on the main connection, and its rows are still not canonical. If you name a single replica and it is down, the query croaks instead of running on the main connection. A replica that connects but fails the ORM's session setup croaks, whether named alone or in a strategy.

=item 2.

If you call C<cache()> after C<replica()>, the rows are added to the row cache and become canonical. Use it only when you know the replica is current. A C<cache()> call made before C<replica()> is dropped. A C<no_cache()> call made before C<replica()> has no effect on the replica handle, and applies again after C<no_replica()>.

=item 3.

Methods that write, C<refresh_row()>, C<find_or_insert()>, C<temp_table()>, and C<temp_view()> croak on a replica handle. C<replica()> croaks if the handle reads a temporary table or view, and C<join()> croaks if it would add one to a replica handle.

=item 4.

C<find()> takes only the C<cache> and C<db> options. A row in the row cache comes back as a copy, which is not canonical. If the row is not in the row cache, or the cached row lacks one of the table's default fields, C<find()> reads it from the replica.

=item 5.

Inside a transaction, a replica read normally does not see the transaction's uncommitted writes. There are two exceptions. When C<find()> returns a copy of a row from the row cache, the copy may hold an uncommitted change. When the ORM has no replica nodes, or every replica is down, the read runs on the main connection inside the transaction, so it sees those writes. An C<aside()> or C<forked()> query opens its own connection, so it still does not see them.

A replica read croaks in a transaction only if you called C<cache()> after C<replica()>. On a replica handle, C<aside()> and C<forked()> open their own connection to the replica.

=item 6.

Croaks if a name is not a replica node in C<pool>.

=back

=item $h2 = $h->no_replica

Undoes C<replica()>, so reads run on the main connection and use the row cache again, unless C<no_cache()> was called on the handle.

    my $user = $users->replica->no_replica->find($id);    # canonical

=back

=cut

sub replica {
    my $self  = shift;
    my $frame = [caller];
    my $choice;
    eval { $choice = $self->{+ORM}->_replica_choice(@_); 1 } or rethrow_at($frame, 'replica()', $@);
    if (my $temp = $self->_temp_source) {
        croak "replica() cannot read the temporary table or view '$temp', which exists only on the main connection";
    }
    my $clone = $self->_modify(replica => REPLICA(), $choice);
    delete $clone->{+NO_CACHE} if defined($clone->{+NO_CACHE}) && !$clone->{+NO_CACHE};
    croak "replica() returns a new handle and leaves this one unchanged, so calling it in void context does nothing" unless defined wantarray;
    return $clone;
}

sub no_replica {
    my $self = shift;
    croak "no_replica() takes no arguments" if @_;
    return $self->_modify(no_replica => REPLICA(), undef);
}

=pod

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

With no arguments it returns the handle's own list. The default is undef, and the handle then uses the ORM's list.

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

sub arrays_as_in {
    my $self = shift;
    croak "arrays_as_in() takes no arguments" if @_;
    return $self->_modify(arrays_as_in => ARRAYS_AS(), 'in');
}

sub arrays_as_or {
    my $self = shift;
    croak "arrays_as_or() takes no arguments" if @_;
    return $self->_modify(arrays_as_or => ARRAYS_AS(), 'or');
}

=pod

=over 4

=item $h2 = $h->join($table, %opts)

=item $h2 = $h->left_join($table, %opts)

=item $h2 = $h->inner_join($table, %opts)

Joins another table to a table or join handle. C<join()> and C<inner_join()>
are inner joins. The rows are L<DBIx::QuickORM::JoinRow> objects.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table to join.

=back

=over 4

=item * as => $name - Optional: The component's name, the table name by default.

=item * from => $name - Optional: The component the link starts at, the first table by default.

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

On a join handle, write field names as C<component.field> in C<where()>, C<order_by()>, C<fields()>, C<group_by()>, and C<having()>.

=item 3.

The write methods, such as C<update()> and C<delete()>, croak on a join handle. Write to the row of each table instead, from C<< $row->row($name) >>.

=item 4.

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

The first read runs the query. Every later read, and every C<iter()>, shares
its rows. C<one()> and C<only()> fetch at most one or two rows instead.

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

sub first { $_[0]->_read('first') }
sub last  { $_[0]->_read('last') }

=pod

=over 4

=item @rows = $h->all

Returns every row.

    my @all = $orm->handle('users')->all;

=back

=cut

sub all { $_[0]->_read('all') }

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

C<one()> sends the query with C<LIMIT 1>, and C<only()> sends it with C<LIMIT 2>. The C<offset()> of the handle is kept. If the handle already has a smaller C<limit()>, that limit is used. With C<limit(0)> they return undef and send no query.

=item 2.

C<one()> and C<only()> each keep their own result. Calling the same method again sends no query. C<clear()> discards both results.

=item 3.

If the handle already holds every row, from C<first()>, C<all()>, or another read, they use those rows and send nothing. C<one()> followed by C<first()> sends two queries.

=item 4.

Without C<order_by()>, the database picks which row C<one()> returns.

=item 5.

On a C<follow_fk()> handle, C<one()> and C<only()> can return a row from the row cache without a query (L<DBIx::QuickORM::Manual::Caching/READS>). This applies when the link is the other table's full primary key and the handle has no modifier other than C<row_class()> or C<data_only()>. The exception is a handle made by C<follow_fk()> on the ORM from a hashref when the primary key has a type. That handle sends a query (L<DBIx::QuickORM/follow_fk>).

=item 6.

On a handle with the C<multi> state, C<only()> croaks even when the query returns one row or none.

=item 7.

If the dialect cannot limit rows, C<one()> and C<only()> send the query without a limit, and the database may send every matching row. This happens with L<DBIx::QuickORM::Dialect::Generic> until you set its C<limit> option. C<offset()> croaks there.

=back

=back

=cut

sub one  { $_[0]->_read('first', ONE_ITER(),  1) }
sub only { $_[0]->_read('only',  ONLY_ITER(), 2) }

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

sub next  { $_[0]->_read('next') }
sub reset { $_[0]->_iter->reset }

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

sub ready { $_[0]->_read('ready') }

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
    return DBIx::QuickORM::Iterator->new(query => $self->_iter->query, state => $self->{+STATE});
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

Croaks if the handle has C<group_by()> or C<having()>. Count groups with C<< fields({n => [count => '*']}) >>.

=back

=back

=cut

sub count {
    my $self = shift;

    my @set = grep { defined $self->{$_} } GROUP_BY(), HAVING();
    croak "count() cannot count groups (the handle has a " . CORE::join(', ' => @set) . "). Use fields({n => [count => '*']}) instead" if @set;

    my ($orm, $source) = @{$self}{+ORM, +SOURCE};
    my ($conn) = $self->{+REPLICA} ? $self->_pick_replica : ($orm->connection);
    my @query  = ($source, $orm->sql_builder->count($source, $conn->dialect, $self->_where_request));
    my $row    = ($self->_same_sql_where ? $conn->_select_reused(@query) : $conn->select(@query))->[0];
    return (values %$row)[0];
}

=pod

=head2 Writing

The writing methods need a table handle. On a query or join handle they croak.

B<NOTES:>

=over 4

=item 1.

The row methods below, from C<insert()> to C<find_or_insert()>, work on single rows of the table, not on the rows the handle matches. They croak when the handle has a condition, order, limit, offset, C<group_by()>, or C<having()>.

=back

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

Croaks if the handle has an order, limit, offset, C<group_by()>, or C<having()>, and for a field the table does not have.

=item 3.

The ORM cannot tell which rows changed, so afterward C<update()> and C<delete()> croak on row objects you already fetched from the table until you call C<refresh()> on them. C<find()> also queries the database again for rows from the table. The croaks apply with the default lookup table and C<enforce_canon> on. C<cas_update()> is not affected.

=back

=back

=cut

sub update {
    my $self      = shift;
    my ($changes) = @_;
    my $debug     = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};

    croak "update() takes one hashref of changes" unless @_ == 1 && ref($changes) eq 'HASH';

    my $table = $self->_bulk_table('update');
    my ($orm, $source) = @{$self}{+ORM, +SOURCE};
    my $conn = $orm->connection;
    return $conn->bulk_write($source, $orm->sql_builder->update($source, $conn->dialect, $conn->deflate($table, $changes), $self->_where_request));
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

Croaks if the handle has an order, limit, offset, C<group_by()>, or C<having()>.

=item 3.

After the delete, C<update()> and C<delete()> croak on row objects you already fetched from the table until you call C<refresh()> on them. This applies with the default lookup table and C<enforce_canon> on. C<cas_update()> is not affected.

=item 4.

C<mark_deleted> needs a primary key. The database returns every deleted key, so a huge delete uses memory in proportion.

=item 5.

Where C<DELETE> has no C<RETURNING> (the MySQL family, Oracle, Exasol, and SQL Server tables with triggers), C<mark_deleted> first selects the keys, with C<FOR UPDATE> where the database has it (C<WITH (UPDLOCK, ROWLOCK)> on SQL Server), then deletes the rows with those keys. Both run in one transaction, which the ORM opens unless one is already open. Every row it deletes is reported to row objects you already fetched, at any isolation level.

=back

=back

=cut

sub delete {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    croak "delete() takes only 'mark_deleted => \$bool'" unless !@_ || (@_ == 2 && $_[0] eq 'mark_deleted');
    my %params = @_;

    my $table = $self->_bulk_table('delete');
    my ($orm, $source) = @{$self}{+ORM, +SOURCE};
    my $conn    = $orm->connection;
    my $dialect = $conn->dialect;
    my $builder = $orm->sql_builder;
    my @where   = $self->_where_request;
    my ($sql, $binds) = $builder->delete($source, $dialect, @where);
    return $conn->bulk_write($source, $sql, $binds) unless $params{mark_deleted};

    my $t  = $conn->_table($table);
    my $pk = $t->{pk};
    croak "delete(mark_deleted => 1) needs a primary key, and the table '$table' has none" unless $pk && @$pk;
    my $keys = $dialect->supports_returning_delete($t) ? undef : [$builder->select($source, $dialect, fields => $pk, @where)];
    return $conn->bulk_write($source, $sql, $binds, mark_deleted => 1, keys => $keys);
}

=pod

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

B<NOTES:>

=over 4

=item 1.

It returns undef when no field can be read back, as when a SQLite trigger numbers the only field of a keyless table.

=back

=back

=cut

sub insert {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(insert => @_);
}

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

    my $posts = $orm->handle('posts')->insert_many([
        {user_id => $id, title => 'Post 1'},
        {user_id => $id, title => 'Post 2'},
    ]);    # an arrayref of the new rows

B<NOTES:>

=over 4

=item 1.

It returns undef for each row when no field can be read back, as when a SQLite trigger numbers the only field of a keyless table.

=back

For more details see L<DBIx::QuickORM::Manual::BulkInsert>.

=back

=cut

sub insert_many {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(insert_many => @_);
}

=pod

=over 4

=item $row = $h->upsert(\%fields)

=item $row = $h->upsert(\%fields, %opts)

Writes a row of the handle's table by a unique key. If no row has the C<by>
values, it inserts the row. Otherwise it updates the stored row. Returns the
stored row as an object of the handle's row class. Croaks on a handle with a
condition or other query state.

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

sub upsert {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(upsert => @_);
}

=pod

=over 4

=item $rows = $h->upsert_many(\@rows)

=item $rows = $h->upsert_many(\@rows, %opts)

Writes many rows of the handle's table by a unique key. For each row, it
inserts the row if no stored row has the same C<by> values. Otherwise it
updates the stored row. Returns an arrayref of the stored rows, in input
order, as objects of the handle's row class.
Croaks on a handle with a condition or other query state.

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

sub upsert_many {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(upsert_many => @_);
}

=pod

=over 4

=item $row = $h->find($pk)

=item $row = $h->find($pk, %opts)

Returns the row of the handle's table with this primary key, or undef if no
row has it. The row is built with the handle's row class.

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

On a text key the database compares exact text, so pass the form it stores.

=item 5.

A row object or row data of another table or ORM only supplies the key values. C<find()> never changes it, even when no row has that key. With the C<Scoped> or C<Unchecked> C<lookup> class, row data of another table or ORM may be treated as this table's. Only row objects are always left unchanged.

=back

For more details see L<DBIx::QuickORM::Manual::Keys>.

=back

=cut

sub find {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    my ($pk, @args) = @_;
    if (@args >= 4) { my $why = $self->{+ORM}->_find_reads_nothing(@args); croak $why if $why }
    my $table = $self->_whole_table('find');
    return $self->_replica_find($table, $pk, @args) if $self->{+REPLICA};
    # db => 0 can only mean read the cache, so on find() it overrides ignore_cache().
    my @ignore = $self->{+IGNORE_CACHE} && !(@args % 2) && do { my %o = @args; defined($o{db}) && !$o{db} }
        ? () : $self->_ignore_cache_arg(@args);
    return $self->{+ORM}->find($table, $pk, $self->_row_class_arg, @args, @ignore);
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

=item * cache => $bool - Optional: Pass 0 to read every row from the database, even when it is in the row cache. The default is 1, or 0 on a handle from C<ignore_cache()> unless C<< db => 0 >> is passed.

=item * db => $bool - Optional: Pass 0 to return only rows in the row cache, with no query. The default is 1.

=item * fields => \@fields - Optional: The fields to read. The primary key is always read as well. The default is the handle's C<fields()>, or the table's default fields, even when a key is a row object that holds other fields.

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

On a database whose comparison ignores case or trailing spaces, such as MySQL and MariaDB by default, the key C<'abc'> can find a row stored as C<'ABC'>. When that happens, C<find_many()> sends one more query for each key that did not exactly match a stored key. If you pass two forms of one key, such as C<'abc'> and C<'ABC'>, the form that does not match the stored key may get undef.

=item 4.

The handle's row class, C<data_only()>, and C<fields()> apply. C<no_cache()> does not change C<find_many()>. Croaks if the handle has a C<where()>, C<order_by()>, C<limit()>, C<offset()>, C<group_by()>, C<having()>, computed fields, a background mode, or C<replica()>.

=item 5.

A row object or row data of another table or ORM only supplies the key values, and C<find_many()> never changes it. With the C<Scoped> or C<Unchecked> C<lookup> class, row data of another table or ORM may be treated as this table's. Only row objects are always left unchanged. A row of this ORM and the handle's table is marked as deleted when no row has its key, so C<was_deleted()> on its row object returns true.

=back

=back

=cut

sub find_many {
    my $self  = shift;
    my $orm   = $self->{+ORM};
    my $debug = $orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    my ($keys, @args) = @_;

    croak "find_many() takes an arrayref of keys" unless ref($keys) eq 'ARRAY';
    croak "Odd number of options to find_many()" if @args % 2;
    my %opts = @args;
    my $conn = $orm->connection;
    if (my @bad = $conn->_unknown_params(find_many => \%opts)) { croak "Unknown argument(s) to find_many(): " . CORE::join(', ' => @bad) }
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

Reads a row of the handle's table again and returns it.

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

A row object or row data of another table or ORM only supplies the key values. C<refresh_row()> never changes it, and returns a new row. With the C<Scoped> or C<Unchecked> C<lookup> class, row data of another table or ORM may be treated as this table's. Only row objects are always left unchanged.

=back

=back

=cut

sub refresh_row {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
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

sub update_row {
    my $self  = shift;
    my $debug = $self->{+ORM}->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(update_row => @_);
}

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
    return $orm->_delete_row($orm->debug ? [(caller(0))[0 .. 3]] : [caller], $table, @_);
}

=pod

=over 4

=item $row = $h->find_or_insert(\%fields, by => \@fields)

=item $row = $h->find_or_insert(\%fields, by => \@fields, %opts)

Creates the row in the handle's table if it does not exist, otherwise fetches
it. The fields listed in the C<by> option are used to look for the row.

B<Arguments:>

=over 4

=item 1.

\%fields - Required: The fields to find by, and to insert with.

=item 2.

%opts - Optional: Any option of C<find_or_insert()> on the ORM.

=back

=over 4

=item * by => \@fields - Required: The fields used to look for an existing row.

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
    return $self->{+ORM}->_find_or_insert($self->{+ORM}->debug ? [(caller(0))[0 .. 3]] : [caller], $self->_row_table('find_or_insert'), $fields, $self->_row_class_arg, $self->_read_back_arg, @args);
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

=back

For more details see L<DBIx::QuickORM::Manual::TempTables>.

=back

=cut

sub temp_table {
    my $self  = shift;
    my $frame = [caller];
    my $temp;
    eval { $temp = $self->_temp(table => @_); 1 } or rethrow_at($frame, 'temp_table()', $@);
    return $temp;
}

sub temp_view {
    my $self  = shift;
    my $frame = [caller];
    my $temp;
    eval { $temp = $self->_temp(view => @_); 1 } or rethrow_at($frame, 'temp_view()', $@);
    return $temp;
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

An C<async()> handle keeps the ORM's connection busy until the rows are read. Until then, any other query on that connection croaks.

=item 2.

C<async()> needs PostgreSQL, MySQL, or MariaDB. C<aside()> needs one of those databases, reachable by a second connection.

=item 3.

C<forked()> needs a database that a second connection can reach (not DuckDB or an in-memory SQLite).

=item 4.

C<aside()> and C<forked()> handles see only committed data. Inside a transaction they can start and be read only if the handle keeps its rows out of the row cache, which C<no_cache()>, C<bare()>, and C<replica()> do. Otherwise they croak.

=item 5.

C<aside()> and C<forked()> croak on an ORM given a C<dbh>, and on a temporary table or view.

=item 6.

If the handle and all iterators of a background query are freed before the rows are read, the query is canceled. On PostgreSQL the cancel aborts an open transaction. MySQL and MariaDB wait for the rows and discard them.

=item 7.

If the forked child fails, reading the results throws C<The forked query failed: ...>.

=item 8.

If you fork while a PostgreSQL C<async> query is pending, the child may crash on exit (L<https://github.com/bucardo/dbdpg/issues/218>).

=back

For more details see L<DBIx::QuickORM::Manual::Background>.

=back

=cut

sub async  { $_[0]->_run_mode('async') }
sub aside  { $_[0]->_run_mode('aside') }
sub forked { $_[0]->_run_mode('forked') }

=pod

=over 4

=item $bool = $h->can_async

=item $bool = $h->can_aside

=item $bool = $h->can_forked

Returns true when the mode can run here, and false where it would croak.

    my $posts = $orm->handle('posts');
    my $h     = $posts->can_forked ? $posts->forked : $posts->sync;

    my $given = DBIx::QuickORM->new(dbh => $dbh);
    my $async = $given->handle('posts')->can_async;    # true: its own connection
    my $aside = $given->handle('posts')->can_aside;    # false: no second connection

B<NOTES:>

=over 4

=item 1.

The check covers the database, the ORM, and temporary tables, not transactions.

=item 2.

If these methods have to open a connection for the mode, such as the main connection or the single replica you named in C<replica()>, and it fails, they croak with the connect error.

=back

=back

=cut

sub can_async  { $_[0]->_cannot_run('async')  ? 0 : 1 }
sub can_aside  { $_[0]->_cannot_run('aside')  ? 0 : 1 }
sub can_forked { $_[0]->_cannot_run('forked') ? 0 : 1 }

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

An open transaction does not cause a fallback. Unless the handle has C<no_cache()>, C<aside()> and C<forked()> handles still croak when started or read inside one.

=item 2.

If these methods have to open a connection for the mode and it fails, they croak with the connect error instead of returning the handle unchanged.

=back

=back

=cut

sub maybe_async  { $_[0]->_run_mode('async',  1) }
sub maybe_aside  { $_[0]->_run_mode('aside',  1) }
sub maybe_forked { $_[0]->_run_mode('forked', 1) }

=pod

=over 4

=item $h2 = $h->sync

Returns the same query with no background mode.

    my $aside = $orm->handle('posts')->aside;
    my $now   = $aside->sync;    # $now->mode is undef

    my $t = $orm->temp_table($aside->sync);    # a temporary table needs an ordinary handle

=back

=cut

sub sync {
    my $self = shift;
    croak "sync() takes no arguments" if @_;
    return $self->_modify(sync => MODE(), undef);
}

sub _iter {
    my $self = shift;
    my ($frame) = @_;
    return $self->{+ITERATOR} if $self->{+ITERATOR};

    # With debug on, the rows are attributed to the public reader that called this, one frame up.
    $frame //= [(caller(1))[0 .. 3]] if $self->{+ORM}->debug;
    return $self->{+ITERATOR} = DBIx::QuickORM::Iterator->new(query => $self->_send($frame), state => $self->{+STATE});
}

# With a slot, the read is one() or only(). When the handle's full result set is cached, it reads that. Otherwise it
# gets an iterator over at most $max rows and keeps it in the slot.
sub _read {
    my $self = shift;
    my ($method, $slot, $max) = @_;

    my $it = $self->{+ITERATOR};
    unless ($it) {
        my $frame = $self->{+ORM}->debug ? [(caller(1))[0 .. 3]] : undef;
        $it = $slot ? ($self->{$slot} //= $self->_capped_iter($max, $frame)) : $self->_iter($frame);
        return undef unless $it;    # limit(0)
    }

    my $query = $it->query;
    return $it->$method unless $query->{pending};

    # the iterator hands it to the collection, after its process check
    local $query->{frame} = [(caller(1))[0 .. 3]] if $query->{debug};
    return $it->$method;
}

sub _capped_iter {
    my $self = shift;
    my ($max, $frame) = @_;

    # A follow_fk() handle by the full primary key reads the row from the row cache when it is there, and from the
    # database when it is not.
    # _fk_handle() keeps the values only when they are in database form, so a key with more than one field or a type
    # is passed raw.
    my $key = $self->{+IGNORE_CACHE} ? undef : $self->{+PK_VALUES};
    if ($key) {
        my $orm   = $self->{+ORM};
        my $table = $self->{+SOURCE}->table;
        my $conn  = $orm->connection;
        my $debug = $orm->debug;
        local $debug->{caller} = $frame if $debug && !$debug->{caller};
        my $canon = $conn->_find_key($table) ? $conn->refresh_row($table, values %$key) : $conn->refresh_row($table, $key, raw => 1);
        return DBIx::QuickORM::Iterator->new(query => {rows => [$canon // ()], build => $orm->_row_builder($table, $self->_row_class_arg)}, state => $self->{+STATE});
    }

    my $limit = $self->{+LIMIT};
    return undef if defined($limit) && $limit == 0;
    $limit = $max unless defined($limit) && $limit < $max;
    return DBIx::QuickORM::Iterator->new(query => $self->_send($frame, $limit), state => $self->{+STATE});
}

sub _send {
    my $self = shift;
    my ($frame, $limit) = @_;

    my ($orm, $source, $mode, $replica) = @{$self}{+ORM, +SOURCE, +MODE, +REPLICA};
    my ($conn, $chosen) = $replica ? $self->_replica_connection : ($orm->connection);
    my %request = $self->_select_request;
    $request{+LIMIT} = $limit if defined($limit) && $conn->dialect->supports_limit;
    my @query   = ($source, $orm->sql_builder->select($source, $conn->dialect, %request));
    my $results = $self->_results;

    unless ($mode) {
        my $debug = $orm->debug;
        local $debug->{caller} = $frame if $debug && !$debug->{caller};
        my $reuse = $self->_same_sql_where && !$self->_computed && !grep { defined $self->{$_} } LIMIT(), OFFSET();
        my ($rows, $build) = $results->($reuse ? $conn->_select_reused(@query) : $conn->select(@query));
        return {rows => $rows, build => $build};
    }

    # An aside or forked query reads on another connection, so its rows lack the transaction's uncommitted writes. Inside
    # a transaction it may run only when the handle skips the row cache, so those rows never reach the cache. A replica
    # query follows this rule in every mode, and _replica_connection() has already checked whether it may start.
    my $guard = ($mode ne 'async' || $replica) && !($self->{+NO_CACHE} // $replica);
    croak "$mode() cannot start a query while a transaction is open. Call no_cache() on the handle first, or start the query before the transaction or after it ends"
        if $guard && !$replica && @{$conn->txns};

    my @like = $chosen ? (connector => $chosen->{connector}, slot => $chosen, node => $chosen) : ();
    my $pending =
          $mode eq 'async' ? $conn->select(@query, async => 1)
        : $mode eq 'aside' ? $self->_aside($conn, \@like, @query)
        :                    $self->_forked($conn, \@like, @query);
    my $collect = $pending->{collect};
    my $blocked = $guard ? sub { @{$orm->connection->txns} ? "This $mode() query cannot be read while a transaction is open. Read it after the transaction ends, or start it from a handle with no_cache()" : undef } : undef;
    # The iterator passes its reader's frame, so the rows from the result are attributed to that call.
    my $take = sub {
        my $debug = $orm->debug;    # $orm, not the handle, so the handle's pending query makes no cycle
        local $debug->{caller} = $_[0] if $debug && !$debug->{caller};
        return $results->($collect->());
    };
    return {pending => {%$pending, collect => $take, blocked => $blocked}, debug => $orm->debug};
}

# Called straight from the public method, so caller(1) is the user's call, and a refusal croaks there.
sub _primitive {
    my $self = shift;
    my ($method, $arg, @args) = @_;
    my @changes = $method eq 'update_row' ? (shift @args) : ();
    my $orm     = $self->{+ORM};
    my $frame   = $orm->debug ? [(caller(1))[0 .. 3]] : [(caller(1))[0 .. 2]];
    my $table   = $self->_row_table($method);
    $arg = $orm->_key_source($table, $arg) if $method eq 'refresh_row';
    return $orm->_primitive([$frame, $method], $method, $table, $arg, @changes, $self->_row_class_arg, ($method eq 'refresh_row' ? () : $self->_read_back_arg), @args);
}

# The handle's read_back mode as an option of a write. An option given to the call comes after it, and wins.
sub _read_back_arg { exists($_[0]->{+READ_BACK}) ? (read_back => $_[0]->{+READ_BACK}) : () }

sub _modify {
    my $self = shift;
    my ($method, $key, @args) = @_;
    return $self->{$key} unless @args;
    croak "$method() takes one argument" if @args > 1;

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
    my ($frame, $method, $table, %opts) = @_;
    my $type = $method eq 'left_join' ? 'left' : 'inner';

    my @unknown = sort grep { !m/^(?:as|from|link|via)\z/ } keys %opts;
    croak "Unknown argument(s) to a join: " . CORE::join(', ' => @unknown) if @unknown;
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

    my $link = $orm->_link_for($frame, $map, $source->component_table($opts{from}), $table, {link => delete $opts{link}, via => delete $opts{via}});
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
    return "The $name dialect has no async queries, so $mode() cannot run"                     if $mode ne 'forked' && !$dialect->supports_async;
    return "No second connection can reach this $name database, so $mode() cannot run"         if $mode ne 'async'  && !$dialect->supports_second_connection($conn->dbh);
    return "This ORM was given a 'dbh', so it cannot open the second connection $mode() needs" if $mode ne 'async'  && !$self->{+ORM}->_can_connect;

    if ($mode ne 'async' && (my $temp = $self->_temp_source)) {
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
    croak "$method() got unknown option(s): " . CORE::join(', ' => @bad) if @bad;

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

sub _temp_row_class { exists($_[0]->{+ROW_CLASS}) ? (row_class => $_[0]->{+ROW_CLASS}) : () }

sub _temp_source {
    my $self   = shift;
    my $source = $self->{+SOURCE};
    return $source->table if $source->isa('DBIx::QuickORM::Source::Table::Temp');    # even after its connection closed

    # A join keeps the map it was built with, which still lists its temporary tables after their connection closed.
    my $map    = $source->isa('DBIx::QuickORM::Source::Join') ? $source->db_map : $self->{+ORM}->db_map;
    my @tables = $source->isa('DBIx::QuickORM::Source::Join') ? $source->tables : ($source->table);
    for my $table (grep { defined } @tables) {
        my $t = $map->table_ref($table);
        return $table if $t && $t->{temp};
    }
    return undef;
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

    return sub { ($_[0], $orm->_row_builder(undef, @build)) }
        if exists $self->{+ROW_CLASS};
    return sub { ($_[0], undef) }
        unless defined $orm->_row_class($source->table);

    # When new() and init() are still those defined by AggregateRow and no init hooks are set, rows are blessed
    # directly. init() only checks arguments, and those are known to be good here.
    my $columns = $self->_columns;
    my $class   = 'DBIx::QuickORM::AggregateRow';
    return sub { ($_[0], sub { $class->new(orm => $orm, source => $source, columns => $columns, row_data => $_[0]) }) }
        unless $class->_bless_ok;
    return sub { ($_[0], sub { bless({orm => $orm, source => $source, columns => $columns, row_data => $_[0]}, $class) }) };
}

sub _select_request {
    my $self   = shift;
    my $source = $self->{+SOURCE};

    my $given = $self->{+FIELDS};
    if ($self->_computed) {
        my $columns = $self->_columns;
        $given = {map { ($_ => $columns->{$_}->{expr}) } keys %$columns};
    }

    my %request = (fields => $source->select_fields($given), map { ($_ => $self->{$_}) } ORDER_BY(), LIMIT(), OFFSET(), GROUP_BY(), HAVING());
    my @where   = $self->_where_request;
    # HAVING is built by the same where builder, so it needs arrays_as even when there is no where().
    push @where => (arrays_as => $self->{+ARRAYS_AS} // $self->{+ORM}->arrays_as) if !@where && defined $request{+HAVING};
    return (@where, map { defined($request{$_}) ? ($_ => $request{$_}) : () } keys %request);
}

sub _where_request {
    my $self  = shift;
    my $where = $self->{+WHERE};
    return () unless defined $where;
    return (where => $where, where_builders => $self->{+WHERE_BUILDERS} // $self->{+ORM}->where_builders, arrays_as => $self->{+ARRAYS_AS} // $self->{+ORM}->arrays_as);
}

# The handle's SELECT, for another handle's where(). Its binds are deflated here, through this handle's own fields,
# and handed on tied to no field, so the outer query sends them as they are. Listed fields are selected without the
# primary key, which only row building needs.
sub _subquery {
    my $self = shift;
    my ($orm, $source) = @{$self}{+ORM, +SOURCE};
    my $conn    = $orm->connection;
    my %request = $self->_select_request;
    $request{fields} = $self->{+FIELDS} if ref($self->{+FIELDS}) eq 'ARRAY';
    my ($sql, $binds) = $orm->sql_builder->select($source, $conn->dialect, %request);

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

# True when the where puts no values in the SQL text, so each statement can be prepared once and reused. When a
# value is undef, the where gets IS NULL in place of a bind, so the SQL changes with which fields are undef, never
# with their values.
# Raw strings, sql(), IN lists, and a query source's own SQL can hold values in their text, and each would add
# another statement to the cache. The handle's own limit and offset are written into the SQL, so _send() checks them.
sub _same_sql_where {
    my $self = shift;
    return 0 if $self->{+SOURCE}->isa('DBIx::QuickORM::Source::Query');
    my $where = $self->{+WHERE};
    return 1 unless defined $where;
    return DBIx::QuickORM::WhereBuilder::Simple->can_build_where($where);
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
    croak "Unknown key(s) in column '$name': " . CORE::join(', ' => @unknown) if @unknown;
    croak "The computed field '$name' needs exactly one of 'sql' or 'agg'" unless exists($spec->{sql}) xor exists($spec->{agg});

    my %column;
    if (exists $spec->{sql}) {
        croak "'sql' in column '$name' must be an sql() marker" unless is_sql($spec->{sql});
        $column{expr} = $spec->{sql};
    }
    else {
        my $agg = $spec->{agg};
        my ($func, $field) = ref($agg) eq 'ARRAY' && @$agg == 2 ? @$agg : ();
        croak "'agg' in column '$name' must be [func, field]" unless $self->_is_name($func) && $self->_is_name($field);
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
        my $type = $column{orm_type} = $self->{+ORM}->require_type($spec->{type}, 'type');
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
    my $record = $records->{$field} or croak "The computed field '$name' names '$field', which is not a field of the handle's source";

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
    croak "'fk' in column '$name' must be a table, [table, field], or {table => field}" unless $ok && !grep { !$self->_is_name($_) } @parts;

    my ($table, $field) = @parts;
    my $t = $self->{+ORM}->db_map->table_ref($table) or croak "'fk' in column '$name' names the table '$table', which is not in the database map";
    unless (defined $field) {
        my $pk = $t->{pk};
        croak "'fk' in column '$name' names the table '$table', whose primary key is not a single field" unless $pk && @$pk == 1;
        $field = $pk->[0];
    }
    croak "'fk' in column '$name' names '$table.$field', which is not a field" unless $t->{fields}->{$field};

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

sub _row {
    my $self = shift;
    my ($data) = @_;
    return $self->{+ORM}->_row($self->{+SOURCE}->table, $data, $self->_row_class_arg);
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
# in, or the handle's choice by default. Its error and warnings are raised here, so Carp names the line in the caller's
# code.
sub _pick_replica {
    my $self = shift;
    my ($choice) = @_;
    my ($conn, $replica, $error, @warnings) = $self->{+ORM}->_replica_connection($choice // $self->{+REPLICA});
    carp $_ for @warnings;
    if (defined $error) {
        # An error object, or text that already ends in a newline, is rethrown as it is. Other text gets the caller's line.
        die $error if ref($error) || $error =~ m/\n\z/;
        croak $error;
    }
    return ($conn, $replica);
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

    # The main connection checks the key and holds the row cache. Only the query reads the replica.
    my $orm   = $self->{+ORM};
    my $conn  = $orm->connection;
    my $given = blessed($pk) && $pk->can('row_data') ? $pk->row_data : ref($pk) eq 'HASH' ? $pk : undef;
    $conn->_refuse_blocked(fetch => $table, $given, 1) if $given && DBIx::QuickORM::RowState->blocked($given);
    my $key = $conn->_pk_values($table, $pk);

    if ($cache) {
        # A cached row missing a default field is a miss when the database may be read.
        my $canon = $conn->lookup->lookup($table, $conn->_plain($key));
        return $self->_row({%$canon}) if $canon && (!$db || !grep { !exists $canon->{$_} } @{$conn->_default_fields($table)});
    }
    return undef unless $db;

    my %class = exists($self->{+ROW_CLASS}) ? (row_class => $self->{+ROW_CLASS}) : ();
    my $h     = ref($self)->new(orm => $orm, source => $self->{+SOURCE}, replica => $self->{+REPLICA}, no_cache => 1, where => {map { ($_ => raw($key->{$_})) } keys %$key}, %class);
    return $h->one;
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
