package DBIx::QuickORM::Role::Row;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/croak/;
use Hash::Util::FieldHash qw/fieldhash/;

use DBIx::QuickORM::RowState();
use DBIx::QuickORM::Util();

use Role::Tiny;

requires qw/orm table row_data set_row_data qorm_table/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::Row - The methods of a row object.

=head1 DESCRIPTION

This role provides the methods of a row object. They read its fields, write
it, and follow its foreign keys. L<DBIx::QuickORM::Row>, the default row class,
consumes this role and adds nothing else. Any class that provides the methods
under L</"REQUIRED METHODS"> can consume it, and may store the row data any way
it likes.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            prefs => {theme => 'dark'},
        },
    );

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

    my $bob = $orm->insert(
        users => {
            name  => 'Bob',
            prefs => {theme => 'dark'},
        },
    );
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

# Inside-out storage, keyed by row object.
# Each entry is {data => the row data the values came from, values => {field => inflated}}.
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

# The field records come from the row's own table record, or from the map when the row was built without a table
# record. Test with ref(), not truth, since a map table's bool overload is a sub call.
sub _qorm_fields {
    my $t = $_[0]->qorm_table;
    return ref($t) ? $t->()->{fields} : $_[0]->orm->_table_fields($_[1]);
}

# Holds the classes that do not override inflated_field() or _inflated_value(). In those classes, field() may skip
# inflated_field().
my %DIRECT;

sub _direct_field {
    my $class = ref($_[0]) || $_[0];
    return $DIRECT{$class} //= ($class->can('inflated_field') == \&inflated_field && $class->can('_inflated_value') == \&_inflated_value) ? 1 : 0;
}

# A present field is read from the row data, through _inflated_value() only when typed. Anything else (no table, an
# unknown or missing field) goes through inflated_field().
sub field {
    my $self = shift;
    return $self->inflated_field(@_) unless $DIRECT{ref $self} // $self->_direct_field;

    my ($name) = @_;
    my $data = $self->row_data;

    # Inlined _qorm_fields(): a row built with its table's map record (so with a table) reads the record directly.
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

# Makes one field-record lookup, and calls _fetch_missing() (which croaks for an unknown field) only when a field is
# unknown or missing.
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

Fields the row did not fetch are fetched from the database. Croaks if a field is unknown.

=back

=back

=cut

sub raw_field {
    my $self = shift;
    my ($name) = @_;
    return ($self->raw_fields($name))[0];
}

# Calls _fetch_missing() (which croaks for an unknown field) only when a field is unknown or missing.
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

Writes the changes to the database and updates this row object with the new
values. Returns the row, or undef when no row matched.

B<Arguments:>

=over 4

=item 1.

\%changes - Required: Field names and their new values, in Perl form.

=back

=over 4

=item * enforce_canon => $bool - Optional: Pass 0 to write a row that is not canonical (L<DBIx::QuickORM::Manual::Glossary/"canonical copy">).

=item * cas => \@fields - Optional: Write only if these fields in the database still match the values in this row.

=item * auto_cas => $bool - Optional: Write only if every changed field in the database still matches its value in this row.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    $user->update({name => 'Ann Smith'});

The value of a field written with C<sql()> is not known, so C<'off'> leaves the
field out of the row. Call C<load()> after the write to fetch the
missing fields. C<load()> uses one query, which also reads the other fields
again:

    $user->update(
        {
            name    => 'Ann Lee',
            created => sql('NOW()'),
        },
        read_back => 'off',
    )->load;

With C<cas> or C<auto_cas>, the row is written only if the compared fields in
the database still match the values in this row. On a conflict, C<update()>
returns undef and leaves the row as it was.

    my $ok = $user->update({name => 'Ann Jones'}, cas => ['email']);
    $ok = $user->update({email => 'ann@example.org'}, auto_cas => 1);

B<NOTES:>

=over 4

=item 1.

Croaks if the row is not canonical, unless given C<< enforce_canon => 0 >>. Use C<cas_update()> for such a row.

=item 2.

C<cas> compares with C<=>, which does not suit floats or JSON.

=item 3.

Croaks if the row was never inserted or was deleted (C<is_in_db()> is false), has lost its key (see C<update_row()> in L<DBIx::QuickORM>), is from a transaction that rolled back (see C<refresh()>), or has no usable primary key.

=back

=back

=cut

sub update {
    my $self = shift;
    my ($changes, %params) = @_;
    croak "update() needs a hashref of changes" unless ref($changes) eq 'HASH';
    croak "update() always returns the row. Call update_row() on the ORM for row data" if exists $params{data};
    croak "update() always returns the row itself, so it takes no row_class"           if exists $params{row_class};
    # the ORM checks the rest, naming this caller
    croak "Unknown argument(s) to update(): raw" if exists $params{raw};

    $self->_require_in_db('update');
    my $table = $self->_require_pk('update');
    my $orm   = $self->orm;
    my $debug = $orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $orm->_primitive([[caller], 'update'], update_row => $table, $self, $orm->connection->deflate($table, $changes), %params, raw => 1);
}

=pod

=over 4

=item $row = $row->cas_update(\%changes)

=item $row = $row->cas_update(\%changes, cas => \@fields)

=item $row = $row->cas_update(\%changes, read_back => $mode)

Writes the changes only if the compared fields in the database still match
the values in this row. The compared fields are the changed fields, or the
C<cas> fields when given. Returns the row. On a conflict it returns undef, and
the row is unchanged.

B<Arguments:>

=over 4

=item 1.

\%changes - Required: Field names and their new values, in Perl form.

=back

=over 4

=item * cas => \@fields - Optional: The fields to compare, in place of the changed ones.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>. Nothing is read on a conflict.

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

After a successful write, the row has the values that were written, so another C<cas_update()> can compare them.

=item 3.

If the row did not fetch a compared field, read that field first.

=item 4.

Croaks if the row was never inserted or was deleted (C<is_in_db()> is false), has lost its key (see C<update_row()> in L<DBIx::QuickORM>), is from a transaction that rolled back (see C<refresh()>), or has no usable primary key. Also croaks if given an empty C<cas> list.

=back

=back

=cut

sub cas_update {
    my $self = shift;
    my ($changes, @args) = @_;
    croak "cas_update() needs a hashref of changes" unless ref($changes) eq 'HASH';
    croak "Odd number of options to cas_update()" if @args % 2;
    my %params = @args;
    croak "cas_update() takes only the 'cas' and 'read_back' options" if grep { !m/^(?:cas|read_back)\z/ } keys %params;

    $self->_require_in_db('cas_update');
    my $table = $self->_require_pk('cas_update');
    my $orm   = $self->orm;
    my $debug = $orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $orm->_cas_update([caller], $table, $self, $changes, %params);
}

=pod

=over 4

=item $count = $row->delete

=item $count = $row->delete(enforce_canon => $bool)

Deletes the row from the database. After that, C<was_deleted()> returns true
for this row. Returns the number of rows deleted, 1 or 0.

B<Arguments:>

=over 4

=item * enforce_canon => $bool - Optional: Pass 0 to delete a row that is not canonical.

=back

    my $count = $post->delete;           # 1
    my $gone  = $post->was_deleted;      # 1

A row fetched with C<no_cache()> is not canonical, so C<delete()> without options croaks:

    my $copy = $orm->handle('posts')->no_cache->where({id => $post_id})->only;
    $copy->delete(enforce_canon => 0);

B<NOTES:>

=over 4

=item 1.

C<was_deleted()> also returns true for other row objects holding the same row data.

=item 2.

Croaks if the row was never inserted or was deleted (C<is_in_db()> is false), has lost its key (see C<update_row()> in L<DBIx::QuickORM>), is from a transaction that rolled back (see C<refresh()>), or has no usable primary key.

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

Reads the row again from the database and updates this row object with the
result. Returns the row.

    $user->refresh;

B<NOTES:>

=over 4

=item 1.

Croaks if the database no longer has the row, such as after another process deleted it. C<was_deleted()> then returns true for this row object.

=item 2.

Croaks if the row was never inserted or was deleted (C<is_in_db()> is false), has lost its key (see C<update_row()> in L<DBIx::QuickORM>), or has no usable primary key.

=item 3.

A row read or written in a transaction that rolled back cannot be written until C<refresh()> reads it again. If the refresh finds the row gone, the row stays blocked for good. Build a new row instead. A row inserted in such a transaction cannot be refreshed.

=item 4.

C<refresh()> fetches the default fields again, plus the fields the row already has. C<load()> fetches only the missing fields. After a write, a field changed by a trigger can be undef in the row, or still have its value from before the trigger, until you call C<refresh()>. See C<insert()> in L<DBIx::QuickORM>.

=back

=back

=cut

sub refresh {
    my $self = shift;
    croak "refresh() takes no arguments" if @_;

    $self->_require_in_db('refresh', 1);
    my $table = $self->_require_pk('refresh');
    my $debug = $self->orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $self->orm->refresh_row($table, $self, cache => 0, raw => 1) // croak "The row is no longer in the table '$table'";
}

=pod

=over 4

=item $row = $row->load

=item $row = $row->load(@fields)

Fetches fields that the row object does not have yet, in one query. With no
arguments it fetches the missing default fields. With arguments it fetches the
missing fields among those listed. Returns the row.

If no field is missing, no query is made and the values stay as they are. If a
query is made for a canonical row, the fields already in the row are read again
too, and get the current values from the database.

The default fields are the fields that are not omitted. An omitted field loads
only when it is listed.

    $user->load;             # every missing field that is not omitted
    $user->load('prefs');    # a field that the row lacks, omitted or not

C<update()> and C<cas_update()> already read the row back, unless C<read_back> is
C<'off'>.

B<NOTES:>

=over 4

=item 1.

Croaks if a listed field is not in the table.

=item 2.

Croaks if the database no longer has the row, such as after another process deleted it. If this row object is canonical, C<was_deleted()> then returns true for it.

=item 3.

Croaks if the row was never inserted or was deleted (C<is_in_db()> is false), has lost its key (see C<update_row()> in L<DBIx::QuickORM>), or has no usable primary key.

=item 4.

C<load()> fetches only the missing fields. C<refresh()> fetches the default fields again, plus the fields the row already has. After a write, a field changed by a trigger can be undef in the row, or still have its value from before the trigger, until you call C<refresh()>.

=item 5.

With no fields given, the default fields come from the database map, not from
the row's own table record. For a row of a temporary table that was dropped,
or created again with other columns, a bare C<load()> may load nothing or
croak.

=back

=back

=cut

sub load {
    my $self = shift;

    $self->_require_in_db('load', 1);
    my $table = $self->_require_pk('load');
    $self->_fetch_missing(@_ ? @_ : @{$self->orm->connection->_default_fields($table)});
    return $self;
}

=pod

=over 4

=item $row = $row->load_all

Fetches every missing field in one query, including omitted fields. Returns
the row.

    $user->load_all;    # every missing field, prefs too

C<load()> with no fields fetches only the missing fields that are not
omitted. C<refresh()> fetches the default fields again, plus the fields the row
already has.

B<NOTES:>

=over 4

=item 1.

Croaks if the row was never inserted or was deleted (C<is_in_db()> is false), has lost its key (see C<update_row()> in L<DBIx::QuickORM>), or has no usable primary key.

=item 2.

Croaks if the database no longer has the row, such as after another process deleted it. If this row object is canonical, C<was_deleted()> then returns true for it.

=back

=back

=cut

sub load_all {
    my $self = shift;
    croak "load_all() takes no arguments" if @_;

    $self->_require_in_db('load_all', 1);
    my $table = $self->_require_pk('load_all');
    $self->_fetch_missing(sort keys %{$self->_qorm_fields($table)});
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
    return 0 if DBIx::QuickORM::RowState->state($self->row_data);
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

The C<by> key (or the C<last_clear> key) is present only when the ORM was built with C<< debug => 1 >>.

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

C<is_in_db()> returns false in three cases: C<vivify()> built the row and it
was never inserted, the transaction that inserted it rolled back, or the ORM
knows the row was deleted. In every other case it returns true. C<was_deleted()> returns true
once the ORM knows the row was deleted.

    my $draft = $orm->vivify(users => {name => 'Draft'});
    my $in_db = $draft->is_in_db;    # 0

    my $gone = $post->was_deleted;    # 0
    $post->delete;
    $gone = $post->was_deleted;       # 1

After a bulk delete, C<was_deleted()> returns true for row objects you already fetched only if you passed C<mark_deleted>:

    $orm->handle('posts')->where({views => 0})->delete(mark_deleted => 1);

B<NOTES:>

=over 4

=item 1.

Neither method queries the database. Both report the state as of the last read or write of the row by this ORM. Call C<refresh()> to check the database.

=item 2.

C<was_deleted()> returns true, and C<is_in_db()> false, after you call C<delete()> on the row or C<delete_row()>, or after C<refresh()> or C<find()> does not find the row.

=item 3.

If the transaction that deleted the row rolls back, both methods report the state from before it.

=back

=back

=cut

sub is_in_db {
    my $state = DBIx::QuickORM::RowState->state($_[0]->row_data) or return 1;
    return 1 if $state eq 'key_lost';
    return 0 unless $state eq 'rolled_back';
    return DBIx::QuickORM::RowState->rolled_back($_[0]->row_data) eq 'inserted' ? 0 : 1;
}

sub was_deleted {
    my $state = DBIx::QuickORM::RowState->state($_[0]->row_data) // '';
    return $state eq 'deleted' ? 1 : 0;
}

=pod

=over 4

=item $row = $row->insert

=item $row = $row->insert(read_back => $mode)

Inserts a row that is not in the database yet, and updates this row object
with the new values. Returns
the row.

B<Arguments:>

=over 4

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $draft = $orm->vivify(users => {name => 'Draft'});
    $draft->insert;

    my $new_id = $draft->field('id');    # filled in by the database

B<NOTES:>

=over 4

=item 1.

Croaks in these cases:

=over 4

=item * The row has no table.

=item * The row is already in the database. Use C<update()>.

=item * You pass an option other than C<read_back>.

=item * The row data came from a transaction that rolled back. If the row was inserted in that transaction, build a new row instead. Otherwise call C<refresh()>. If it finds the row, use C<update()>. If it finds no row, build a new row.

=back

=item 2.

With C<< lookup => 'Unchecked' >>, a row that was only read or updated in a rolled-back transaction is not refused.

=back

=back

=cut

sub insert {
    my $self = shift;
    croak "Odd number of options to insert()" if @_ % 2;
    my %params = @_;
    croak "insert() takes only the 'read_back' option" if grep { $_ ne 'read_back' } keys %params;

    my $table = $self->_require_unstored('insert');
    my $debug = $self->orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->set_row_data($self->orm->_primitive([[caller], 'insert'], insert => $table, $self->row_data, %params, data => 1, canonical => 1, raw => 1));
    return $self;
}

=pod

=over 4

=item $row = $row->upsert

=item $row = $row->upsert(by => \@fields, update => $update, read_back => $mode, retry => $count)

Inserts this row, or updates the stored row that has the same C<by> values.
The row must not be in the database yet, such as one from C<vivify()>. This
row object then holds the stored data. Returns the row.

B<Arguments:>

=over 4

=item * by => \@fields - Optional: The fields of the primary key or of one unique key, in any order. The default is the primary key.

=item * update => \@fields | \%values | [] - Optional: The fields to change when a row with the C<by> values already exists. An arrayref names fields to set to this row's values. A hashref sets fields to its own values, given in Perl form. C<[]> leaves a stored row unchanged. The default is every field this row has except the C<by> fields and the primary key.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * retry => $count - Optional: Sends the C<INSERT> again, up to C<$count> more times, when a conflict changes nothing and the row is then not found when read back. Another session may have deleted it, or a trigger may have skipped the insert. On MySQL, Percona and MariaDB, the statement always locks the stored row, so C<retry> never applies there. The default is 0. For more details see L<DBIx::QuickORM/upsert>.

=back

    my $ann = $orm->vivify(users => {email => 'ann@example.com', name => 'Ann'});
    $ann->upsert(by => ['email']);

    my $id = $ann->field('id');    # the stored row's id

B<NOTES:>

=over 4

=item 1.

Croaks in these cases:

=over 4

=item * The row has no table.

=item * The row is already in the database. Use C<update()>.

=item * You pass an option other than C<by>, C<update>, C<read_back> and C<retry>.

=item * The C<retry> option is not a whole number of 0 or more.

=item * The C<update> option sets a primary key field with C<sql()>, since the row must be read back.

=item * The row data came from a transaction that rolled back. If the row was inserted in that transaction, build a new row instead. Otherwise call C<refresh()>. If it finds the row, use C<update()>. If it finds no row, build a new row.

=back

=back

=back

=cut

my %UPSERT_ARGS = map { $_ => 1 } qw/by update read_back retry/;

sub upsert {
    my $self = shift;
    croak "Odd number of options to upsert()" if @_ % 2;
    my %params = @_;
    croak "upsert() takes only the 'by', 'update', 'read_back' and 'retry' options" if grep { !$UPSERT_ARGS{$_} } keys %params;

    my $table = $self->_require_unstored('upsert');
    my $orm   = $self->orm;
    my $conn  = $orm->connection;
    my $t     = $conn->_table($table);
    my %set;
    if (ref($params{update}) eq 'HASH') {
        # the row data is in database form, so the call passes raw => 1, which covers a hashref update too
        $params{update} = $conn->_deflate($table, $t, $params{update});
        %set = %{$params{update}};
    }
    elsif (ref($params{update}) eq 'ARRAY') {
        my $data = $self->row_data;
        %set = map { defined($_) && !ref($_) ? ($_ => $data->{$_}) : () } @{$params{update}};
    }
    my ($pk) = grep { DBIx::QuickORM::Util::is_sql($set{$_}) } @{$t->{pk} // []};
    croak "upsert() on a row cannot set the primary key field '$pk' with sql(), since the row must be read back" if defined $pk;

    my $debug = $orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->set_row_data($orm->_primitive([[caller], 'upsert'], upsert => $table, $self->row_data, %params, data => 1, canonical => 1, raw => 1));
    return $self;
}

=pod

=over 4

=item $row = $row->find_or_insert

=item $row = $row->find_or_insert(by => \@fields, read_back => $mode)

Inserts this row if no stored row has its C<by> values. Otherwise it finds
the stored row. Either way, this row object then holds the stored data.
Returns the row.

B<Arguments:>

=over 4

=item * by => \@fields - Optional: The fields to find by. The default is the primary key.

=item * read_back => $mode - Optional: Controls how an inserted row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $bo = $orm->vivify(users => {email => 'bo@example.com', name => 'Bo'});
    $bo->find_or_insert(by => ['email']);

B<NOTES:>

=over 4

=item 1.

When it finds a stored row, the values you set on this row are replaced by the stored ones.

=item 2.

Croaks in these cases:

=over 4

=item * The row has no table.

=item * The row is already in the database. Use C<update()>.

=item * You pass an option other than C<by> and C<read_back>.

=item * The row data came from a transaction that rolled back. If the row was inserted in that transaction, build a new row instead. Otherwise call C<refresh()>. If it finds the row, use C<update()>. If it finds no row, build a new row.

=back

=back

=back

=cut

my %FIND_OR_INSERT_ARGS = map { $_ => 1 } qw/by read_back/;

sub find_or_insert {
    my $self = shift;
    croak "Odd number of options to find_or_insert()" if @_ % 2;
    my %params = @_;
    croak "find_or_insert() takes only the 'by' and 'read_back' options" if grep { !$FIND_OR_INSERT_ARGS{$_} } keys %params;

    my $table = $self->_require_unstored('find_or_insert');
    my $orm   = $self->orm;
    my $debug = $orm->debug;
    my $frame = $debug ? [(caller(0))[0 .. 3]] : [caller];
    local $debug->{caller} = $frame if $debug && !$debug->{caller};
    $self->set_row_data($orm->_find_or_insert($frame, $table, $self->row_data, %params, data => 1, canonical => 1, raw => 1));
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

Croaks in these cases:

=over 4

=item * The row has no table.

=item * The row is in the database. Use C<update()> for such a row.

=item * The row data came from a transaction that rolled back. If the row was inserted in that transaction, build a new row instead. Otherwise call C<refresh()>. If it finds the row, use C<update()>. If it finds no row, build a new row.

=back

=item 2.

With C<< lookup => 'Unchecked' >>, a row that was only read or updated in a rolled-back transaction is not refused.

=item 3.

Croaks if the table does not have a given field.

=back

=back

=cut

sub modify {
    my $self = shift;
    my ($changes) = @_;
    croak "modify() needs a hashref of changes" unless ref($changes) eq 'HASH';
    my $table = $self->_require_table('modify');
    $self->_refuse_rolled_back('modify');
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

=item * via => \%via - Optional: Follow fields that no foreign key declares, given as C<< {this row's field => the other row's field} >>.

=back

    my $author = $post->follow_fk('users')->only;    # the user posts.user_id points at
    my @posts  = $author->follow_fk('posts')->all;   # the posts pointing at this user

    my @busy = $author->follow_fk('posts')->and({views => {'>' => 100}})->all;

When a table points at itself, pass C<link> to choose the direction.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $referrer = $user->follow_fk('users', link => {referred_by => 'id'})->only;    # who referred this user
    my @referred = $user->follow_fk('users', link => {id => 'referred_by'})->all;     # whom this user referred

Pass C<via> to follow a link that the database does not declare.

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

=item 5.

C<one()> and C<only()> can return the row from the row cache without a query. This applies when the link is the other table's full primary key and the handle has no modifier other than C<row_class()> or C<data_only()> (L<DBIx::QuickORM::Handle/one>). The cached row can be out of date if the database was changed outside the ORM. To read the database, call C<no_cache()> on the handle, or use C<find()> with C<< cache => 0 >>.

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

=item * link => \%link - Optional: Which foreign key to fill, as C<< {this row's field => the other row's field} >>.

=item * via => \%via - Optional: Fill fields that no foreign key declares, given as C<< {this row's field => the other row's field} >>.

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
a JSON encoder. Values are the raw values from the database, except for typed
fields. For a typed field, the value is what C<TO_JSON()> on
the field's type returns for the raw value. See each type for what
C<TO_JSON()> on that type returns.

    use JSON::PP;

    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            prefs => {theme => 'dark'},
        },
    );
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

=pod

=over 4

=item $table = $class->qorm_single_table

Returns the name of the one table the class is for, or undef if any table may
use it. The role returns undef. Only a class that returns a table name can get
accessors (L<DBIx::QuickORM::Manual::RowClasses/"GENERATED CLASSES AND ACCESSORS">).

    package My::Row::Posts;
    use parent 'DBIx::QuickORM::Row';

    sub qorm_single_table { 'posts' }

B<NOTES:>

=over 4

=item 1.

A table class that runs a C<row> block (L<DBIx::QuickORM::DSL>) and a class from C<generate_row_classes> define it for you.

=back

=back

=cut

sub qorm_single_table { undef }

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

# With $read, row data from a rolled-back transaction passes unless that transaction inserted it or a refresh found it
# gone.
sub _require_in_db {
    my $self = shift;
    my ($action, $read) = @_;
    my $data  = $self->row_data;
    my $state = DBIx::QuickORM::RowState->state($data) or return;
    if ($state eq 'key_lost' || $state eq 'rolled_back') {
        my $reason = $self->orm->connection->_blocked_reason($data, $read) // return;
        croak "Cannot $action the row: $reason";
    }
    croak "Cannot $action the row: " . $self->orm->connection->_blocked_reason($data) if DBIx::QuickORM::RowState->_gone_rolled_back($data);
    croak "Cannot $action a row that is not in the database. Insert it first";
}

# Row data from a rolled-back transaction is never inserted, since it may hold that transaction's changes. A refresh
# repairs a row that is still in the database. Once a refresh finds the row gone, only a new row can be inserted.
sub _refuse_rolled_back {
    my $self     = shift;
    my ($action) = @_;
    my $data     = $self->row_data;
    DBIx::QuickORM::RowState->rolled_back($data) or return;
    croak "Cannot $action the row: " . $self->orm->connection->_blocked_reason($data);
}

# Checks that a row about to be written as new has a table, is not in the database, and holds no data from a
# rolled-back transaction. Returns the table.
sub _require_unstored {
    my $self     = shift;
    my ($action) = @_;
    my $table    = $self->_require_table($action);
    $self->_refuse_rolled_back($action);
    croak "Cannot $action a row that is already in the database (table '$table'). Use update() to change it" if $self->is_in_db;
    return $table;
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
    $self->_require_in_db('fetch missing fields of', 1);

    $self->_require_pk('fetch missing fields of');

    # The reader that called this is the public call, one frame up. When it was called through another reader of
    # this role (field() through inflated_field()), that frame is ours, so no frame is recorded.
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
        # No query follows, so this reads the connection as it is and skips the reconnect that connection() makes in a
        # forked child.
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

Returns the row's data as a hashref of field names to the values in database form. When given a hashref, C<set_row_data()> replaces the row's data with it.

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
