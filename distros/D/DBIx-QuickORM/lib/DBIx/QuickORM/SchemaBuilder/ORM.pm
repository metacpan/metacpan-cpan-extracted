package DBIx::QuickORM::SchemaBuilder::ORM;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use Object::HashBase qw{
    +settings
    +extensions
    +header
    +footer
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SchemaBuilder::ORM - Session settings, extensions, and extra SQL for schema building.

=head1 DESCRIPTION

A C<schema> block inside an C<orm> block is passed this builder (see
L<DBIx::QuickORM::DSL>). Use it to add session settings, extensions, and SQL
that runs before or after the tables.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

    orm {
        schema {
            my $builder = shift;
            $builder->setting(client_min_messages => 'warning');
            $builder->extension('pg_trgm');
            $builder->schema_footer(postgresql => 'CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops)');
        };

        table users => schema {
            column id   => sub { db_type 'integer'; primary_key; identity };
            column name => sub { db_type 'text';    not_null };
        };
    };

On PostgreSQL, this builds the following around the tables:

=for highlighter language=sql

    SET client_min_messages = 'warning';
    CREATE EXTENSION IF NOT EXISTS "pg_trgm";

    -- the tables

    CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops);

=for highlighter language=perl

B<NOTES:>

=over 4

=item 1.

The DSL keywords C<setting>, C<extension>, C<schema_header>, and C<schema_footer> call the methods of the same names.

=item 2.

The schema is built in this order: settings, extensions, enums, header, tables and views, then footer.

=item 3.

Every method except C<spec()> returns the builder.

=back

For more details see L<DBIx::QuickORM::Manual::SchemaBuilding>.

=cut

sub init {
    my $self = shift;
    $self->{+SETTINGS}   = [];
    $self->{+EXTENSIONS} = [];
    $self->{+HEADER}     = [];
    $self->{+FOOTER}     = [];
}

=pod

=head1 ATTRIBUTES AND METHODS

=over 4

=item $builder->setting($name => $value)

Adds a session setting, which is set first on the connection that builds
the schema.

    $builder->setting(client_min_messages => 'warning');    # SET client_min_messages = 'warning'

B<NOTES:>

=over 4

=item 1.

The setting is sent to every database that you build the schema for. If only one database has the setting, write the C<SET> statement in C<schema_header()> instead.

=item 2.

The statement is C<SET> on most databases, C<PRAGMA> on SQLite, and C<ALTER SESSION SET> on Oracle and Exasol.

=item 3.

Use it only for the build. With C<build_schema>, the schema is built on the ORM's own connection, so the setting stays in effect until that connection closes. A new connection does not get the setting. If your queries need it, send it in your C<connect> sub.

=back

=back

=cut

sub setting {
    my $self = shift;
    my ($name, $value) = @_;
    croak "setting() takes a name and a value" unless @_ == 2 && defined($name) && $name =~ m/^\w+(?:\.\w+)*\z/;
    croak "setting('$name') takes a plain value" if ref $value;
    push @{$self->{+SETTINGS}} => [$name, $value];
    return $self;
}

=pod

=over 4

=item $builder->extension($name)

Adds an extension to create.

    $builder->extension('citext');    # CREATE EXTENSION IF NOT EXISTS "citext"

B<NOTES:>

=over 4

=item 1.

On DuckDB, the extension is created with C<INSTALL> and C<LOAD>.

=item 2.

C<extension()> currently works on PostgreSQL and DuckDB. Building the schema for any other database croaks. Other dialects may add support later.

=back

=back

=cut

sub extension {
    my $self = shift;
    my ($name) = @_;
    croak "extension() takes one extension name" unless @_ == 1 && defined($name) && !ref($name) && $name =~ m/^[\w-]+\z/;
    push @{$self->{+EXTENSIONS}} => $name unless grep { $_ eq $name } @{$self->{+EXTENSIONS}};
    return $self;
}

=pod

=over 4

=item $builder->schema_header(dialect => $sql, ...)

=item $builder->schema_footer(dialect => $sql, ...)

Adds SQL to run before the tables, or after the tables and views.

B<Arguments:>

=over 4

=item * dialect => $sql - Required: The SQL for a dialect, keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

=back

    $builder->schema_header(postgresql => 'CREATE SCHEMA IF NOT EXISTS archive');
    $builder->schema_footer(
        postgresql => 'CREATE INDEX users_name_lower ON users (lower(name))',
        any_mysql  => 'CREATE INDEX users_name_prefix ON users (name(20))',
    );    # no index on the other databases

B<NOTES:>

=over 4

=item 1.

If a dialect has no entry, or its entry is undef, nothing is added for that dialect.

=back

=back

=cut

sub schema_header { my $self = shift; push @{$self->{+HEADER}} => $self->_sql_pairs('schema_header()', @_); return $self }
sub schema_footer { my $self = shift; push @{$self->{+FOOTER}} => $self->_sql_pairs('schema_footer()', @_); return $self }

sub _sql_pairs {
    my $self = shift;
    my ($what, @args) = @_;
    require DBIx::QuickORM::Registry::Dialect;
    my ($sql) = DBIx::QuickORM::Registry::Dialect->dialect_pairs($what, \@args);
    return $sql;
}

=pod

=over 4

=item $spec = $builder->spec

Returns a hashref with the C<settings>, C<extensions>, C<header>, and C<footer> lists, each in the order added.

    my $builder = DBIx::QuickORM::SchemaBuilder::ORM->new;
    $builder->extension('citext');

    my $spec = $builder->spec;    # {settings => [], extensions => ['citext'], header => [], footer => []}

=back

=cut

sub spec {
    my $self = shift;
    return {
        settings   => [map { [@$_] } @{$self->{+SETTINGS}}],
        extensions => [@{$self->{+EXTENSIONS}}],
        header     => [map { +{%$_} } @{$self->{+HEADER}}],
        footer     => [map { +{%$_} } @{$self->{+FOOTER}}],
    };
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
