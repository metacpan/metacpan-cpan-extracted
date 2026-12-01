package DBIx::QuickORM::SchemaBuilder::ORM;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;

use Object::HashBase qw{
    +settings
    +extensions
    +sql
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SchemaBuilder::ORM - What schema building creates around the tables.

=head1 DESCRIPTION

Collects what the C<schema> block inside an C<orm> block describes (see
L<DBIx::QuickORM::DSL>): session settings, extensions, and SQL to run before
or after the tables. Schema building writes them in that order, with the
named enums the tables use after the extensions: settings, extensions,
enums, SQL, the tables and views, then the SQL given C<after>. Enums are
defined with the DSL's C<enum>, outside any block.

=head1 SYNOPSIS

The C<orm> block's C<schema> block gets the builder:

    orm {
        tables ['My::App::Users'];

        schema {
            my $builder = shift;
            $builder->setting(search_path => 'public');
            $builder->extension('pg_trgm');
            $builder->schema_sql(
                postgresql => 'CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops)',
                after      => 1,
            );
        };
    };

On PostgreSQL, around the tables, that builds:

=for highlighter language=sql

    SET search_path = 'public';
    CREATE EXTENSION IF NOT EXISTS "pg_trgm";

    -- the tables and views

    CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops);

=for highlighter language=perl

The DSL's C<setting>, C<extension>, and C<schema_sql> keywords call the
methods of the same names.

=cut

sub init {
    my $self = shift;
    $self->{+SETTINGS}   = [];
    $self->{+EXTENSIONS} = [];
    $self->{+SQL}        = [];
}

=head1 PUBLIC METHODS

Each describing method returns the builder.

=over 4

=item $builder->setting($name => $value)

A session setting, made first on the connection that builds the schema:
C<SET> on PostgreSQL, MySQL, MariaDB, and DuckDB, C<PRAGMA> on SQLite. With
C<deploy>, that connection is the ORM's, so the setting stays in effect
there.

=item $builder->extension($name)

An extension: C<CREATE EXTENSION IF NOT EXISTS> on PostgreSQL (some come
installed), C<INSTALL> and C<LOAD> on DuckDB. MySQL, MariaDB, and SQLite have
none, so building croaks there.

=item $builder->schema_sql(dialect => $sql, ..., after => $bool)

SQL to run before the tables, or after the tables and views with C<after>.

    $builder->schema_sql(
        postgresql => 'CREATE INDEX users_name_lower ON users (lower(name))',
        any_mysql  => 'CREATE INDEX users_name_prefix ON users (name(20))',
        after      => 1,
    );    # none on SQLite and DuckDB

The SQL is given as C<< dialect => $sql >> pairs keyed as L<DBIx::QuickORM::Dialect>'s
C<dialect_keys> (C<any_mysql> for MySQL and MariaDB, C<any> for every
database), the exact dialect first. A dialect with no entry, or an undef
one, skips it: such SQL is usually for some databases only.

=item \%spec = $builder->spec

The description as plain data: C<settings> (C<[$name, $value]> pairs),
C<extensions>, and C<sql>
(C<< {sql => \%by_dialect, after => $bool} >>), each in the order given.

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

sub extension {
    my $self = shift;
    my ($name) = @_;
    croak "extension() takes one extension name" unless @_ == 1 && defined($name) && !ref($name) && $name =~ m/^[\w-]+\z/;
    push @{$self->{+EXTENSIONS}} => $name unless grep { $_ eq $name } @{$self->{+EXTENSIONS}};
    return $self;
}

sub schema_sql {
    my $self = shift;
    require DBIx::QuickORM::Dialect;
    my ($sql, $opts) = DBIx::QuickORM::Dialect->dialect_pairs('schema_sql()', [@_], options => ['after']);
    push @{$self->{+SQL}} => {sql => $sql, after => $opts->{after} ? 1 : 0};
    return $self;
}

sub spec {
    my $self = shift;
    return {
        settings   => [map { [@$_] } @{$self->{+SETTINGS}}],
        extensions => [@{$self->{+EXTENSIONS}}],
        sql        => [map { +{%$_} } @{$self->{+SQL}}],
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
