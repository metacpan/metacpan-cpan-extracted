package DBIx::QuickORM::Process::InstallAccessors;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use mro ();

use DBIx::QuickORM::Util qw/croak_at rethrow_at/;

# Names an accessor, so that stack traces and debug mode show it. Without Sub::Util, as before Perl 5.22, they show
# __ANON__ instead.
my $NAME = eval { require Sub::Util; \&Sub::Util::set_subname } || sub { $_[1] };

use Object::HashBase qw{
    <map
    <classes
    <absent
    +class
    +taken
    +renamed
    +explicit
    +fk_names
    +planned
    +reverse_links
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Process::InstallAccessors - Add field and foreign key accessors to row classes.

=head1 DESCRIPTION

This module is internal to this distribution. It installs accessors on the
row classes that turn them on, when L<DBIx::QuickORM> finishes its database
map.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $map = $install->map

Returns the finished L<DBIx::QuickORM::Map>.

=item \%classes = $install->classes

Returns the classes to install accessors on, as
C<< {$class => {table => $table, generate => $bool}} >>. With a true
C<generate>, the class gets an accessor for each field and each single-field
foreign key of its table. It also gets an accessor for each single-field
foreign key that references its table.

=item \%tables = $install->absent

Returns the tables that may be missing from the map, as C<< {$table => 1} >>.
If an explicit foreign key entry points to one of these tables, the accessor
is still installed, and it croaks when it is called. The ORM passes the
elective tables that are not in the database.

B<NOTES:>

=over 4

=item 1.

The C<map> and C<classes> arguments to C<new()> are required.

=back

=back

=cut

sub init {
    my $self = shift;
    croak "'map' is required"                      unless $self->{+MAP};
    croak "'classes' must be a hashref of classes" unless ref($self->{+CLASSES}) eq 'HASH';
}

=pod

=over 4

=item $install->install

Installs the accessors on each class. Subclasses go before their parents, and
name order breaks ties. A name the class can already call is skipped, so a
method is never replaced. Every class's entries are checked before any
accessor is installed, so a croak leaves no class changed.

=back

=cut

sub install {
    my $self = shift;

    # A subclass goes before its parents, so a name it would inherit does not stop it from getting its own accessor.
    my %depth = map { $_ => scalar @{mro::get_linear_isa($_)} } keys %{$self->{+CLASSES}};
    my @plans;
    for my $class (sort { $depth{$b} <=> $depth{$a} || $a cmp $b } keys %depth) {
        my $spec = $self->{+CLASSES}->{$class};
        $self->{+CLASS}    = $class;
        $self->{+TAKEN}    = {};
        $self->{+RENAMED}  = {};
        $self->{+EXPLICIT} = {};
        $self->{+FK_NAMES} = {};
        push @plans => [$class, $self->{+PLANNED} = []];

        $self->_explicit_fields($spec->{table}) if $class->can('qorm_field_accessors');
        $self->_explicit_fks($spec->{table})    if $class->can('qorm_fk_accessors');
        next unless $spec->{generate};

        $self->_field_names($spec->{table});
        $self->_link_names(grep { !$self->{+EXPLICIT}->{$_->[3]} && $self->{+MAP}->table_ref($_->[1]) } $self->_forward_links($spec->{table}));
        $self->_link_names(grep { !$self->{+EXPLICIT}->{$_->[3]} } $self->_reverse_links($spec->{table}));
    }

    no strict 'refs';
    for my $plan (@plans) {
        my ($class, $planned) = @$plan;
        *{"${class}::$_->[0]"} = $NAME->("${class}::$_->[0]", $_->[1]) for grep { !$class->can($_->[0]) } @$planned;
    }

    return;
}

# {field => name} entries rename a field's accessor, so the field gets no generated accessor under its own name.
sub _explicit_fields {
    my $self    = shift;
    my ($table) = @_;
    my $fields  = $self->{+MAP}->table_ref($table)->{fields};

    for my $entry ($self->{+CLASS}->qorm_field_accessors) {
        my ($field, $name) = $self->_entry_pair(field_accessors => $table, $entry);
        $self->_entry_croak(field_accessors => $table, $entry, "names the field '$field', which the table does not have") unless $fields->{$field};
        $self->_check_name(field_accessors => $table, $entry, $name // $field);
        $self->{+RENAMED}->{$field} = 1 if defined $name;
        $self->_add($name // $field, $self->_field_accessor($field, $name // $field));
    }
}

sub _explicit_fks {
    my $self = shift;
    my ($table) = @_;

    for my $entry ($self->{+CLASS}->qorm_fk_accessors) {
        my ($key, $value) = $self->_entry_pair(fk_accessors => $table, $entry);
        my ($name, $other, $link, $id) = ref($value) ? ($key, $self->_entry_link($table, $entry, $value)) : $self->_entry_field($table, $entry, $key, $value);

        $self->_check_name(fk_accessors => $table, $entry, $name);
        my $holds = join "\0" => $other, map { ($_, $link->{$_}) } sort keys %$link;
        my $had   = $self->{+FK_NAMES}->{$name} //= $holds;
        $self->_entry_croak(fk_accessors => $table, $entry, "names the accessor '$name', which another entry already uses for a different foreign key") if $had ne $holds;

        # No id means an elective table the database lacks.
        $self->{+EXPLICIT}->{$id} = 1 if defined $id;
        $self->_add($name, $self->_fk_accessor($name, $other, $link));
    }
}

# A field name, or {field => name}: the single-field foreign key of the table on that field.
sub _entry_field {
    my $self = shift;
    my ($table, $entry, $field, $name) = @_;
    $self->_entry_croak(fk_accessors => $table, $entry, "names the field '$field', which the table does not have") unless $self->{+MAP}->table_ref($table)->{fields}->{$field};

    my @found = $self->_without_partitions(grep { exists $_->[2]->{$field} } $self->_forward_links($table));
    $self->_entry_croak(fk_accessors => $table, $entry, "names the field '$field', which is not a single-field foreign key") unless @found;
    $self->_entry_croak(fk_accessors => $table, $entry, "names the field '$field', which has more than one foreign key. Choose one with {name => [\$table, link => \\%link]}") if @found > 1;

    my ($default, $other, $link, $id) = @{$found[0]};
    $self->_absent($table, $entry, $other);
    return ($name // $default, $other, $link, $id);
}

# [$table, link => \%link]: the foreign key between the two tables that %link names, in either direction.
sub _entry_link {
    my $self = shift;
    my ($table, $entry, $spec) = @_;
    my $map = $self->{+MAP};

    $self->_entry_croak(fk_accessors => $table, $entry, "must be an arrayref of [\$table, link => \\%link]") unless ref($spec) eq 'ARRAY' && @$spec % 2 && defined($spec->[0]) && !ref($spec->[0]);
    my ($other, %args) = @$spec;
    my @bad = sort grep { $_ ne 'link' } keys %args;
    $self->_entry_croak(fk_accessors => $table, $entry, "has the unknown key(s) " . join(', ' => @bad) . ". Only 'link' is supported") if @bad;
    my $link = $args{link};
    $self->_entry_croak(fk_accessors => $table, $entry, "needs 'link', a hashref of {this table's field => the other table's field}") unless ref($link) eq 'HASH' && %$link && !grep { !defined($_) || ref($_) } values %$link;
    return ($other, {%$link}) if $self->_absent($table, $entry, $other);

    my $want = $self->_pairs($link);
    for my $have (@{($map->table_ref($table)->{fk} // {})->{$other} // []}) {
        return ($other, {%$link}, $self->_link_id($table, $other, $have)) if $self->_pairs($have) eq $want;
    }
    for my $have (@{($map->table_ref($other)->{fk} // {})->{$table} // []}) {
        return ($other, {%$link}, $self->_link_id($other, $table, $have)) if $self->_pairs({reverse %$have}) eq $want;
    }
    $self->_entry_croak(fk_accessors => $table, $entry, "gives a link that matches no foreign key between '$table' and '$other'");
}

# Returns true if the other table is missing from the map and listed in absent. Croaks if it is missing and not listed.
sub _absent {
    my $self = shift;
    my ($table, $entry, $other) = @_;
    return 0 if $self->{+MAP}->table_ref($other);
    return 1 if ($self->{+ABSENT} // {})->{$other};
    $self->_entry_croak(fk_accessors => $table, $entry, "names the table '$other', which is not in the database map");
}

# A field name, or a hashref of one pair.
sub _entry_pair {
    my $self = shift;
    my ($what, $table, $entry) = @_;
    return ($entry) if defined($entry)       && !ref($entry)       && length($entry);
    return %$entry  if ref($entry) eq 'HASH' && keys(%$entry) == 1 && defined((values %$entry)[0]);
    $self->_entry_croak($what, $table, $entry, "must be a field name or a hashref of one pair");
}

# Perl calls these itself.
my %RESERVED = map { $_ => 1 } qw/DESTROY AUTOLOAD CLONE/;

sub _check_name {
    my $self = shift;
    my ($what, $table, $entry, $name) = @_;
    $self->_entry_croak($what, $table, $entry, "names the accessor '$name', which is not a Perl identifier") unless !ref($name) && $name =~ m/\A[A-Za-z_]\w*\z/a;
    $self->_entry_croak($what, $table, $entry, "names the accessor '$name', which Perl calls itself") if $RESERVED{$name};
}

sub _entry_croak {
    my $self = shift;
    my ($what, $table, $entry, $msg) = @_;
    croak "The $what entry " . $self->_entry_text($entry) . " of $self->{+CLASS} (for the table '$table') $msg";
}

sub _entry_text {
    my $self = shift;
    my ($e) = @_;
    return defined($e) ? "'$e'" : 'undef' unless ref $e;
    return '{' . join(', ' => map { "$_ => " . $self->_entry_text($e->{$_}) } sort keys %$e) . '}' if ref($e) eq 'HASH';
    return '[' . join(', ' => map { $self->_entry_text($_) } @$e) . ']'                            if ref($e) eq 'ARRAY';
    return "$e";
}

sub _pairs {
    join "\0" => map { ($_, $_[1]->{$_}) } sort keys %{$_[1]};
}

# A foreign key as stored in the map: the table that holds it, the table it points at, and its fields.
sub _link_id {
    my $self = shift;
    my ($from, $to, $link) = @_;
    return join "\0" => $from, $to, $self->_pairs($link);
}

sub _field_names {
    my $self    = shift;
    my ($table) = @_;
    my $renamed = $self->{+RENAMED};

    $self->_add($_, $self->_field_accessor($_, $_)) for sort grep { !$renamed->{$_} } keys %{$self->{+MAP}->table_ref($table)->{fields}};
}

# The single-field foreign keys of the table, as [$name, $other_table, \%link, $link_id] with %link given as
# {row field => other table's field}. The other table may be outside the map.
sub _forward_links {
    my $self    = shift;
    my ($table) = @_;
    my $fks     = $self->{+MAP}->table_ref($table)->{fk} // {};

    my @links;
    for my $other (sort keys %$fks) {
        for my $link (grep { keys(%$_) == 1 } @{$fks->{$other}}) {
            my ($field) = keys %$link;
            push @links => [$self->_forward_name($field), $other, {%$link}, $self->_link_id($table, $other, $link)];
        }
    }
    return @links;
}

# The single-field foreign keys of any table that point at the table, in the same form. The first call collects them for
# every table, because looking through all tables for each table is slow when there are hundreds.
sub _reverse_links {
    my $self = shift;
    my ($table) = @_;

    my $links = $self->{+REVERSE_LINKS} //= do {
        my $map = $self->{+MAP};
        my %to;
        for my $other (sort keys %{$map->tables}) {
            my $fks = $map->table_ref($other)->{fk} // {};
            for my $target (keys %$fks) {
                for my $link (grep { keys(%$_) == 1 } @{$fks->{$target}}) {
                    my ($field) = keys %$link;
                    push @{$to{$target}} => ["${other}_via_" . $self->_strip_suffix($field), $other, {$link->{$field} => $field}, $self->_link_id($other, $target, $link)];
                }
            }
        }
        \%to;
    };
    return @{$links->{$table} // []};
}

sub _strip_suffix { $_[1] =~ s/(?<=.)_(?:id|uuid)\z//r }

sub _forward_name {
    my $self    = shift;
    my ($field) = @_;
    my $name    = $self->_strip_suffix($field);
    return $name eq $field ? "${field}_row" : $name;
}

# PostgreSQL copies a foreign key to a partitioned table for each of its partitions, so the copies give way to the key
# itself.
sub _without_partitions {
    my $self  = shift;
    my @links = @_;
    my @whole = grep { !($self->{+MAP}->table_ref($_->[1]) // {})->{partition} } @links;
    return @whole ? @whole : @links;
}

# A name that two links would get goes to neither.
sub _link_names {
    my $self  = shift;
    my @links = @_;

    my %by_name;
    push @{$by_name{$_->[0]}} => $_ for @links;
    for my $name (sort keys %by_name) {
        my @named = $self->_without_partitions(@{$by_name{$name}});
        next if @named > 1;
        my (undef, $other, $link) = @{$named[0]};
        $self->_add($name, $self->_fk_accessor($name, $other, $link));
    }
}

# Plans the accessor unless the name is not a Perl identifier, Perl reserves it, or an earlier step took it. install()
# skips it if the class can already call it.
sub _add {
    my $self = shift;
    my ($name, $code) = @_;

    return if $name !~ m/\A[A-Za-z_]\w*\z/a || $RESERVED{$name};
    return if $self->{+TAKEN}->{$name}++;
    push @{$self->{+PLANNED}} => [$name, $code];
    return;
}

my %FIELD_ARGS = (raw => 1, set => 1, cas => 1);

# The accessor holds only the field name. Errors from the row's methods report at the accessor's caller.
sub _field_accessor {
    my $self = shift;
    my ($field, $accessor) = @_;
    my $name = "$accessor()";

    return sub {
        my $row = shift;
        local $@;    # a caller may still be reading $@ from an earlier failure
        my $out;

        unless (@_) {
            eval { $out = $row->field($field); 1 } or rethrow_at([caller], $name, $@);
            return $out;
        }

        croak_at([caller], "$name takes options, such as set => \$value, not a lone value") if @_ == 1;
        croak_at([caller], "Odd number of arguments to $name")                              if @_ % 2;
        my %args = @_;
        my @bad  = sort grep { !$FIELD_ARGS{$_} } keys %args;
        croak_at([caller], "Unknown argument(s) to $name: " . join(', ' => @bad) . ". It takes: " . join(', ' => sort keys %FIELD_ARGS)) if @bad;

        my ($set, $cas) = (exists($args{set}), exists($args{cas}));
        croak_at([caller], "$name takes 'set' or 'cas', not both")                    if $set               && $cas;
        croak_at([caller], "$name takes 'raw' only to read, not with 'set' or 'cas'") if exists($args{raw}) && ($set || $cas);

        croak_at([caller], "$name cannot compare: '$field' was not fetched with the row. Read it first with $name, or select it with fields()") if $cas && !exists $row->row_data->{$field};

        my $ok = eval {
            if    ($set)       { $out = $row->update({$field => $args{set}}) ? 1 : 0 }
            elsif ($cas)       { $out = $row->cas_update({$field => $args{cas}}) ? 1 : 0 }
            elsif ($args{raw}) { $out = $row->raw_field($field) }
            else               { $out = $row->field($field) }
            1;
        };
        rethrow_at([caller], $name, $@) unless $ok;
        return $out;
    };
}

# The accessor holds only the other table and the link. Through a one-row link (to the other table's primary key or a
# unique key) the accessor returns the row or undef. Through a many-row link it returns the follow_fk() handle. ORMs can
# share the class, so each call asks the row's own ORM whether an elective table is there.
sub _fk_accessor {
    my $self = shift;
    my ($accessor, $other, $link) = @_;
    my $name   = "$accessor()";
    my @fields = sort keys %$link;
    my $id     = DBIx::QuickORM->_plan_id($other, $link);

    return sub {
        my $row = shift;
        local $@;    # a caller may still be reading $@ from an earlier failure
        croak_at([caller], "$name takes no arguments") if @_;

        my $orm = $row->orm;
        my ($out, $lacks);
        my $ok = eval {
            # Building a follow_fk() handle takes longer than finding the row in the row cache, so a link to a primary
            # key reads the row by that key. A class with its own follow_fk() still gets that called.
            if (my $key = $row->can('follow_fk') == \&DBIx::QuickORM::Role::Row::follow_fk && $orm->_link_key($row, $id)) {
                $out = $orm->_row($other, $orm->connection->_row_by_pk($other, $key)) unless grep { !defined } values %$key;
            }
            elsif (!($lacks = $orm->_lacks_elective($other))) {
                # raw_fields() loads link fields that the row did not fetch, so later calls find them in the row.
                $row->raw_fields(@fields);
                $out = $row->follow_fk($other, link => $link);
                $out = $out->only if ($out->state // '') eq 'single';
            }
            1;
        };
        rethrow_at([caller], $name, $@) unless $ok;
        croak_at([caller], "Elective table '$other' is not present on this database, so method $name cannot be used") if $lacks;
        return $out;
    };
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
