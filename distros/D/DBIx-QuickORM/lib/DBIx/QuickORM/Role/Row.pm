package DBIx::QuickORM::Role::Row;
use strict;
use warnings;

our $VERSION = '0.000037';

use Carp qw/croak/;
use Hash::Util::FieldHash qw/fieldhash/;

use DBIx::QuickORM::RowState();

use Role::Tiny;

requires qw/orm table row_data set_row_data qorm_table/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::Row - The methods of a row object.

=head1 DESCRIPTION

The role that gives a row its methods, to read its fields, write it, and follow
its foreign keys. L<DBIx::QuickORM::Row>, the default row class, is this role
and nothing more. Any class with the methods under L</"REQUIRED METHODS"> can
consume it, however it stores them.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $ann = $orm->insert(users => {name => 'Ann', prefs => {theme => 'dark'}});

    my $name  = $ann->field('name');
    my $theme = $ann->field('prefs')->{theme};    # inflated from JSON to Perl data
    my $json  = $ann->raw_field('prefs');         # the JSON text

    $ann->update({email => 'ann@example.com'});

    my $post  = $ann->insert_fk('posts', {title => 'Hello'});
    my @posts = $ann->follow_fk('posts')->all;

    $post->delete;

A row class of your own consumes the role:

    package My::Row;
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Row';

    # field() returns raw values. inflated_field() still inflates.
    sub field  { my $self = shift; $self->raw_field(@_) }
    sub fields { my $self = shift; $self->raw_fields(@_) }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        row_class   => 'My::Row',
    );

    my $bob   = $orm->insert(users => {name => 'Bob', prefs => {theme => 'dark'}});
    my $text  = $bob->field('prefs');             # the JSON text
    my $prefs = $bob->inflated_field('prefs');    # {theme => 'dark'}

B<NOTES:>

=over 4

=item 1.

Rows have no setters. A row in the database changes only through C<update()>, C<cas_update()>, and C<delete()>.

=item 2.

Changing a value read from a row never changes the row or the next read.

=item 3.

If you read a field the row did not fetch, the row fetches it from the database. In a loop, that runs one query per row.

=item 4.

If the row has no table (a row of an SQL query), it returns its values as they are. It does not check field names, inflate values, or fetch missing fields.

=item 5.

A row class may override C<_inflation_cache()> and C<_inflated_value()>. These two methods are the supported override points of the inflation cache.

=back

For more details see L<DBIx::QuickORM::Manual::RowClasses>.

=head1 ATTRIBUTES AND METHODS

The role provides the methods below. The methods a row class must provide are
under L</"REQUIRED METHODS">.

=cut

# Inside-out, keyed by row object: {data => the row data the values came from, values => {field => inflated}}.
fieldhash my %CACHE;

=pod

=over 4

=item $value = $row->field($name)

=item @values = $row->fields(@names)

=item @values = $row->fields(\@names)

Returns field values, inflated through each field's type. These call
C<inflated_field()> and C<inflated_fields()> unless a row class overrides them.

B<Arguments:>

=over 4

=item 1.

$name - Required: A field of the row's table.

=back

    my $name  = $user->field('name');
    my $prefs = $user->field('prefs');                       # {theme => 'dark'}
    my $year  = $user->field('created')->datetime_ref->year;

    my ($nick, $email) = $user->fields('name', 'email');
    my @both           = $user->fields(['name', 'email']);

B<NOTES:>

=over 4

=item 1.

If the row did not fetch a field, the first read fetches it. One query fetches every missing field asked for.

=item 2.

Croaks if the table does not have the field.

=back

=back

=cut

=pod

=over 4

=item \%record = $row->qorm_table_record

Returns the map record of the row's table, as it was when the row was built.
Returns undef if the row has no table.

    my $pk     = $post->qorm_table_record->{pk};        # ['id']
    my $fields = $post->qorm_table_record->{fields};    # name to field record

B<NOTES:>

=over 4

=item 1.

If the row comes from a temporary table, it keeps its record after the table is dropped or its name is reused.

=item 2.

It reads the record through C<qorm_table()>, which the row class provides.

=back

=back

=cut

sub qorm_table_record {
    my $t = $_[0]->qorm_table;
    return ref($t) ? $t->() : undef;
}

# The field records the row reads through: its own table's, or the map's for a row built without one. ref(), not
# truth: a map table's bool overload is a sub call.
sub _qorm_fields {
    my $t = $_[0]->qorm_table;
    return ref($t) ? $t->()->{fields} : $_[0]->orm->_table_fields($_[1]);
}

# Classes whose field() may skip inflated_field: they keep the role's inflated_field and _inflated_value.
my %DIRECT;

sub _direct_field {
    my $class = ref($_[0]) || $_[0];
    return $DIRECT{$class} //= ($class->can('inflated_field') == \&inflated_field && $class->can('_inflated_value') == \&_inflated_value) ? 1 : 0;
}

# A present field is read from the row data, through _inflated_value only when typed. Anything else (no table, an
# unknown or missing field) goes through inflated_field.
sub field {
    my $self = shift;
    return $self->inflated_field(@_) unless $DIRECT{ref $self} // $self->_direct_field;

    my ($name) = @_;
    my $data = $self->row_data;

    # Inlined _qorm_fields: a row built with its table's map record (so with a table) reads the record directly.
    my $t     = $self->qorm_table;
    my $field = ref($t) ? $t->()->{fields}->{$name} : do { my $table = $self->table; defined($table) ? $self->orm->_table_fields($table)->{$name} : undef };
    return $self->inflated_field($name) unless $field && exists $data->{$name};

    return $data->{$name} unless $field->{orm_type};
    return $self->_inflated_value($name, $field);
}

sub fields { my $self = shift; $self->inflated_fields(@_) }

=pod

=over 4

=item $value = $row->inflated_field($name)

=item @values = $row->inflated_fields(@names)

=item @values = $row->inflated_fields(\@names)

Returns field values, inflated through each field's type, even when a row class
makes C<field()> return something else.

B<Arguments:>

=over 4

=item 1.

$name - Required: A field of the row's table.

=back

    my $prefs = $user->inflated_field('prefs');    # {theme => 'dark'}
    $prefs->{theme} = 'light';                     # changes only your copy, the row still holds dark

    my ($name, $settings) = $user->inflated_fields('name', 'prefs');

B<NOTES:>

=over 4

=item 1.

Both NULL and a JSON C<null> are returned as undef.

=item 2.

If C<vivify()> built the row, a field it was not given reads as undef.

=item 3.

Croaks if the table does not have the field, or if a missing field cannot be fetched.

=back

=back

=cut

# One field-record lookup. It calls _fetch_missing (which croaks for an unknown field) only when a field is unknown or missing.
sub inflated_field {
    my $self = shift;
    my ($name) = @_;

    my $table = $self->table;
    return $self->row_data->{$name} unless defined $table;

    my $field = $self->_qorm_fields($table)->{$name};
    $self->_fetch_missing($name) unless $field && exists $self->row_data->{$name};
    return $self->_inflated_value($name, $field);
}

sub inflated_fields {
    my $self  = shift;
    my @names = ref($_[0]) eq 'ARRAY' ? @{$_[0]} : @_;

    my $table = $self->table;
    return @{$self->row_data}{@names} unless defined $table;

    my $fields = $self->_qorm_fields($table);
    my $data   = $self->row_data;
    $self->_fetch_missing(@names) if grep { !$fields->{$_} || !exists $data->{$_} } @names;
    return map                            { $self->_inflated_value($_, $fields->{$_}) } @names;
}

=pod

=over 4

=item $raw = $row->raw_field($name)

=item @raw = $row->raw_fields(@names)

=item @raw = $row->raw_fields(\@names)

Returns field values as the database returned them, never inflated.

B<Arguments:>

=over 4

=item 1.

$name - Required: A field of the row's table.

=back

    my $json        = $user->raw_field('prefs');           # the JSON text
    my ($id, $when) = $user->raw_fields('id', 'created');  # $when is the timestamp text

B<NOTES:>

=over 4

=item 1.

As with C<inflated_field()>, it fetches missing fields and croaks if a field is unknown.

=back

=back

=cut

sub raw_field {
    my $self = shift;
    my ($name) = @_;
    return ($self->raw_fields($name))[0];
}

# Like inflated_fields, it calls _fetch_missing (which croaks for an unknown field) only when a field is unknown or missing.
sub raw_fields {
    my $self  = shift;
    my @names = ref($_[0]) eq 'ARRAY' ? @{$_[0]} : @_;

    my $table = $self->table;
    if (defined $table) {
        my $fields = $self->_qorm_fields($table);
        my $data   = $self->row_data;
        $self->_fetch_missing(@names) if grep { !$fields->{$_} || !exists $data->{$_} } @names;
    }
    return @{$self->row_data}{@names};
}

=pod

=over 4

=item \%pk = $row->pk

Returns the row's primary key fields and their values.

    my $pk = $user->pk;    # {id => 1}

B<NOTES:>

=over 4

=item 1.

Returns undef if the row has no table, or its table has no primary key.

=back

=back

=cut

sub pk {
    my $self  = shift;
    my $table = $self->table // return undef;
    my $t     = $self->qorm_table;
    my $pk    = (ref($t) ? $t->()->{pk} : $self->orm->db_map->pk($table)) or return undef;
    my $data  = $self->row_data;
    return {map { $_ => $data->{$_} } @$pk};
}

=pod

=over 4

=item $row = $row->update(\%changes)

=item $row = $row->update(\%changes, cas => \@fields)

=item $row = $row->update(\%changes, %opts)

Writes the changes to the database and takes the new row data. Returns the
row, or undef when no row matched.

B<Arguments:>

=over 4

=item 1.

\%changes - Required: Field names and their new values, in Perl form.

=back

=over 4

=item * enforce_canon => $bool - Optional: Pass 0 to write a row that is not canonical.

=item * cas => \@fields - Optional: Write only if these fields still hold what the row read.

=item * auto_cas => $bool - Optional: Write only if each changed field still holds what the row read.

=item * load => $bool - Optional: When true, call C<load()> after the write to fetch the default fields that the row does not hold.

=item * load => \@fields - Optional: After the write, call C<load()> to fetch the fields listed that the row does not hold. With an empty list, nothing is loaded. C<update()> croaks before the write on a field that the table lacks, or on any other kind of reference.

=back

    $user->update({name => 'Ann Smith'});

On MySQL and MariaDB, an update leaves only the primary key in the row data, so
the row no longer holds the fields the update changed, for example when you send
it on as JSON. With C<load> the row holds those fields again. On a database with
RETURNING, C<load> is effectively a no-op, since no additional query is needed to
fetch the fields.

    $user->update({name => 'Ann Lee'}, load => 1);

For a compare-and-swap, the update writes only if the database still holds what
this row read. On a conflict it returns undef and leaves the row as it was.

    my $ok = $user->update({name => 'Ann Jones'}, cas => ['email']);
    $ok = $user->update({email => 'ann@example.org'}, auto_cas => 1);

B<NOTES:>

=over 4

=item 1.

Croaks if the row is not canonical, unless given C<< enforce_canon => 0 >>. Use C<cas_update()> for such a row.

=item 2.

C<cas> compares with C<=>, which does not suit floats or JSON.

=item 3.

Croaks if the row is not in the database, or has no usable primary key.

=back

=back

=cut

sub update {
    my $self = shift;
    my ($changes, %params) = @_;
    croak "update() needs a hashref of changes" unless ref($changes) eq 'HASH';
    croak "update() always returns the row. Call update_row() on the ORM for row data" if exists $params{data};
    croak "update() always returns the row itself, so it takes no row_class"           if exists $params{row_class};

    $self->_require_in_db('update');
    my $table = $self->_require_pk('update');
    my $load  = $self->_load_option(update => delete $params{load});
    my $orm   = $self->orm;
    my $debug = $orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    my $row = $orm->update_row($table, $self, $orm->connection->deflate($table, $changes), %params, raw => 1);
    $row->load(@$load) if $row && $load;
    return $row;
}

=pod

=over 4

=item $row = $row->cas_update(\%changes)

=item $row = $row->cas_update(\%changes, cas => \@fields)

=item $row = $row->cas_update(\%changes, load => 1)

Writes the changes only if the database still holds the row's values for
the changed fields, or for the C<cas> fields. Returns the row, or undef on a
conflict, leaving the row as it was.

B<Arguments:>

=over 4

=item 1.

\%changes - Required: Field names and their new values, in Perl form.

=back

=over 4

=item * cas => \@fields - Optional: The fields to compare, in place of the changed ones.

=item * load => $bool - Optional: When true, call C<load()> after a successful write, as C<update()> does. Nothing is loaded on a conflict.

=item * load => \@fields - Optional: After a successful write, call C<load()> for the fields listed, as C<update()> does. Nothing is loaded on a conflict. C<cas_update()> croaks before the write on a field that the table lacks, or on any other kind of reference.

=back

The row need not be canonical, so C<cas_update()> can write a row read before a
transaction began, where C<update()> croaks.

    my $ann = $orm->find(users => $id);

    $orm->txn(sub {
        $ann->cas_update({name => 'Ann B'}) or die "Ann changed since we read her\n";
    });

JSON cannot be compared, so compare another field:

    my $saved = $ann->cas_update({prefs => {theme => 'light'}}, cas => ['name']);

B<NOTES:>

=over 4

=item 1.

C<cas_update()> compares with C<=>, which does not suit floats or JSON.

=item 2.

On MySQL and MariaDB, a successful write leaves only the primary key in the row data. Before another C<cas_update()>, call C<refresh()>, or pass C<< load => 1 >> to this one.

=item 3.

If the row did not fetch a compared field, read that field first.

=item 4.

Croaks if the row is not in the database, has no usable primary key, or is given an empty C<cas> list.

=back

=back

=cut

sub cas_update {
    my $self = shift;
    my ($changes, @args) = @_;
    croak "cas_update() needs a hashref of changes" unless ref($changes) eq 'HASH';
    croak "Odd number of options to cas_update()" if @args % 2;
    my %params = @args;
    croak "cas_update() takes only the 'cas' and 'load' options" if grep { $_ ne 'cas' && $_ ne 'load' } keys %params;

    $self->_require_in_db('cas_update');
    my $table = $self->_require_pk('cas_update');
    my $load  = $self->_load_option(cas_update => delete $params{load});
    my $orm   = $self->orm;
    my $debug = $orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    my $row = $orm->cas_update($table, $self, $changes, %params);
    $row->load(@$load) if $row && $load;
    return $row;
}

=pod

=over 4

=item $count = $row->delete

=item $count = $row->delete(enforce_canon => $bool)

Deletes the row and marks it deleted. Returns how many rows the database
deleted, 1 or 0.

B<Arguments:>

=over 4

=item * enforce_canon => $bool - Optional: Pass 0 to delete a row that is not canonical.

=back

    my $count = $post->delete;           # 1
    my $gone  = $post->was_deleted;      # 1

A row read around the cache is not canonical, so C<delete()> without options croaks:

    my $copy = $orm->handle('posts')->no_cache->where({id => $post_id})->only;
    $copy->delete(enforce_canon => 0);

B<NOTES:>

=over 4

=item 1.

Every row holding the same row data is marked deleted too.

=item 2.

Croaks if the row is not in the database, or has no usable primary key.

=back

=back

=cut

sub delete {
    my $self = shift;
    my (%params) = @_;
    $self->_require_in_db('delete');
    my $table = $self->_require_pk('delete');
    my $debug = $self->orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $self->orm->connection->delete_row($table, $self->row_data, %params, raw => 1);
}

=pod

=over 4

=item $row = $row->refresh

Reads the row again from the database and takes the new row data. Returns the
row.

    $user->refresh;

B<NOTES:>

=over 4

=item 1.

If the row is gone from the database, marks it deleted and croaks.

=item 2.

Croaks if the row is not in the database, or has no usable primary key.

=back

=back

=cut

sub refresh {
    my $self = shift;
    croak "refresh() takes no arguments" if @_;

    $self->_require_in_db('refresh');
    my $table = $self->_require_pk('refresh');
    my $debug = $self->orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $self->orm->refresh_row($table, $self, cache => 0, raw => 1) // croak "The row is no longer in the table '$table'";
}

=pod

=over 4

=item $row = $row->load

=item $row = $row->load(@fields)

Fetches the default fields, or the fields listed, that the row does not hold,
in one query. When the row holds them all, no query is made and its values
stay as they are. When a query is made for a canonical row, it reads the
fields the row holds again too, so they take the database's current values.
Returns the row.

The default fields are the fields that are not omitted. An omitted field loads
only when it is listed.

    $user->load;             # every missing field that is not omitted
    $user->load('prefs');    # a field that the row lacks, omitted or not

B<NOTES:>

=over 4

=item 1.

Croaks if a listed field is not in the table.

=item 2.

Croaks if the row is gone from the database, after marking a canonical row as deleted.

=item 3.

Croaks if the row is not in the database, or has no usable primary key.

=item 4.

With no fields given, the default fields come from the database map, not from
the row's own table record. For a row of a temp table that was dropped, or
created again with other columns, a bare C<load()> may load nothing or croak.

=back

=back

=cut

sub load {
    my $self = shift;

    $self->_require_in_db('load');
    my $table = $self->_require_pk('load');
    $self->_fetch_missing(@_ ? @_ : @{$self->orm->connection->_default_fields($table)});
    return $self;
}

=pod

=over 4

=item $bool = $row->is_canon

Returns true when the row data is the ORM's canonical copy of the row.

    $user->refresh unless $user->is_canon;

B<NOTES:>

=over 4

=item 1.

Returns false if the row is not in the database.

=item 2.

Croaks if the row is in the database but has no usable primary key.

=back

=back

=cut

sub is_canon {
    my $self = shift;
    return 0 unless $self->is_in_db;
    my $table = $self->_require_pk('is_canon');
    return $self->orm->connection->is_canon($table, $self->row_data);
}

=pod

=over 4

=item $status = $row->canon_status

Returns undef while the row is canonical. Otherwise it returns a hashref saying why not.

    my $why = $user->canon_status;    # {cause => 'replaced', by => [$pkg, $file, $line, $sub]}

B<NOTES:>

=over 4

=item 1.

C<by> (or C<last_clear>) is set only on an ORM built with C<< debug => 1 >>.

=item 2.

L<DBIx::QuickORM> lists the causes under C<canon_status()>.

=item 3.

Croaks if the row has no table.

=back

=back

=cut

sub canon_status {
    my $self = shift;
    return $self->orm->canon_status($self->_require_table('canon_status'), $self);
}

=pod

=over 4

=item $bool = $row->is_in_db

=item $bool = $row->was_deleted

C<is_in_db()> returns true unless C<vivify()> built the row and it was not
inserted, or the row was marked deleted. C<was_deleted()> returns true when the
row was marked deleted.

    my $draft = $orm->vivify(users => {name => 'Draft'});
    my $in_db = $draft->is_in_db;    # 0

    my $gone = $post->was_deleted;    # 0
    $post->delete;
    $gone = $post->was_deleted;       # 1

A bulk delete marks the rows it deletes only when given C<mark_deleted>:

    $orm->handle('posts')->where({views => 0})->delete(mark_deleted => 1);

B<NOTES:>

=over 4

=item 1.

Both report what this ORM last saw, and never check the database. C<refresh()> checks the database.

=item 2.

C<delete()> on a row, C<delete_row()>, and a C<refresh()> or C<find()> that finds nothing all mark a row deleted.

=item 3.

If the transaction that inserted or deleted the row rolls back, both methods report the state from before it.

=back

=back

=cut

sub is_in_db { DBIx::QuickORM::RowState->state($_[0]->row_data) ? 0 : 1 }

sub was_deleted {
    my $state = DBIx::QuickORM::RowState->state($_[0]->row_data) // '';
    return $state eq 'deleted' ? 1 : 0;
}

=pod

=over 4

=item $row = $row->insert

Inserts a row that is not in the database and takes the new row data. Returns
the row.

    my $draft = $orm->vivify(users => {name => 'Draft'});
    $draft->insert;

    my $new_id = $draft->field('id');    # filled in by the database

B<NOTES:>

=over 4

=item 1.

Croaks if the row has no table, or is already in the database.

=back

=back

=cut

sub insert {
    my $self = shift;
    croak "insert() takes no arguments" if @_;
    my $table = $self->_require_table('insert');
    croak "Cannot insert a row that is already in the database (table '$table')" if $self->is_in_db;
    my $debug = $self->orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->set_row_data($self->orm->insert($table => $self->row_data, data => 1, canonical => 1, raw => 1));
    return $self;
}

=pod

=over 4

=item $row = $row->modify(\%changes)

Changes the fields of a row that is not in the database yet. Nothing is
written until you call C<insert()>. Returns the row.

B<Arguments:>

=over 4

=item 1.

\%changes - Required: Field names and their new values, in Perl form.

=back

    my $draft = $orm->vivify(users => {name => 'Draft'});
    $draft->modify({email => 'draft@example.com'});    # nothing written yet
    $draft->insert;

B<NOTES:>

=over 4

=item 1.

Croaks if the row is in the database. Use C<update()> for such a row.

=item 2.

Croaks if the table does not have a given field, or if the row has no table.

=back

=back

=cut

sub modify {
    my $self = shift;
    my ($changes) = @_;
    croak "modify() needs a hashref of changes" unless ref($changes) eq 'HASH';
    my $table = $self->_require_table('modify');
    croak "Cannot modify a row that is in the database. Use update()" if $self->is_in_db;

    my $old = $self->row_data;
    my $new = {%$old, %{$self->orm->connection->deflate($table, $changes)}};
    DBIx::QuickORM::RowState->copy($old, $new);
    $self->set_row_data($new);
    return $self;
}

=pod

=over 4

=item $h = $row->follow_fk($other_table)

=item $h = $row->follow_fk($other_table, link => \%link)

=item $h = $row->follow_fk($other_table, via => \%via)

Returns a handle (L<DBIx::QuickORM::Handle>) on the rows of C<$other_table>
that a foreign key links to this row. These are the row it points at, or the
rows pointing at it.

B<Arguments:>

=over 4

=item 1.

$other_table - Required: The table to follow to.

=back

=over 4

=item * link => \%link - Optional: Which foreign key to follow, as C<< {this row's field => the other row's field} >>.

=item * via => \%via - Optional: Follow fields that no foreign key declares, in the same form.

=back

    my $author = $post->follow_fk('users')->only;    # the user posts.user_id points at
    my @posts  = $author->follow_fk('posts')->all;   # the posts pointing at this user

    my @busy = $author->follow_fk('posts')->and({views => {'>' => 100}})->all;

C<link> picks the direction when a table points at itself.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $referrer = $user->follow_fk('users', link => {referred_by => 'id'})->only;    # who referred this user
    my @referred = $user->follow_fk('users', link => {id => 'referred_by'})->all;     # whom this user referred

C<via> follows a link the database does not declare.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $commenter = $comment->follow_fk('users', via => {user_id => 'id'})->only;

B<NOTES:>

=over 4

=item 1.

Without C<link> or C<via> there must be exactly one foreign key between the two tables.

=item 2.

Narrow the handle with C<and()>. C<where()> would replace the link.

=item 3.

If the link field is NULL, the handle finds no rows.

=item 4.

Croaks if the row has no table.

=back

For more details see L<DBIx::QuickORM::Manual::ForeignKeys>.

=back

=cut

sub follow_fk {
    my $self = shift;
    my ($other, %params) = @_;
    my $table = $self->table;
    croak "Cannot follow a foreign key from a row with no table" unless defined $table;
    return $self->orm->_follow_fk($self->orm->debug ? [(caller(0))[0 .. 3]] : [caller], $table, $self, $other, %params);
}

=pod

=over 4

=item $new = $row->insert_fk($other_table, \%fields)

=item \@new = $row->insert_many_fk($other_table, \%fields, ...)

=item $new = $row->insert_fk($other_table, %opts, \%fields)

Inserts rows into C<$other_table> that point at this row, with their foreign
key fields filled in from it. C<insert_fk()> returns the new row, and
C<insert_many_fk()> returns an arrayref of the new rows.

B<Arguments:>

=over 4

=item 1.

$other_table - Required: The table to insert into.

=item 2.

\%fields - Required: The new row's fields, without the link fields.

=back

=over 4

=item * link => \%link - Optional: Which foreign key to fill, as for C<follow_fk()>.

=item * via => \%via - Optional: Fields that no foreign key declares, as for C<follow_fk()>.

=back

    my $post  = $user->insert_fk('posts', {title => 'One'});    # user_id is filled in
    my $posts = $user->insert_many_fk('posts', {title => 'A'}, {title => 'B'});

    my $linked = $user->insert_fk('posts', link => {id => 'user_id'}, {title => 'Linked'});

B<NOTES:>

=over 4

=item 1.

The other options are those of C<insert()> and C<insert_many()> on the ORM.

=item 2.

Croaks if the fields set a link field, or if the row has no table.

=back

=back

=cut

sub insert_fk {
    my $self  = shift;
    my $table = $self->table;
    croak "Cannot insert rows linked to a row with no table" unless defined $table;
    return $self->orm->_insert_fk($self->orm->debug ? [(caller(0))[0 .. 3]] : [caller], insert => $table, $self, @_);
}

sub insert_many_fk {
    my $self  = shift;
    my $table = $self->table;
    croak "Cannot insert rows linked to a row with no table" unless defined $table;
    return $self->orm->_insert_fk($self->orm->debug ? [(caller(0))[0 .. 3]] : [caller], insert_many => $table, $self, @_);
}

=pod

=over 4

=item \%json = $row->TO_JSON

Returns a hashref of the fields the row has loaded and their values, ready for
a JSON encoder. Values are the raw values, as C<raw_field()> returns them,
except for typed fields. For a typed field, the value is what C<TO_JSON()> on
the field's type returns for the raw value. See each type for what
C<TO_JSON()> on that type returns.

    use JSON::PP;

    my $ann  = $orm->insert(users => {name => 'Ann', prefs => {theme => 'dark'}});
    my $data = $ann->TO_JSON;    # {id => 1, name => 'Ann', prefs => {theme => 'dark'}, created => '2024-02-03T04:05:06Z', ...}
    my $text = JSON::PP->new->convert_blessed->encode($ann);    # calls TO_JSON()

B<NOTES:>

=over 4

=item 1.

Fields the row has not loaded, such as omitted ones, are left out. C<TO_JSON()> never fetches them.

=item 2.

NULL is undef.

=item 3.

C<TO_JSON()> calls C<< $type->TO_JSON(\%field, $conn, $raw) >> for each typed field that is not NULL (L<DBIx::QuickORM::Role::Type>). If a value was set on the row but not yet written, the type receives it in the form the row will write.

=item 4.

With the built-in types, a UUID becomes its text, a Boolean becomes C<JSON::PP::true> or C<JSON::PP::false>, a JSON field becomes its data, and a DateTime becomes ISO 8601 text (see L<DBIx::QuickORM::Type::DateTime>).

=item 5.

If the row has no table, the hashref has its raw values. An aggregate row is the exception: the types of its columns convert its typed values (L<DBIx::QuickORM::AggregateRow>).

=item 6.

Override C<TO_JSON()> in a row class for another form.

=back

=back

=cut

sub TO_JSON {
    my $self    = shift;
    my $data    = $self->row_data;
    my $records = $self->_field_records;

    my ($conn, %json);
    for my $name (keys %$data) {
        my $raw    = $data->{$name};
        my $record = defined($raw) && $records ? $records->{$name}   : undef;
        my $type   = $record                   ? $record->{orm_type} : undef;
        $json{$name} = $type ? $type->TO_JSON($record, $conn //= $self->orm->connection, $raw) : $raw;
    }

    return \%json;
}

=pod

=over 4

=item $bool = $class->fast_bless

Returns true when the ORM may build rows of the class by blessing
C<< {orm => $orm, table => $table, row_data => \%data, qorm_table => $table_obj} >>,
skipping C<new()>.
The role returns false, and L<DBIx::QuickORM::Row> overrides it.

    my $fast = My::Row->fast_bless;    # 0

B<NOTES:>

=over 4

=item 1.

Each ORM calls C<fast_bless()> once per row class.

=back

=back

=cut

sub fast_bless { 0 }

# The field records of the row's fields, or undef if the row has no table.
sub _field_records {
    my $self  = shift;
    my $table = $self->table;
    return defined($table) ? $self->_qorm_fields($table) : undef;
}

sub _require_pk {
    my $self = shift;
    my ($action) = @_;

    my $table = $self->table;
    my $pk    = $self->pk;
    my $ok    = $pk && !grep { !defined } values %$pk;
    croak "Cannot $action a row without a primary key" . (defined($table) ? " (table '$table')" : '') unless $ok;

    return $table;
}

# Returns the arguments for load(): undef to load nothing, an empty arrayref for the default fields.
sub _load_option {
    my $self = shift;
    my ($action, $load) = @_;
    return undef                                                               unless $load;
    return []                                                                  unless ref($load);
    croak "$action() takes a boolean or an arrayref of field names for 'load'" unless ref($load) eq 'ARRAY';
    return undef                                                               unless @$load;

    # Check the names before the write, so a bad name croaks before anything is written.
    my $table  = $self->_require_table($action);
    my $fields = $self->_qorm_fields($table);
    $fields->{$_} or croak "The table '$table' has no field '$_'" for @$load;
    return [@$load];
}

sub _require_in_db {
    my $self = shift;
    my ($action) = @_;
    croak "Cannot $action a row that is not in the database. Insert it first" unless $self->is_in_db;
}

sub _require_table {
    my $self     = shift;
    my ($action) = @_;
    my $table    = $self->table;
    croak "Cannot $action a row with no table" unless defined $table;
    return $table;
}

sub _fetch_missing {
    my $self = shift;
    my (@names) = @_;

    my $table  = $self->table;
    my $fields = $self->_qorm_fields($table);
    for my $name (@names) {
        croak "The table '$table' has no field '$name'" unless $fields->{$name};
    }

    my $data = $self->row_data;
    return unless grep { !exists $data->{$_} } @names;
    return if (DBIx::QuickORM::RowState->state($data) // '') eq 'vivified';
    $self->_require_in_db('fetch missing fields of');

    $self->_require_pk('fetch missing fields of');

    # The reader that called this is the public call, one frame up. When it was called through another reader of
    # this role (field() through inflated_field()), that frame is ours, so none is recorded.
    my $debug = $self->orm->debug;
    my @frame = $debug ? (caller(1))[0 .. 3] : ();
    local $debug->{caller} = ($frame[0] eq __PACKAGE__ ? undef : \@frame) if $debug && !$debug->{caller};

    # A row that is not canon reads around the row cache and keeps its own data.
    unless ($self->is_canon) {
        my @missing = grep { !exists $data->{$_} } @names;
        my $got     = $self->orm->handle($table)->no_cache->fields(\@missing)->where($self->pk)->data_only->first or croak "Cannot fetch missing fields: the row is no longer in the table '$table'";
        $data->{$_} = $got->{$_} for @missing;
        return;
    }

    # The present fields are asked for too, so a changed row's new data holds them as well.
    my @want = ((grep { $fields->{$_} } keys %$data), @names);
    my $new  = $self->orm->connection->refresh_row($table, $data, fields => \@want, raw => 1) or croak "Cannot fetch missing fields: the row is no longer in the table '$table'";
    $self->set_row_data($new) unless $new == $data;
}

sub _inflation_cache {
    my $self = shift;
    my $data = $self->row_data;
    my $old  = $CACHE{$self};
    return $old->{values} if $old && $old->{data} == $data;

    my %keep;
    if ($old) {
        my $was = $old->{data};
        # The ORM's Connection as it stands, without the reconnect connection() does in a forked child: no query follows.
        my $lookup = $self->orm->{connection}->lookup;
        for my $name (keys %{$old->{values}}) {
            next unless exists $data->{$name};
            next if $lookup->differ($was->{$name}, $data->{$name});
            $keep{$name} = $old->{values}->{$name};
        }
    }

    $CACHE{$self} = {data => $data, values => \%keep};
    return \%keep;
}

sub _inflated_value {
    my $self = shift;
    my ($name, $field) = @_;

    my $raw  = $self->row_data->{$name};
    my $type = $field->{orm_type};
    return $raw unless defined($raw) && $type && !$field->{passthrough};

    my $immutable = $type->inflated_is_immutable_for_cache;
    return scalar $type->inflate($raw, $field, $self->orm->connection) if !$immutable && $type->can('inflate_on_each_read') && $type->inflate_on_each_read;

    my $cache = $self->_inflation_cache;
    $cache->{$name} = $type->inflate($raw, $field, $self->orm->connection) unless exists $cache->{$name};
    return $immutable ? $cache->{$name} : $type->clone_inflated($cache->{$name});
}

=pod

=head2 REQUIRED METHODS

A row class built with L<Object::HashBase> gets these from
C<< use Object::HashBase qw{<orm <table row_data <qorm_table} >>.

=over 4

=item $orm = $row->orm

=item $table = $row->table

Returns the L<DBIx::QuickORM> object that built the row, and the name of the row's table as a string. C<table()> returns undef if the row has no table.

=item \%data = $row->row_data

=item $row->set_row_data(\%data)

Returns the row's data as a hashref of field names to the values in database form. Given a hashref, C<set_row_data()> replaces it.

=item $table_obj = $row->qorm_table

Returns the L<DBIx::QuickORM::Map::Table> the row was built with, or undef if the row has no table.

=back

B<NOTES:>

=over 4

=item 1.

The ORM builds rows with C<< new(row_data => ..., orm => ..., table => ..., qorm_table => ...) >>, or with a plain bless when C<fast_bless()> on the class returns true.

=item 2.

The role calls C<set_row_data()> whenever the ORM returns new row data for the row.

=back

=cut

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
