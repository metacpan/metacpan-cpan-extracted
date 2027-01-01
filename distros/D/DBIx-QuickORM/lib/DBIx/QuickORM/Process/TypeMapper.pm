package DBIx::QuickORM::Process::TypeMapper;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use Object::HashBase qw{
    <dialect
    <types
    <column_types
    +info
    +rules
    +takers
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Process::TypeMapper - Choose the type of a field, and the column type of a column.

=head1 DESCRIPTION

A dialect lists the column types of its database, and a type lists the ones it
can use. This class compares the two. It decides which type the ORM gives to a
field, and which column type schema building writes for a column that has a
C<type> and no C<db_type>. An ORM creates its mapper when it first connects.

=head1 SYNOPSIS

=for highlighter language=perl

    use DBIx::QuickORM::Dialect;
    use DBIx::QuickORM::Process::TypeMapper;
    use DBIx::QuickORM::Type::JSON;
    use DBIx::QuickORM::Type::UUID;

    my $mysql  = DBIx::QuickORM::Dialect->for_name('mysql');
    my $mapper = DBIx::QuickORM::Process::TypeMapper->new(
        dialect => $mysql,
        types   => ['DBIx::QuickORM::Type::UUID', 'DBIx::QuickORM::Type::JSON'],
    );

    my $db_type = $mapper->db_type_for({name => 'id', type => 'DBIx::QuickORM::Type::UUID'});    # 'binary(16)'

    my $facts = $mysql->field_facts('binary(16)');
    my $uuid  = $mapper->orm_type_for('owner_uuid', $facts);    # 'DBIx::QuickORM::Type::UUID'
    my $none  = $mapper->orm_type_for('digest',     $facts);    # undef

=head1 ATTRIBUTES AND METHODS

=over 4

=item $mapper = DBIx::QuickORM::Process::TypeMapper->new(%args)

B<Arguments:>

=over 4

=item * dialect => $dialect - Required: Instance of L<DBIx::QuickORM::Dialect>.

=item * types => \@classes - Optional: The loaded type classes that C<orm_type_for()> tries, in order. The default is an empty list.

=item * column_types => \%column_types - Optional: The column types that one ORM changes. See L<DBIx::QuickORM/CONSTRUCTION>.

=back

=item $dialect = $mapper->dialect

Returns the L<DBIx::QuickORM::Dialect> instance.

=item \@classes = $mapper->types

Returns an arrayref of the type classes that C<orm_type_for()> tries, in order.

=item \%column_types = $mapper->column_types

Returns a hashref of the column types that the ORM changes, by common name.

=back

=cut

sub init {
    my $self    = shift;
    my $dialect = $self->{+DIALECT} or croak "'dialect' is required";
    $self->{+TYPES}        //= [];
    $self->{+COLUMN_TYPES} //= {};
    $self->{+INFO}  = $dialect->type_info;
    $self->{+RULES} = [map { $self->_rules($_) } @{$self->{+TYPES}}];
}

# What orm_type_for() needs to know about one type class.
sub _rules {
    my $self    = shift;
    my ($class) = @_;
    my $dialect = $self->{+DIALECT};
    my $info    = $class->type_info;

    my @claims = map {
        ref($_) eq 'HASH'
            ? do { my $mine = $dialect->pick_value($_); ref($mine) ? @$mine : $mine // () }
            : $_
    } @{$info->{claims} // []};

    # A pattern takes a field only if its column can hold the values. That is a column of a type in db_types, or of the
    # dialect's own column type for that name, such as text for 'decimal' on SQLite. column_types is not used here, since
    # it never changes which types the existing columns get.
    my @fits;
    for my $entry (@{$info->{db_types} // []}) {
        my ($name, $size) = $self->_split($entry);
        my $common = defined($size) ? undef : $self->{+INFO}->{common_map}->{lc $name};
        push @fits => [$dialect->affinity($name), $size, $name, $common];
        push @fits => [$dialect->affinity($common), ($dialect->base_type($common))[1], $common] if defined $common;
    }

    # The column types that schema building writes for the type's common names, in the form that _takers() compares.
    my %writes;
    for my $name (@{$info->{common_names} // []}) {
        my $common = $self->{+INFO}->{common_map}->{$name} // next;
        $writes{join '.' => grep { defined } $dialect->base_type($common)} = 1;
    }

    return {class => $class, claims => {map { lc($_) => 1 } @claims}, writes => \%writes, fits => \@fits, patterns => $info->{patterns} // []};
}

# Splits 'varchar.36' into a name and a size.
sub _split { $_[1] =~ m/^(.*)\.(\d+)\z/s ? ($1, $2) : ($_[1], undef) }

# The category that the dialect lists for the first of these column types that has one, or undef.
sub _category {
    my $self    = shift;
    my $dialect = $self->{+DIALECT};
    my ($first) = map { ($dialect->type_facts(($dialect->base_type($_))[0]) // {})->{category} // () } grep { defined } @_;
    return $first;
}

=pod

=over 4

=item $class = $mapper->orm_type_for($name, \%field)

Returns the first class in C<types> that takes the field. Returns undef if no
class takes it. A type takes a field when one of these is true:

=over 4

=item *

The field's column type is in the type's C<claims>.

=item *

One of the type's C<patterns> matches the field's name, and the column holds
the same sort of data as one of the type's C<db_types>. If such an entry is a
common name, the dialect's column type for it also counts, such as C<text> for
C<decimal> on SQLite. If both have a size, the sizes must be equal. If the type
has no C<db_types>, a matching name is enough.

=item *

One of the type's C<patterns> matches the field's name, and the field's column
type is the one that the dialect uses for one of the type's C<common_names>.
The UUID type takes a C<HASHTYPE(16 BYTE)> field named C<uuid> on Exasol for
this reason.

=back

B<Arguments:>

=over 4

=item 1.

$name - Required: The field name.

=item 2.

\%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>).

=back

B<NOTES:>

=over 4

=item 1.

An array field gets no type.

=item 2.

Text, dates, JSON, UUIDs, and enums all have the affinity C<string>. A plain text column can hold any of them. For any other column type with this affinity that the dialect lists, the entry in C<db_types> must have the same C<category> (L<DBIx::QuickORM::Dialect>). L<DBIx::QuickORM::Dialect::Generic> lists no column types.

=back

=back

=cut

sub orm_type_for {
    my $self = shift;
    my ($name, $field) = @_;

    # Only the patterns depend on the field's name, so the rest is worked out once for each column type.
    my $kind = join "\0" => map { $field->{$_} // '' } qw/db_type type affinity size time/;
    for my $taker (@{$self->{+TAKERS}->{$kind} //= $self->_takers($field)}) {
        my ($class, $patterns) = @$taker;
        return $class if !$patterns || grep { $name =~ $_ } @$patterns;
    }
    return undef;
}

# The classes that can take a field with the column type of this one, as [$class, \@patterns] in the order to try them.
# A class that claims the column type has no patterns, because it takes the field whatever its name is.
sub _takers {
    my $self = shift;
    my ($field) = @_;

    my $db_type = $field->{db_type} // $field->{type} // '';
    return [] if $db_type =~ m/\[\d*\]\z/;

    # A claim names the column type itself, or the type that it is another name for. The size comes from db_type, since
    # MySQL leaves the size of an integer out of the field's record.
    my ($base, $size) = $self->{+DIALECT}->base_type($db_type);
    my $type  = $field->{type}                      // $base;
    my $facts = $self->{+INFO}->{db_types}->{$type} // {};      # looked up apart, so an unlisted type is not added to the list
    my @names = ($type, $facts->{alias_of} // ());
    push @names => map { "$_.$size" } @names if defined $size;

    my $category = $field->{time} ? 'time' : $self->_category($type);
    my @takers;
    for my $rules (@{$self->{+RULES}}) {
        return [@takers, [$rules->{class}]] if grep { $rules->{claims}->{$_} } @names;
        next unless @{$rules->{patterns}};
        push @takers => [$rules->{class}, $rules->{patterns}] if (grep { $rules->{writes}->{$_} } @names) || $self->_fits($rules, $field->{affinity} // '', $field->{size} // $size, $category);
    }
    return \@takers;
}

# Dates, JSON, enums and more have the affinity 'string', as text has. A text column can hold any of them, but a column
# of one of those types holds only its own sort of data. Only affinity and size count for a type that is not listed.
sub _fits {
    my $self = shift;
    my ($rules, $affinity, $size, $category) = @_;
    return 1 unless @{$rules->{fits}};
    my $any = $affinity ne 'string' || ($category // 'string') eq 'string';
    return scalar grep { $_->[0] eq $affinity && (!$size || !$_->[1] || $size == $_->[1]) && ($any || ($self->_category(@$_[2, 3]) // $category) eq $category) } @{$rules->{fits}};
}

=pod

=over 4

=item $db_type = $mapper->db_type_for(\%column)

=item $db_type = $mapper->db_type_for(\%column, $what)

Returns the column type to write for a column. The first of these that is set for
this database is used:

=over 4

=item 1.

The column's own C<db_type>.

=item 2.

The C<column_types> entry for one of the type's C<common_names>.

=item 3.

The type's C<dialects> entry for this dialect.

=item 4.

The dialect's C<common_map> entry for one of the type's C<common_names>.

=item 5.

The first of the type's C<db_types> that the database has. An entry with no size,
such as C<text>, may also be a common name. If that name is in C<column_types> or
C<common_map>, the column type given there is used.

=back

B<Arguments:>

=over 4

=item 1.

\%column - Required: A hashref with the column's C<name>, and a C<type> or a C<db_type>. C<type> is a loaded type class. C<db_type> is a column type, or a hashref of dialect keys to column types.

=item 2.

$what - Optional: The text that identifies the column in an error, such as C<The column 'id' of the table 'users'>. The default has only the column's C<name>.

=back

B<NOTES:>

=over 4

=item 1.

Croaks if no column type is found.

=item 2.

If the entry for a common name in C<column_types> is undef, that name is skipped in every step.

=back

=back

=cut

sub db_type_for {
    my $self = shift;
    my ($column, $what) = @_;
    my $dialect = $self->{+DIALECT};
    my $given   = $dialect->pick_value($column->{db_type});
    return $given if defined $given;

    $what = ($what // "The column '$column->{name}'") . " has no type for " . $dialect->name;
    my $type = $column->{type} or croak "$what. Give it a 'db_type'";
    croak "$what, and $type does not compose DBIx::QuickORM::Role::Type. Give the column a 'db_type'" unless $type->can('type_info');
    my $info = $type->type_info;

    my ($mine, $common) = ($self->{+COLUMN_TYPES}, $self->{+INFO}->{common_map} // {});
    my @names = grep { !exists($mine->{$_}) || defined $mine->{$_} } @{$info->{common_names} // []};
    my $found;
    defined($found = $dialect->pick_value($mine->{$_}))             and return $found for @names;
    defined($found = $dialect->pick_value($info->{dialects} // {})) and return $found;
    defined($found = $common->{$_})                                 and return $found for @names;
    defined($found = $self->_db_type($_))                           and return $found for @{$info->{db_types} // []};

    my @tried = (@{$info->{common_names} // []}, @{$info->{db_types} // []});
    croak "$what (" . (@tried ? "no column type found for any of the names that $type uses: " . join(', ' => @tried) : "db_type_map() on $type lists no column types") . "). Give it a 'db_type'";
}

# Writes one entry of a type's db_types, or returns undef if the database has no such type. An entry with a size, such as
# 'binary.16', always means the column type of that name. One with no size may be a common name too, and on MySQL the
# common name 'binary' is a longblob, which takes no size.
sub _db_type {
    my $self = shift;
    my ($name, $size) = $self->_split(@_);
    $name = lc($name);    # the names in the maps are lower case
    my $facts = $self->{+DIALECT}->type_facts($name);

    if (defined $size) {
        return undef unless $facts && (($facts->{args} // [])->[0] // '') eq 'size';
        return undef if defined($facts->{max_size}) && $size > $facts->{max_size};
        return "$name($size)";
    }

    my $mine = $self->{+COLUMN_TYPES};
    return undef if exists($mine->{$name}) && !defined $mine->{$name};
    return $self->{+DIALECT}->pick_value($mine->{$name}) // $self->{+INFO}->{common_map}->{$name} // ($facts && !$facts->{needs} ? $name : undef);
}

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
