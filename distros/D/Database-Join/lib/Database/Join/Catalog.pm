package Database::Join::Catalog;

use 5.010001;
use strict;
use warnings;

use Carp qw(croak);
use DBI;
use File::Temp qw(tempfile);
use Params::Get qw(get_params);
use Params::Validate::Strict qw(validate_strict);
use Readonly;
use Scalar::Util qw(blessed);

use version; our $VERSION = version->declare('0.012.0');

# What a caller needs to know about a database before it opens a table of it
# through Database::Abstraction, and the one write it may need: a table of
# rows as a SQLite file.  Database::Abstraction opens a table it is told the
# name of, and Database::Join reads; neither lists the tables a file or a
# server holds, says what a table's columns are in their declared order or
# what its key is, or writes a file.  An application that used DBI for those
# would need a driver of its own beside the ones this distribution requires,
# so they are here.

Readonly my $SQLITE_RE => qr/\Adbi:SQLite:/i;
Readonly my $MYSQL_RE  => qr/\Adbi:(?:MariaDB|mysql):/i;
Readonly my $DRIVER_RE => qr/\A[A-Za-z][A-Za-z0-9_]*\z/;

Readonly::Hash my %MESSAGES => (
	error_source_required	=> 'Give a file (a SQLite database) or a dsn',
	error_source_both	=> 'Give a file or a dsn, not both',
	error_driver_unsupported	=> 'Listing tables is supported for SQLite, MariaDB and MySQL, not "%s"',
	error_table_required	=> 'A table name is required',
	error_columns_required	=> 'At least one column is required',
	error_row_not_hash	=> 'rows[%d] is not a hash of column values',
	error_file_exists	=> '"%s" already exists; write_sqlite makes a new file and never replaces one',
	error_temp_file		=> 'Cannot make a temporary file: %s',
	error_no_reason		=> 'The database driver failed and gave no reason',
);

sub _msg {
	my ($key, @args) = @_;
	return @args ? sprintf($MESSAGES{$key}, @args) : $MESSAGES{$key};
}

# _fail($stage, $why) -- croak a Database::Join::Catalog::Error.
sub _fail {
	my ($stage, $why) = @_;
	$why //= '';
	# RaiseError's form: "DBD::SQLite::db prepare failed: no such table: x at FILE line N."
	# and "DBI connect('dsn','user',...) failed: ...", which names the data source.
	$why =~ s/\A(?:DBD::\w+::\w+ \w+|DBI \w+\(.*?\)) failed: //s;
	$why =~ s/\s+at \S+ line \d+\.?\s*\z//;
	$why = _msg('error_no_reason') unless length $why;
	croak(Database::Join::Catalog::Error->new(stage => $stage, message => $why));
}

# _source(\%args) -> ($dsn, $username, $password, $is_sqlite)
sub _source {
	my ($p) = @_;
	croak _msg('error_source_both') if defined $p->{file} && defined $p->{dsn};
	if (defined $p->{file}) {
		return ("dbi:SQLite:dbname=$p->{file}", '', '', 1);
	}
	croak _msg('error_source_required') unless defined $p->{dsn} && length $p->{dsn};
	return ($p->{dsn}, $p->{username}, $p->{password}, $p->{dsn} =~ $SQLITE_RE ? 1 : 0);
}

# _connect($dsn, $username, $password, $is_sqlite) -> $dbh
#
# A SQLite file is opened read-only: connecting to a name that is not there
# would otherwise make an empty database of it.
sub _connect {
	my ($dsn, $username, $password, $is_sqlite) = @_;
	my %attr = (RaiseError => 1, PrintError => 0, AutoCommit => 1);
	if ($is_sqlite) {
		require DBD::SQLite::Constants;
		$attr{sqlite_open_flags} = DBD::SQLite::Constants::SQLITE_OPEN_READONLY();
	}
	my $dbh = eval { DBI->connect($dsn, $username, $password, \%attr) };
	_fail('connect', $@) unless $dbh;
	return $dbh;
}

# _query($dbh, $code) -> whatever $code returns; disconnects either way.
sub _query {
	my ($dbh, $code) = @_;
	my $got = eval { [ $code->() ] };
	my $why = $@;
	eval { $dbh->disconnect };
	_fail('query', $why) unless $got;
	return wantarray ? @{$got} : $got->[0];
}

sub _params {
	my ($schema, @args) = @_;
	shift @args if @args && !ref $args[0] && $args[0] eq __PACKAGE__;
	return validate_strict(
		schema => {
			file     => { type => 'string', optional => 1 },
			dsn      => { type => 'string', optional => 1 },
			username => { type => 'string', optional => 1 },
			password => { type => 'string', optional => 1 },
			%{$schema},
		},
		input => get_params(undef, \@args) // {},
	);
}

sub available_driver {
	my ($class, @names) = @_;
	local ($@, $!);
	for my $name (@names) {
		next unless defined $name && $name =~ $DRIVER_RE;
		my $module = "DBD/$name.pm";
		return $name if eval { require $module; 1 };
	}
	return undef;
}

sub schema {
	my ($class, @args) = @_;
	local ($@, $!);
	my $p = _params({}, @args);
	my ($dsn, $username, $password, $is_sqlite) = _source($p);
	croak _msg('error_driver_unsupported', ($dsn =~ /\Adbi:([^:]*)/i)[0] // $dsn)
		unless $is_sqlite || $dsn =~ $MYSQL_RE;

	my $dbh = _connect($dsn, $username, $password, $is_sqlite);
	return _query($dbh, sub {
		my @tables;
		if ($is_sqlite) {
			my $names = $dbh->selectcol_arrayref(q{SELECT name FROM sqlite_master }
				. q{WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name});
			for my $name (@{ $names // [] }) {
				my $info = $dbh->selectall_arrayref('PRAGMA table_info(' . $dbh->quote_identifier($name) . ')',
					{ Slice => {} });
				push @tables, { name => $name, columns => [ map { $_->{name} } @{ $info // [] } ] };
			}
		} else {
			my $rows = $dbh->selectall_arrayref(q{SELECT TABLE_NAME, COLUMN_NAME FROM information_schema.COLUMNS }
				. q{WHERE TABLE_SCHEMA = DATABASE() ORDER BY TABLE_NAME, ORDINAL_POSITION});
			my %seen;
			for my $row (@{ $rows // [] }) {
				my ($name, $column) = @{$row};
				push @tables, ($seen{$name} = { name => $name, columns => [] }) unless $seen{$name};
				push @{ $seen{$name}{columns} }, $column;
			}
		}
		return \@tables;
	});
}

sub tables {
	my ($class, @args) = @_;
	local ($@, $!);
	my $p = _params({}, @args);
	my ($dsn, $username, $password, $is_sqlite) = _source($p);
	return [ map { $_->{name} } @{ $class->schema(%{$p}) } ] unless $is_sqlite;

	my $dbh = _connect($dsn, $username, $password, 1);
	return _query($dbh, sub {
		return $dbh->selectcol_arrayref(q{SELECT name FROM sqlite_master }
			. q{WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name}) // [];
	});
}

sub table_info {
	my ($class, @args) = @_;
	local ($@, $!);
	my $p = _params({ table => { type => 'string', optional => 1 } }, @args);
	croak _msg('error_table_required') unless defined $p->{table} && length $p->{table};
	my ($dsn, $username, $password, $is_sqlite) = _source($p);

	my $dbh = _connect($dsn, $username, $password, $is_sqlite);
	return _query($dbh, sub {
		my $sth = $dbh->prepare('SELECT * FROM ' . $dbh->quote_identifier($p->{table}) . ' WHERE 1=0');
		$sth->execute;
		my @columns = @{ $sth->{NAME} // [] };
		$sth->finish if $sth->can('finish');
		my @primary = grep { defined } eval { $dbh->primary_key(undef, undef, $p->{table}) };
		return { columns => \@columns, primary_key => \@primary };
	});
}

# _write($file, \%args) -- the table and its rows, into a new SQLite file.
sub _write {
	my ($file, $p) = @_;
	my $columns = $p->{columns};
	my $table   = $p->{table} // 'data';
	my $dbh = eval { DBI->connect("dbi:SQLite:dbname=$file", '', '', { RaiseError => 1, PrintError => 0, AutoCommit => 1 }) };
	_fail('connect', $@) unless $dbh;
	my $ok = eval {
		my $t = $dbh->quote_identifier($table);
		my @c = map { $dbh->quote_identifier($_) } @{$columns};
		$dbh->do("CREATE TABLE $t (" . join(', ', map { "$_ TEXT" } @c) . ')');
		if (@{ $p->{rows} }) {
			$dbh->begin_work;
			my $sth = $dbh->prepare("INSERT INTO $t (" . join(', ', @c) . ') VALUES (' . join(', ', ('?') x @c) . ')');
			for my $row (@{ $p->{rows} }) {
				$sth->execute(map { $row->{$_} } @{$columns});
			}
			$dbh->commit;
		}
		1;
	};
	my $why = $@;
	eval { $dbh->rollback } unless $ok || $dbh->{AutoCommit};
	eval { $dbh->disconnect };
	_fail('query', $why) unless $ok;
	return 1;
}

sub _write_params {
	my @args = @_;
	my $p = _params({
		table   => { type => 'string', optional => 1 },
		columns => { type => 'arrayref', optional => 1 },
		rows    => { type => 'arrayref', optional => 1 },
	}, @args);
	croak _msg('error_columns_required') unless ref $p->{columns} eq 'ARRAY' && @{ $p->{columns} };
	croak _msg('error_table_required') if defined $p->{table} && !length $p->{table};
	$p->{rows} //= [];
	for my $i (0 .. $#{ $p->{rows} }) {
		croak _msg('error_row_not_hash', $i) unless ref $p->{rows}[$i] eq 'HASH';
	}
	return $p;
}

sub write_sqlite {
	my ($class, @args) = @_;
	local ($@, $!);
	my $p = _write_params(@args);
	croak _msg('error_source_required') unless defined $p->{file} && length $p->{file};
	croak _msg('error_file_exists', $p->{file}) if -e $p->{file} || -l $p->{file};
	my $ok = eval { _write($p->{file}, $p) };
	my $err = $@;
	unless ($ok) {
		unlink $p->{file};
		croak $err;
	}
	return 1;
}

sub sqlite_bytes {
	my ($class, @args) = @_;
	local ($@, $!);
	my $p = _write_params(@args);
	# EXLOCK => 0: on a BSD, File::Temp's lock stops SQLite writing the file.
	my ($fh, $file) = eval { tempfile('database-join-XXXXXXXX', SUFFIX => '.db', TMPDIR => 1, UNLINK => 0, EXLOCK => 0) };
	croak _msg('error_temp_file', $@ || $!) unless $fh;
	close $fh;
	my $ok = eval { _write($file, $p) };
	my $err = $@;
	unless ($ok) {
		unlink $file;
		croak $err;
	}
	my $bytes = do {
		open(my $in, '<:raw', $file) or do { my $e = $!; unlink $file; croak _msg('error_temp_file', $e) };
		local $/;
		my $b = <$in>;
		close $in;
		$b;
	};
	unlink $file;
	return $bytes;
}

package Database::Join::Catalog::Error;

use strict;
use warnings;
use overload '""' => sub { $_[0]->{message} }, bool => sub { 1 }, fallback => 1;

sub new {
	my ($class, %args) = @_;
	return bless { stage => $args{stage}, message => $args{message} }, $class;
}

sub stage   { return $_[0]->{stage} }
sub message { return $_[0]->{message} }

1;

__END__

=encoding utf8

=head1 NAME

Database::Join::Catalog - List a database's tables and columns, and write a table as SQLite

=head1 VERSION

0.012.0

=head1 SYNOPSIS

    use Database::Join::Catalog;

    my $names = Database::Join::Catalog->tables(file => 'store.db');   # [ 'customers', 'orders' ]
    my $all   = Database::Join::Catalog->schema(file => 'store.db');
    # [ { name => 'customers', columns => [ 'entry', 'name' ] }, ... ]

    my $info = Database::Join::Catalog->table_info(
        dsn => 'dbi:MariaDB:database=shop;host=db', username => 'ro', password => '...',
        table => 'orders',
    );
    # { columns => [ 'entry', 'item', 'qty' ], primary_key => [ 'entry' ] }

    my $bytes = Database::Join::Catalog->sqlite_bytes(
        table => 'data', columns => [ 'id', 'name' ], rows => [ { id => 1, name => 'a' } ],
    );

    my $driver = Database::Join::Catalog->available_driver('MariaDB', 'mysql');   # or undef

=head1 DESCRIPTION

L<Database::Abstraction> opens a table it is told the name of, and
L<Database::Join> reads across such tables.  Neither says which tables a
database holds, what a table's columns are in their declared order, or what
its key is, and neither writes a file.  This module does those, so that an
application reads and describes its data through this distribution and needs
no database driver of its own.

Every method is a class method.  A database is named either by C<file>, a
SQLite file, which is opened read-only (so a name that is not there is not
made into an empty database), or by C<dsn> with optional C<username> and
C<password>.  Listing tables works for SQLite, MariaDB and MySQL.

A database that cannot be reached, or a query it refuses, croaks with a
L</Database::Join::Catalog::Error>, which says which of the two it was.
Arguments that are wrong croak with a plain message.

=head1 METHODS

=head2 tables

    my $names = Database::Join::Catalog->tables(file => $path);

=head3 DESCRIPTION

Lists the tables of one database.  Use it to find out what a database holds
before you build a C<Database::Abstraction> object for each table you want.
Nothing is changed in the database.

=head3 API SPECIFICATION

=head4 Input

    file:     string, a SQLite file; or
    dsn:      string, a DBI data source (SQLite, MariaDB, MySQL)
    username: string, optional (dsn only)
    password: string, optional (dsn only)

=head4 Output

An arrayref of the table names, sorted by name.  For SQLite, the user tables
(not C<sqlite_*>); for MariaDB and MySQL, those of the connection's database.
A file that is not a SQLite database croaks at stage C<query>; one that is not
there, at stage C<connect>.

=head3 EXAMPLE

    my $names = Database::Join::Catalog->tables(file => 'store.db');
    print "$_\n" for @{$names};     # customers, orders, ...

=head3 MESSAGES

See L</MESSAGES>.  A database that cannot be opened or queried croaks with a
L</Database::Join::Catalog::Error>.

=head2 schema

    my $tables = Database::Join::Catalog->schema(dsn => $dsn, username => $u, password => $p);

=head3 DESCRIPTION

Like L</tables>, but also gives each table's column names, in the order the
table declares them.  MariaDB and MySQL list the tables of the database the
connection uses.  Any other driver (not SQLite, MariaDB or MySQL) croaks.

=head3 API SPECIFICATION

=head4 Input

As L</tables>.

=head4 Output

An arrayref of C<< { name => $table, columns => [ $column, ... ] } >>, sorted by
table name, each table's columns in their declared order.  Croaks as
L</tables>, and with C<error_driver_unsupported> for another driver.

=head3 EXAMPLE

    for my $table (@{ Database::Join::Catalog->schema(file => 'store.db') }) {
        printf "%s: %s\n", $table->{name}, join(', ', @{ $table->{columns} });
    }

=head3 MESSAGES

See L</MESSAGES>; C<error_driver_unsupported> is specific to this method.

=head2 table_info

    my $info = Database::Join::Catalog->table_info(dsn => $dsn, table => 'orders');

=head3 DESCRIPTION

Describes one table: its columns in declared order and its primary key.
L<Database::Abstraction>'s C<columns()> sorts the names alphabetically, so use
this when the order of the columns matters, for example to write a file whose
columns are in the same order as the original.

=head3 API SPECIFICATION

=head4 Input

    file or dsn, username, password: as tables
    table:    string, required

=head4 Output

C<< { columns => [ ... ], primary_key => [ ... ] } >>: the columns in the
table's declared order (L<Database::Abstraction>'s C<columns()> is
alphabetical), and the primary key's columns, empty when it has none or the
driver does not say.  A database that cannot be reached croaks at stage
C<connect>; a table it does not have, at stage C<query>.

=head3 EXAMPLE

    my $info = Database::Join::Catalog->table_info(file => 'store.db', table => 'orders');
    print "key: @{ $info->{primary_key} }\n";
    print "columns: @{ $info->{columns} }\n";

=head3 MESSAGES

See L</MESSAGES>; C<error_table_required> is specific to this method.

=head2 write_sqlite

    Database::Join::Catalog->write_sqlite(file => 'out.db', table => 'data',
        columns => [ 'id', 'name' ], rows => \@rows);

=head3 DESCRIPTION

Writes rows you already hold in memory to a new SQLite file.  Every column is
stored as text, because the caller's values carry no type.  The file is
created only if it does not exist, so an existing file is never overwritten.
If anything goes wrong while writing, the partly written file is deleted.

=head3 API SPECIFICATION

=head4 Input

    file:    string, required; a name that does not exist yet
    table:   string, optional (default 'data')
    columns: arrayref of strings, required, at least one
    rows:    arrayref of hashrefs, optional; each row's values by column name

=head4 Output

1.  Makes a SQLite file with one table whose columns are TEXT, in the order
given, and one row for each element of C<rows> (a missing value is NULL).
Names are quoted, so any column name is safe.  The rows go in one transaction.
Croaks with C<error_file_exists> rather than replace a file, and leaves no
file behind when the write fails.

=head3 EXAMPLE

    Database::Join::Catalog->write_sqlite(
        file    => 'people.db',
        table   => 'people',
        columns => [ 'entry', 'name' ],
        rows    => [ { entry => 'a1', name => 'Alice' }, { entry => 'b2', name => 'Bob' } ],
    );

=head3 MESSAGES

See L</MESSAGES>; C<error_file_exists>, C<error_columns_required> and
C<error_row_not_hash> are specific to the write methods.

=head2 sqlite_bytes

    my $bytes = Database::Join::Catalog->sqlite_bytes(columns => \@columns, rows => \@rows);

=head3 DESCRIPTION

The same as L</write_sqlite>, but the file is returned as a string instead of
being kept, for a caller that wants to send or store the bytes itself.  The
temporary file it uses is always deleted.

=head3 API SPECIFICATION

=head4 Input

As L</write_sqlite>, without C<file>.

=head4 Output

The SQLite file's contents, made in a temporary file that is removed
afterwards, whether or not the write succeeds.

=head3 EXAMPLE

    my $bytes = Database::Join::Catalog->sqlite_bytes(
        columns => [ 'entry', 'name' ],
        rows    => [ { entry => 'a1', name => 'Alice' } ],
    );
    open(my $out, '>:raw', 'copy.db') or die $!;
    print {$out} $bytes;
    close $out;

=head3 MESSAGES

As L</write_sqlite>, and C<error_temp_file> when the temporary file cannot be
made.

=head2 available_driver

    my $driver = Database::Join::Catalog->available_driver('MariaDB', 'mysql');

=head3 DESCRIPTION

Tells you which database driver is installed, so that you can choose a DSN
without trying to connect.  Give the names in the order you prefer them.

=head3 API SPECIFICATION

=head4 Input

    @names: DBD driver names, in order of preference

=head4 Output

The first whose C<DBD::> module loads, or undef.  A name that is not a
driver name is skipped, never loaded.

=head3 EXAMPLE

    my $driver = Database::Join::Catalog->available_driver('MariaDB', 'mysql')
        or die "No MariaDB or MySQL driver is installed\n";
    my $dsn = "dbi:$driver:database=shop;host=db";

=head3 MESSAGES

None.  An unusable name is skipped, and no driver at all gives undef.

=head1 Database::Join::Catalog::Error

What a failed C<connect> or C<query> croaks with.  It reads as the driver's
message (C<"$err">), and:

    $err->stage     # 'connect' or 'query'
    $err->message   # the driver's message

Catch it with C<eval>, and test it with C<blessed> and C<isa>:

    use Scalar::Util qw(blessed);
    my $names = eval { Database::Join::Catalog->tables(file => 'missing.db') };
    if (blessed($@) && $@->isa('Database::Join::Catalog::Error')) {
        print 'Failed at the ', $@->stage, " stage: $@\n";
    }

=head1 MESSAGES

Each message below is a plain C<croak>, except the two stages of
L</Database::Join::Catalog::Error>.

=over 4

=item C<error_source_required>

B<When:> You gave neither C<file> nor C<dsn> (or C<write_sqlite> had no C<file>).

B<Fix:> Say which database you mean, with C<file> or C<dsn>.

=item C<error_source_both>

B<When:> You gave both C<file> and C<dsn>.

B<Fix:> Give one of them.

=item C<error_driver_unsupported>

B<When:> C<schema> or C<tables> was asked about a driver that is not SQLite,
MariaDB or MySQL.

B<Fix:> Use one of those drivers, or list the tables some other way.

=item C<error_table_required>

B<When:> C<table_info> had no C<table>, or the table name was empty.

B<Fix:> Give the table's name.

=item C<error_columns_required>

B<When:> C<write_sqlite> or C<sqlite_bytes> had no C<columns>, or the list was empty.

B<Fix:> Give at least one column name.

=item C<error_row_not_hash>

B<When:> An element of C<rows> is not a hashref.  The message gives its
position, counting from zero.

B<Fix:> Make each row a hashref of values by column name.

=item C<error_file_exists>

B<When:> C<write_sqlite> was given a C<file> that already exists.

B<Fix:> Choose a new name, or delete the old file first.  This module never
replaces a file.

=item C<error_temp_file>

B<When:> C<sqlite_bytes> could not make or read its temporary file.

B<Fix:> Check that the temporary directory exists, is writable and has space.

=item C<error_no_reason>

B<When:> The driver failed to connect but gave no message.

B<Fix:> Check the DSN, user name and password, and that the server is running.

=back

=head1 COMMON PITFALLS

=over 4

=item Give C<file> or C<dsn>, not both

Giving both croaks with C<error_source_both>.  There is no rule that picks one.

=item A SQLite C<file> must already exist

A C<file> is opened read-only, so a misspelled name gives a C<connect> error
and does not make a new, empty database.

=item Every column written is text

C<write_sqlite> and C<sqlite_bytes> store all values as C<TEXT>.  A number comes
back as text, and compares as text unless you cast it (see
L<Database::Join/COMMON PITFALLS>).

=item Column order from C<table_info> is not the order from C<columns()>

C<table_info> keeps the order in the table's definition.  C<columns()> of
L<Database::Abstraction> sorts the names alphabetically.

=item C<primary_key> may be empty

An empty list means the table has no key, or the driver does not report one.

=back

=head1 ENCODING

Text is stored as UTF-8, so non-ASCII text and emoji are safe in table names,
column names and values.  To read such a file back as characters, open it
with C<sqlite_unicode> on (C<DBD::SQLite>'s own option); without it you get the
UTF-8 bytes.  Names are quoted, so they may hold spaces, quotes and other
punctuation.  Values are always passed as bind parameters, never put into the
SQL text.

=head1 SEE ALSO

L<Database::Join>, L<Database::Abstraction>

=head1 FORMAL SPECIFICATION

    -- Z notation: the files written by write_sqlite and sqlite_bytes.
    ─── Catalog ──────────────────────────────────────────────────────
    file    : STRING
    columns : seq1 STRING
    rows    : seq (STRING ⇸ STRING)
    ──────────────────────────────────────────────────────────────────

    write_sqlite
    ΔFileSystem
    c? : Catalog
    ──────────────────────────────────────────────────────────────────
    pre:  c?.file ∉ dom files
    post: ok   ⟹ files' = files ∪ { c?.file ↦ tableOf(c?) }
          fail ⟹ files' = files        -- a partial file is removed

    sqlite_bytes
    ΞFileSystem
    c? : Catalog;  bytes! : BYTES
    ──────────────────────────────────────────────────────────────────
    post: bytes! = contents(tableOf(c?))
          files' = files                -- the temporary file is always removed

    -- tables, schema, table_info and available_driver do not change state:
    ΞDatabase

=head1 STATE DIAGRAM

This module keeps no state between calls; the only thing that changes is the
file that C<write_sqlite> makes.

    +--------------+  write_sqlite, file free   +-------------+
    |  NO FILE     |--------------------------->|  WRITING    |
    +--------------+                            +------+------+
          ^   ^                                        |
          |   |   write fails: delete partial file     |
          |   +----------------------------------------+
          |                                            | all rows committed
          |                                     +------v------+
          |        (file deleted by the caller) |  FILE EXISTS|
          +-------------------------------------+  (kept)     |
                                                +------+------+
                                                       |
            write_sqlite, same name: croak error_file_exists
            (no change of state)

    sqlite_bytes follows the same path, but always returns to NO FILE:
    the temporary file is read into a string and then deleted.

=head1 AUTHOR

Nigel Horne, C<< <njh@nigelhorne.com> >>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it, please let me know.

=cut
