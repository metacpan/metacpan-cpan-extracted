package Logic::Relational::DBI;

use v5.38;
use feature 'try';
no warnings 'experimental::try';
use builtin qw(blessed refaddr);
no warnings 'experimental::builtin';

use Carp qw(croak);
use DBI;
use Logic::Relational::Program;

our $VERSION = '0.01';

=head1 NAME

Logic::Relational::DBI - DBI table-mapped predicates for Logic::Relational

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use v5.38;
    use DBI;
    use Logic::Relational::Syntax;
    use Logic::Relational::DBI;

    logic HospitalKB {
        description 'Hospital Staffing Knowledge Base';
        program_version '1.0.0';

        # Derived rules live in Perl (IDB) - no facts {} block required
        predicate colleague => (
            doc  => 'Two staff members assigned to the same department',
            args => ['person_a', 'person_b'],
        );

        rule colleague($a, $b) {
            fresh my $dept;
            department($a, $dept);
            department($b, $dept);
            $a !:= $b;
        }
    };

    # facts for the knowledge base are defined from bindings to SQL data tables
    my $dbh = DBI->connect('dbi:SQLite:dbname=hospital.db', '', '', { RaiseError => 1 });

    my $db = Logic::Relational::DBI->new(
        program => 'HospitalKB',
        dbh     => $dbh,
    );

    # multiple predicates can be defined from the same back-end table
    $db->bind_table(
        predicate => 'department',
        table     => 'staff',
        columns   => ['name', 'dept'],
        doc       => 'Assigned clinical department',
    );

    $db->bind_table(
        predicate => 'experience',
        table     => 'staff',
        columns   => ['name', 'years_exp'],
        doc       => 'Years of clinical experience',
        args      => [
            { name => 'name',  type => 'string' },
            { name => 'years', type => 'integer' },
        ],
    );

    # execute a query
    my $res = $db->program->query_data({
        goals => [
            { pred => 'colleague',  args => ['Alice', '$peer'] },
            { pred => 'experience', args => ['$peer', '$years'] },
            { op   => '>=',         args => ['$years', 8] },
        ],
        select => ['$peer', '$years'],
    });

=head1 DESCRIPTION

C<Logic::Relational::DBI> binds normal SQL tables and views from any ANSI-SQL
L<DBI> database (SQLite, PostgreSQL, MariaDB, MySQL, Oracle, SQL Server, ODBC,
and others) as relational predicates inside a L<Logic::Relational::Program>.

Derived rules (IDB), predicate documentation, C<private =E<gt> 1> visibility
controls, and C<ground_required> guardrails stay in Perl, while base facts (EDB) 
remain in your RDBMS with standard backups, replication, indexes, and external 
writers.

All queries use pure ANSI SQL-92 with C<$dbh-E<gt>quote_identifier>, C<?>
placeholders, bound-argument pushdown, repeated-variable equality pushdown,
and self-join-safe buffered fetching via C<fetchall_arrayref>.

Version 0.01 is strictly read-only from C<Logic::Relational>'s perspective
(C<read_only =E<gt> 1>): it only issues C<SELECT> statements and does not yet
assert or retract facts back into SQL tables. Rows are not cached across
queries (and C<Logic::Relational>'s tabling caches are scoped per query), so
committed C<INSERT>, C<UPDATE>, or C<DELETE> changes made by external processes
such as telemetry monitors, ETL pipelines, or application services are
immediately visible to subsequent queries (subject to your database's
transaction isolation level).

=head1 METHODS

=head2 new

    my $db = Logic::Relational::DBI->new(
        program       => 'HospitalKB',     # optional: package name or Logic::Relational::Program
        dbh           => $dbh,             # existing DBI handle (caller owns lifecycle)
        # OR:
        dsn           => 'dbi:SQLite:dbname=hospital.db',
        user          => undef,
        password      => undef,
        dbi_attrs     => {},

        verify_schema => 1,                # default: 1 (check table/columns on bind)
        distinct      => 0,                # default: 0 (SELECT DISTINCT for all tables)
        null_policy   => 'skip',           # 'skip' (default) | 'allow'
        max_rows      => 10_000,           # default: 10_000 (0 or undef for unlimited)
        on_max_rows   => 'croak',          # 'croak' (default) | 'truncate'
        read_only     => 1,                # default: 1 (enforced in v0.01)
        tables        => [ \%spec, ... ],  # optional bulk bindings
    );

Creates a new C<Logic::Relational::DBI> adapter attached to a
L<Logic::Relational::Program> and database connection.

=head2 bind_table

    $db->bind_table(
        predicate       => 'experience',     # defaults to table name
        table           => 'staff',          # defaults to predicate; supports 'schema.table' or ['schema','table']
        columns         => ['name', 'years_exp'],
        args            => [ { name => 'name', type => 'string' }, { name => 'years', type => 'integer' } ],
        doc             => 'Years of clinical experience',
        where           => { active => 1 },  # optional parameterized fixed filter
        where_sql       => ['score > ?', 0], # optional SQL fragment + bind values
        distinct        => 0,                # optional SELECT DISTINCT
        null_policy     => 'skip',           # 'skip' | 'allow'
        ground_required => [],               # optional 0-based indices required to be bound
        private         => 0,                # optional private => 1 metadata flag
        max_rows        => 10_000,           # optional override
        on_max_rows     => 'croak',          # 'croak' | 'truncate'
        verify_schema   => 1,                # optional override
        replace         => 0,                # allow replacing an existing predicate binding
        writable        => 0,                # reserved for future write support (0 only in v0.01)
    );

Binds a SQL table or view as a relational predicate on the target program.
Returns C<$db> for method chaining.

=head2 bind_tables

    $db->bind_tables(\%spec1, \%spec2, ...);

Convenience method calling C<bind_table> for each specification hashref.
Returns C<$db>.

=head2 verify_all

    $db->verify_all;

Verifies that every bound table and column still exists and is selectable on
the active database handle. Croaks on the first invalid binding, or returns 1.

=head2 program

Returns the underlying L<Logic::Relational::Program> object.

=head2 dbh

Returns the active L<DBI> database handle.

=head2 bindings

Returns a shallow copy hashref of registered binding specifications keyed by
C<"predicate/arity">.

=head2 read_only

Returns the C<read_only> setting (always 1 in v0.01).

=head2 verify_schema

Returns the default C<verify_schema> boolean.

=head2 null_policy

Returns the default C<null_policy> string (C<'skip'> or C<'allow'>).

=head2 max_rows

Returns the default C<max_rows> limit.

=head2 on_max_rows

Returns the default C<on_max_rows> policy (C<'croak'> or C<'truncate'>).

=cut

sub new ($class, %args) {
    my $read_only = exists $args{read_only} ? ($args{read_only} ? 1 : 0) : 1;
    if (!$read_only) {
        croak "Write mode (read_only => 0) is not yet supported in Logic::Relational::DBI $VERSION";
    }

    my $null_policy = $args{null_policy} // 'skip';
    _validate_null_policy($null_policy);

    my $on_max_rows = $args{on_max_rows} // 'croak';
    _validate_on_max_rows($on_max_rows);

    my $max_rows = exists $args{max_rows} ? $args{max_rows} : 10_000;
    _validate_max_rows($max_rows);

    my $verify_schema = exists $args{verify_schema} ? ($args{verify_schema} ? 1 : 0) : 1;
    my $distinct      = $args{distinct}             ? 1                              : 0;

    my $program = _resolve_program(
        $args{program},
        name        => $args{name},
        description => $args{description},
        version     => $args{version},
    );

    my ($dbh, $owns_dbh) = _resolve_dbh(\%args);
    my $dbh_guard = $owns_dbh ? _make_dbh_guard($dbh) : undef;

    my $self = bless {
        program       => $program,
        dbh           => $dbh,
        _owns_dbh     => $owns_dbh,
        _dbh_guard    => $dbh_guard,
        read_only     => $read_only,
        verify_schema => $verify_schema,
        distinct      => $distinct,
        null_policy   => $null_policy,
        max_rows      => $max_rows,
        on_max_rows   => $on_max_rows,
        bindings      => {},
    }, $class;

    if (exists $args{tables} && defined $args{tables}) {
        croak "Option 'tables' must be an arrayref of table binding hashrefs"
            unless ref($args{tables}) eq 'ARRAY';
        $self->bind_tables(@{ $args{tables} });
    }

    return $self;
}

sub program       ($self) {return $self->{program};}
sub dbh           ($self) {return $self->{dbh};}
sub read_only     ($self) {return $self->{read_only};}
sub verify_schema ($self) {return $self->{verify_schema};}
sub distinct      ($self) {return $self->{distinct};}
sub null_policy   ($self) {return $self->{null_policy};}
sub max_rows      ($self) {return $self->{max_rows};}
sub on_max_rows   ($self) {return $self->{on_max_rows};}

sub bindings ($self) {
    return { %{ $self->{bindings} } };
}

sub bind_tables ($self, @specs) {
    for my $spec (@specs) {
        croak "Each table binding must be a hashref"
            unless ref($spec) eq 'HASH';
        $self->bind_table(%$spec);
    }
    return $self;
}

sub bind_table ($self, %spec) {
    my ($pred_name, $table_spec, $columns) = _validate_bind_identity(\%spec);

    my $arity = scalar(@$columns);
    my $key   = "$pred_name/$arity";
    $self->_check_no_conflict($pred_name, $arity, $key) if !$spec{replace};

    my $binding = $self->_build_binding_record($pred_name, $table_spec, $columns, $key, \%spec);
    $self->_verify_binding($binding) if $binding->{verify_schema};

    $self->{program}->generator($pred_name, $arity, $self->_build_generator($binding));
    $self->{program}->set_predicate_metadata(
        $pred_name,
        $arity,
        {
            description     => $binding->{doc},
            args            => $binding->{args},
            ground_required => $binding->{ground_required},
            private         => $binding->{private},
            kind            => 'fact',
            mutable         => 0,
        }
    );

    $self->{bindings}{$key} = $binding;
    return $self;
}

sub _validate_bind_identity ($spec) {
    if ($spec->{writable}) {
        croak
"Writable table bindings (writable => 1) are not yet supported in Logic::Relational::DBI $VERSION";
    }

    my $table_spec = $spec->{table} // $spec->{predicate};
    croak "bind_table requires 'table' or 'predicate'"
        if !defined $table_spec;

    my $pred_name = $spec->{predicate};
    if (!defined $pred_name) {
        if (ref($table_spec) eq 'ARRAY' || $table_spec =~ m{\.}x) {
            croak "bind_table requires explicit 'predicate' when 'table' is schema-qualified";
        }
        $pred_name = $table_spec;
    }

    if ($pred_name !~ m{\A[a-zA-Z_]\w*\z}x) {
        croak "Invalid predicate name '$pred_name': must be a valid identifier";
    }

    my $columns = $spec->{columns};
    if (!$columns || ref($columns) ne 'ARRAY' || !@$columns) {
        croak "bind_table for '$pred_name' requires a non-empty 'columns' arrayref";
    }

    for my $col (@$columns) {
        if (!defined $col || ref($col) || !length $col) {
            croak "Column names in 'columns' must be non-empty strings";
        }
    }

    return ($pred_name, $table_spec, $columns);
}

sub _build_binding_record ($self, $pred_name, $table_spec, $columns, $key, $spec) {    ## no critic (Subroutines::ProhibitManyArgs)
    my $arity       = scalar(@$columns);
    my $null_policy = $spec->{null_policy} // $self->{null_policy};
    my $on_max_rows = $spec->{on_max_rows} // $self->{on_max_rows};
    my $max_rows    = exists $spec->{max_rows} ? $spec->{max_rows} : $self->{max_rows};

    _validate_null_policy($null_policy);
    _validate_on_max_rows($on_max_rows);
    _validate_max_rows($max_rows);

    my $verify =
        exists $spec->{verify_schema} ? ($spec->{verify_schema} ? 1 : 0) : $self->{verify_schema};
    my $norm_args  = _normalize_args($pred_name, $columns, $spec->{args});
    my $ground_req = _normalize_ground_required($pred_name, $arity, $spec->{ground_required});
    my $col_types  = [map {$_->{type} // ''} @$norm_args];

    my $dbh         = $self->{dbh};
    my $quoted_tbl  = _quote_table($dbh, $table_spec);
    my @quoted_cols = map {"${quoted_tbl}." . $dbh->quote_identifier($_)} @$columns;
    my ($fixed_clauses, $fixed_binds) = _compile_fixed_where($dbh, $quoted_tbl, $spec);

    my $distinct    = exists $spec->{distinct} ? ($spec->{distinct} ? 1 : 0) : $self->{distinct};
    my $distinct_kw = $distinct                ? 'DISTINCT '                 : '';
    my $select_list = join(', ', @quoted_cols);

    return {
        key             => $key,
        predicate       => $pred_name,
        arity           => $arity,
        table           => $table_spec,
        quoted_table    => $quoted_tbl,
        columns         => [@$columns],
        quoted_columns  => \@quoted_cols,
        base_select     => "SELECT ${distinct_kw}${select_list} FROM ${quoted_tbl}",
        args            => $norm_args,
        col_types       => $col_types,
        has_coercion    => (scalar(grep {$_ eq 'integer' || $_ eq 'number'} @$col_types) ? 1 : 0),
        doc             => $spec->{doc} // $spec->{description} // '',
        fixed_clauses   => $fixed_clauses,
        fixed_binds     => $fixed_binds,
        distinct        => $distinct,
        null_policy     => $null_policy,
        ground_required => $ground_req,
        private         => ($spec->{private} ? 1 : 0),
        max_rows        => $max_rows,
        on_max_rows     => $on_max_rows,
        verify_schema   => $verify,
    };
}

sub verify_all ($self) {
    for my $key (sort keys %{ $self->{bindings} }) {
        $self->_verify_binding($self->{bindings}{$key});
    }
    return 1;
}

sub _make_dbh_guard ($dbh) {
    return bless { dbh => $dbh }, 'Logic::Relational::DBI::_HandleGuard';
}

sub _resolve_program ($target, %defaults) {
    if (!defined $target) {
        return Logic::Relational::Program->new(
            name        => $defaults{name}        // 'DBIProgram',
            description => $defaults{description} // '',
            version     => $defaults{version}     // '1.0.0',
        );
    }

    if (blessed($target) && $target->isa('Logic::Relational::Program')) {
        return $target;
    }

    if (ref($target)) {
        croak
            "Option 'program' must be a Logic::Relational::Program instance or logic package name";
    }

    if ($target !~ m{\A[a-zA-Z_]\w*(?:::[a-zA-Z_]\w*)*\z}x) {
        croak "Invalid program package name '$target'";
    }

    if (!$target->can('program')) {
        my $file = $target =~ s{::}{/}grx;
        $file .= '.pm';
        if (!exists $INC{$file}) {
            try {
                require $file;
            } catch ($e) {
                croak "Could not load logic package '$target': $e";
            }
        }
    }

    if ($target->can('program')) {
        my $prog = $target->program;
        if (blessed($prog) && $prog->isa('Logic::Relational::Program')) {
            return $prog;
        }
    }

    my $prog;
    {
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict)
        $prog = ${"${target}::PROGRAM"};
    }
    if (blessed($prog) && $prog->isa('Logic::Relational::Program')) {
        return $prog;
    }

    croak
"Package '$target' does not expose a Logic::Relational::Program (expected ->program or \$PROGRAM)";
}

sub _resolve_dbh ($args) {
    my $has_dbh = defined $args->{dbh};
    my $has_dsn = defined $args->{dsn};

    if ($has_dbh && $has_dsn) {
        croak "Specify either 'dbh' or 'dsn', not both";
    }
    if (!$has_dbh && !$has_dsn) {
        croak "Either 'dbh' or 'dsn' is required";
    }

    if ($has_dbh) {
        my $dbh = $args->{dbh};
        croak "Option 'dbh' must be a DBI::db handle"
            unless blessed($dbh) && $dbh->isa('DBI::db');
        return ($dbh, 0);
    }

    my $extra = $args->{dbi_attrs} // {};
    croak "Option 'dbi_attrs' must be a hashref"
        unless ref($extra) eq 'HASH';

    my %attrs = (
        RaiseError => 1,
        AutoCommit => 1,
        PrintError => 0,
        %$extra,
    );

    my $dbh = DBI->connect($args->{dsn}, $args->{user}, $args->{password}, \%attrs);
    if (!$dbh) {
        croak "Failed to connect to '$args->{dsn}': " . (DBI->errstr // 'unknown DBI error');
    }

    return ($dbh, 1);
}

sub _validate_null_policy ($policy) {
    if (!defined $policy || ($policy ne 'skip' && $policy ne 'allow')) {
        croak "Invalid null_policy '$policy': expected 'skip' or 'allow'";
    }
    return 1;
}

sub _validate_on_max_rows ($mode) {
    if (!defined $mode || ($mode ne 'croak' && $mode ne 'truncate')) {
        croak "Invalid on_max_rows '$mode': expected 'croak' or 'truncate'";
    }
    return 1;
}

sub _validate_max_rows ($val) {
    return 1 if !defined $val;
    if (ref($val) || $val !~ m{\A\d+\z}x) {
        croak "Option 'max_rows' must be a non-negative integer";
    }
    return 1;
}

sub _check_no_conflict ($self, $pred_name, $arity, $key) {
    if (exists $self->{bindings}{$key}) {
        croak
"Predicate '$key' is already bound in Logic::Relational::DBI (pass replace => 1 to override)";
    }

    my @existing_clauses = $self->{program}->clauses_for($pred_name, $arity);
    if (@existing_clauses) {
        croak "Predicate '$key' already has clauses in program (pass replace => 1 to override)";
    }

    if (exists $self->{program}{generators}{$key}) {
        croak
"Predicate '$key' already has a generator registered in program (pass replace => 1 to override)";
    }

    return 1;
}

sub _normalize_args ($pred_name, $columns, $args_spec) {
    if (!defined $args_spec) {
        return [map {{ name => $_ }} @$columns];
    }

    croak "Option 'args' for '$pred_name' must be an arrayref"
        unless ref($args_spec) eq 'ARRAY';

    if (scalar(@$args_spec) != scalar(@$columns)) {
        croak
            sprintf("Argument count mismatch for '%s': 'args' has %d entries, but 'columns' has %d",
            $pred_name, scalar(@$args_spec), scalar(@$columns));
    }

    my @norm;
    for my $i (0 .. $#$args_spec) {
        my $entry = $args_spec->[$i];
        if (ref($entry) eq 'HASH') {
            my %copy = %$entry;
            $copy{name} //= $columns->[$i];
            push @norm, \%copy;
        } elsif (defined $entry && !ref($entry)) {
            push @norm, { name => "$entry" };
        } else {
            croak "Invalid 'args' entry at index $i for '$pred_name'";
        }
    }

    return \@norm;
}

sub _normalize_ground_required ($pred_name, $arity, $spec) {
    return [] unless defined $spec;

    croak "Option 'ground_required' for '$pred_name' must be an arrayref of 0-based indices"
        unless ref($spec) eq 'ARRAY';

    my @indices;
    for my $idx (@$spec) {
        if (!defined $idx || ref($idx) || $idx !~ m{\A\d+\z}x || $idx >= $arity) {
            croak "Invalid ground_required index '$idx' for '$pred_name/$arity'";
        }
        push @indices, int($idx);
    }

    return \@indices;
}

sub _quote_table ($dbh, $table_spec) {
    if (ref($table_spec) eq 'ARRAY') {
        if (@$table_spec < 1 || @$table_spec > 3) {
            croak "Table arrayref must contain 1 to 3 identifier parts";
        }
        if (@$table_spec == 1) {
            return $dbh->quote_identifier($table_spec->[0]);
        }
        if (@$table_spec == 2) {
            return $dbh->quote_identifier(undef, $table_spec->[0], $table_spec->[1]);
        }
        return $dbh->quote_identifier($table_spec->[0], $table_spec->[1], $table_spec->[2]);
    }

    if (!defined $table_spec || ref($table_spec) || !length $table_spec) {
        croak "Table name must be a non-empty string or arrayref";
    }

    if ($table_spec =~ m{\.}x) {
        my @parts = split m{\.}x, $table_spec;
        if (@parts == 2) {
            return $dbh->quote_identifier(undef, $parts[0], $parts[1]);
        }
        if (@parts == 3) {
            return $dbh->quote_identifier($parts[0], $parts[1], $parts[2]);
        }
        croak "Invalid qualified table name '$table_spec'";
    }

    return $dbh->quote_identifier($table_spec);
}

sub _compile_fixed_where ($dbh, $quoted_tbl, $spec) {
    my $where_hash = $spec->{where};
    my $where_sql  = $spec->{where_sql};
    my @clauses;
    my @binds;

    if (defined $where_hash) {
        croak "Option 'where' must be a hashref"
            unless ref($where_hash) eq 'HASH';

        for my $col (sort keys %$where_hash) {
            my $qcol = "${quoted_tbl}." . $dbh->quote_identifier($col);
            my $val  = $where_hash->{$col};

            if (!defined $val) {
                push @clauses, "$qcol IS NULL";
            } elsif (ref($val) eq 'ARRAY') {
                if (!@$val) {
                    push @clauses, '1 = 0';
                } else {
                    my $placeholders = join(', ', ('?') x scalar(@$val));
                    push @clauses, "$qcol IN ($placeholders)";
                    push @binds,   @$val;
                }
            } elsif (!ref($val)) {
                push @clauses, "$qcol = ?";
                push @binds,   $val;
            } else {
                croak "Unsupported value reference in 'where' for column '$col'";
            }
        }
    }

    if (defined $where_sql) {
        if (ref($where_sql) eq 'ARRAY') {
            if (@$where_sql < 1 || !defined $where_sql->[0] || !length $where_sql->[0]) {
                croak "Option 'where_sql' arrayref must start with a non-empty SQL fragment";
            }
            my ($frag, @extra_binds) = @$where_sql;
            push @clauses, "($frag)";
            push @binds,   @extra_binds;
        } elsif (!ref($where_sql) && length $where_sql) {
            push @clauses, "($where_sql)";
        } else {
            croak "Option 'where_sql' must be a SQL string or [ \$sql, \@bind_values ] arrayref";
        }
    }

    return (\@clauses, \@binds);
}

sub _verify_binding ($self, $binding) {
    my $dbh      = $self->{dbh};
    my $cols_sql = join(', ', @{ $binding->{quoted_columns} });
    my @clauses  = ('1 = 0', @{ $binding->{fixed_clauses} });
    my $sql = "SELECT $cols_sql FROM $binding->{quoted_table} WHERE " . join(' AND ', @clauses);

    my $sth;
    try {
        $sth = $dbh->prepare($sql);
        if (!$sth) {
            croak $dbh->errstr // 'prepare failed';
        }
        my $ok = $sth->execute(@{ $binding->{fixed_binds} });
        if (!$ok) {
            croak $sth->errstr // $dbh->errstr // 'execute failed';
        }
        $sth->finish;
    } catch ($err) {
        croak "Schema verification failed for predicate '$binding->{key}' "
            . "(table '$binding->{quoted_table}'): $err";
    }

    return 1;
}

sub _build_generator ($self, $binding) {
    my $dbh       = $self->{dbh};
    my $dbh_guard = $self->{_dbh_guard};

    return sub (@reified_args) {

        # Keep owned DBI handle alive for as long as this generator is registered
        my $keep_guard = $dbh_guard;

        _enforce_ground_required($binding, \@reified_args);

        my ($possible, $clauses, $binds) = _compile_call_where($binding, \@reified_args);
        return sub {return undef;}
            if !$possible;

        my $sql = $binding->{base_select};
        if (@$clauses) {
            $sql .= ' WHERE ' . join(' AND ', @$clauses);
        }

        my $rows = _execute_binding_query($dbh, $binding, $sql, $binds);

        my $idx   = 0;
        my $count = scalar(@$rows);
        return sub {
            return undef if $idx >= $count;
            return $rows->[$idx++];
        };
    };
}

sub _enforce_ground_required ($binding, $reified_args) {
    for my $req_idx (@{ $binding->{ground_required} }) {
        if (_is_logic_var($reified_args->[$req_idx])) {
            my $arg_name = $binding->{args}[$req_idx]{name} // "arg$req_idx";
            croak "Predicate '$binding->{key}' requires ground argument $req_idx ('$arg_name')";
        }
    }
    return 1;
}

sub _compile_call_where ($binding, $reified_args) {
    my $quoted_cols = $binding->{quoted_columns};
    my $null_policy = $binding->{null_policy};

    my @clauses = @{ $binding->{fixed_clauses} };
    my @binds   = @{ $binding->{fixed_binds} };
    my %var_first_col;

    for my $i (0 .. $binding->{arity} - 1) {
        my $arg  = $reified_args->[$i];
        my $qcol = $quoted_cols->[$i];

        if (_is_logic_var($arg)) {
            push @clauses, "$qcol IS NOT NULL" if $null_policy eq 'skip';
            my $vid = _var_identity($arg);
            if (defined $vid) {
                if (exists $var_first_col{$vid}) {
                    push @clauses, "$var_first_col{$vid} = $qcol";
                } else {
                    $var_first_col{$vid} = $qcol;
                }
            }
        } elsif (!defined $arg) {
            return (0, [], []) if $null_policy eq 'skip';
            push @clauses, "$qcol IS NULL";
        } elsif (ref($arg)) {
            if (blessed($arg) && $arg->isa('Logic::Relational::Atom')) {
                push @clauses, "$qcol = ?";
                push @binds,   $arg->value;
            } else {
                return (0, [], []);
            }
        } else {
            push @clauses, "$qcol = ?";
            push @binds,   $arg;
        }
    }

    return (1, \@clauses, \@binds);
}

sub _execute_binding_query ($dbh, $binding, $sql, $binds) {
    my $key      = $binding->{key};
    my $max_rows = $binding->{max_rows};

    my $sth = $dbh->prepare_cached($sql, undef, 3);
    if (!$sth) {
        croak "DBI prepare_cached failed for '$key': " . ($dbh->errstr // 'unknown error');
    }

    my $exec_ok = $sth->execute(@$binds);
    if (!$exec_ok) {
        my $err = $sth->errstr // $dbh->errstr // 'unknown error';
        $sth->finish;
        croak "DBI execute failed for '$key': $err";
    }

    my $fetch_limit = ($max_rows && $max_rows > 0) ? $max_rows + 1 : undef;
    my $rows        = $sth->fetchall_arrayref(undef, $fetch_limit);
    my $fetch_err   = $sth->errstr;
    $sth->finish;

    if (!defined $rows) {
        croak "DBI fetch failed for '$key': " . ($fetch_err // $dbh->errstr // 'unknown error');
    }

    if ($max_rows && $max_rows > 0 && scalar(@$rows) > $max_rows) {
        if ($binding->{on_max_rows} eq 'croak') {
            croak "Query on DB-backed predicate '$key' exceeded max_rows limit ($max_rows)";
        }
        pop @$rows;
    }

    _coerce_rows($rows, $binding->{col_types}) if $binding->{has_coercion};
    return $rows;
}

sub _is_logic_var ($val) {
    return blessed($val) && $val->isa('Logic::Relational::Variable') ? 1 : 0;
}

sub _var_identity ($var) {
    return undef unless _is_logic_var($var);
    if ($var->can('id')) {
        return $var->id;
    }
    return refaddr($var);
}

sub _coerce_rows ($rows, $col_types) {
    my $ncols = scalar(@$col_types);
    for my $row (@$rows) {
        for my $i (0 .. $ncols - 1) {
            my $v = $row->[$i];
            next unless defined $v;
            my $type = $col_types->[$i];
            if ($type eq 'integer') {
                $row->[$i] = int($v);
            } elsif ($type eq 'number') {
                $row->[$i] = 0 + $v;
            }
        }
    }
    return;
}

{

    package Logic::Relational::DBI::_HandleGuard;    ## no critic (Modules::ProhibitMultiplePackages)

    use v5.38;
    use feature 'try';
    no warnings 'experimental::try';

    sub DESTROY ($self) {
        if ($self->{dbh}) {
            try {
                $self->{dbh}->disconnect;
            } catch ($e) {

                # Ignore errors during global destruction
            }
        }
        return;
    }
}

1;

__END__

=head1 AUTHOR

Matt Johnson, C<< <mjohnson@affectivesilicon.com> >>

=head1 AI

This module was developed with assistance from Gemini 4 Neon.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Matt Johnson.

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

=cut
