package DBIx::QuickORM::Registry::Dialect;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Registry::Dialect - The list of dialects that QuickORM can use.

=head1 DESCRIPTION

For each dialect, the registry holds its short name, its L<DBI> drivers, its
L<DBD::ODBC> database names, and its dialect keys (see
L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>). C<for_name()> and
C<for_dbh()> in L<DBIx::QuickORM::Dialect> look up the dialect class here, and
schema building checks dialect keys against the registry. To write a dialect,
see L<DBIx::QuickORM::Manual::CustomDialect>.

Each dialect module registers itself when it loads. All methods are class
methods, and the registry is shared by the whole process.

=head1 SYNOPSIS

=for highlighter language=perl

    use DBIx::QuickORM::Registry::Dialect;

    my $class = DBIx::QuickORM::Registry::Dialect->class_for_name('postgresql');
    # 'DBIx::QuickORM::Dialect::PostgreSQL'

    my $sqlite = DBIx::QuickORM::Registry::Dialect->class_for_driver('SQLite');
    # 'DBIx::QuickORM::Dialect::SQLite'

B<NOTES:>

=over 4

=item 1.

The dialects that ship with QuickORM load the first time you look up a class or key, or when a dialect of your own registers (see C<load_core_dialects()>).

=back

=cut

# What each dialect claimed through register(): value => class. Dialect keys are shared, so their values are 1.
my %REGISTRY = (name => {}, driver => {}, odbc => {}, key => {});

my @CORE    = qw/PostgreSQL MySQL MariaDB SQLite DuckDB Oracle SQLServer Firebird Exasol/;
my %IS_CORE = map { ("DBIx::QuickORM::Dialect::$_" => 1) } @CORE;
my $CORE_LOADED;

=pod

=head1 ATTRIBUTES AND METHODS

=over 4

=item DBIx::QuickORM::Registry::Dialect->register(%args)

Registers a dialect class with the ORM. By default this is the package that
calls C<register()>. You need C<register()> only when one of these is true:

=over 4

=item *

C<for_name()> must find the dialect by its short name.

=item *

C<for_dbh()> must detect the dialect by its driver or ODBC name.

=item *

The dialect adds dialect keys.

=back

A subclass passed as C<< dialect => 'My::Dialect' >> needs no registration.
Call C<register()> at the end of the dialect's module.

B<Arguments:>

=over 4

=item * package => $class - Optional: The dialect class to register. The default is the package that calls C<register()>.

=item * drivers => \@names - Optional: The L<DBI> drivers this dialect serves, named without C<DBD::>. C<for_dbh()> uses this dialect for a handle of one of these drivers.

=item * odbc => \@names - Optional: Database names as L<DBD::ODBC> reports them. C<for_dbh()> uses this dialect for ODBC handles to those databases.

=back

    package My::Dialect::Acme;
    use parent 'DBIx::QuickORM::Dialect';
    use DBIx::QuickORM::Registry::Dialect;

    DBIx::QuickORM::Registry::Dialect->register(drivers => ['Acme']);

B<NOTES:>

=over 4

=item 1.

Registering adds the keys from C<db_type_keys()> on the class to the dialect keys, and lets C<for_name()> find the dialect by its C<name()>, C<acme> in this example.

=item 2.

Croaks if another class, such as a core dialect, already registered the same name, driver, or ODBC name. The name comes from the last part of the class name, so C<My::Dialect::SQLite> must override C<name()>. Several classes may share a dialect key.

=item 3.

Schema building refuses the keys of a dialect that is not loaded yet, so load its module before declaring a schema that uses them.

=back

=back

=cut

my %REGISTER_ARGS = map { $_ => 1 } qw/package drivers odbc/;
my %CLAIM_LABEL   = (name => 'name', driver => 'driver', odbc => 'ODBC name');

sub register {
    my $self   = shift;
    my (%args) = @_;
    my @bad    = sort grep { !$REGISTER_ARGS{$_} } keys %args;
    croak "register() got unknown argument(s): " . join(', ' => @bad) . ". It takes: " . join(', ' => sort keys %REGISTER_ARGS) if @bad;
    my $class = $args{package} // caller;
    croak "register() got '$class', which is not a dialect class. Call it from the dialect's package, or pass package => \$class" unless $class->can('db_type_keys');

    # The core dialects load lazily, and each registers its names and drivers. If another dialect took one of those names
    # first, that core dialect would fail to load, and every later lookup would die with it. Loading the core dialects
    # first makes the other dialect's register() croak instead.
    $self->load_core_dialects unless $IS_CORE{$class};

    my %claims = (name => [lc $class->name], driver => $args{drivers} // [], odbc => $args{odbc} // []);

    # Check every claim before recording any, so a refused registration leaves nothing behind.
    for my $kind (sort keys %claims) {
        for my $value (@{$claims{$kind}}) {
            my $owner = $REGISTRY{$kind}{$value};
            croak "$class cannot register the $CLAIM_LABEL{$kind} '$value', which $owner already registered" if $owner && $owner ne $class;
        }
    }

    for my $kind (keys %claims) {
        $REGISTRY{$kind}{$_} = $class for @{$claims{$kind}};
    }
    $REGISTRY{key}{$_} = 1 for $class->db_type_keys;

    return;
}

=pod

=over 4

=item DBIx::QuickORM::Registry::Dialect->load_core_dialects

Loads the dialects that ship with QuickORM. The lookup methods and C<register()> call it
for you, so call it yourself only when you want the core dialects loaded
sooner. Calls after the first successful one do nothing.

    DBIx::QuickORM::Registry::Dialect->load_core_dialects;

=back

=cut

sub load_core_dialects {
    # Set the flag before loading, so a lookup made while a core dialect is loading does not start loading the core
    # dialects again. If loading fails, clear the flag so the next call tries again.
    return if $CORE_LOADED++;
    eval { require "DBIx/QuickORM/Dialect/$_.pm" for @CORE; 1 } or do { $CORE_LOADED = 0; die $@ };
    return;
}

=pod

=over 4

=item $class = DBIx::QuickORM::Registry::Dialect->class_for_name($name)

Returns the class registered under the dialect name, or undef. Upper and lower
case do not matter.

    my $class = DBIx::QuickORM::Registry::Dialect->class_for_name('MariaDB');
    # 'DBIx::QuickORM::Dialect::MariaDB'

=item $class = DBIx::QuickORM::Registry::Dialect->class_for_driver($driver)

Returns the class registered for the L<DBI> driver, named without C<DBD::>, or
undef.

    my $class = DBIx::QuickORM::Registry::Dialect->class_for_driver('Pg');
    # 'DBIx::QuickORM::Dialect::PostgreSQL'

=item $class = DBIx::QuickORM::Registry::Dialect->class_for_odbc($dbms)

Returns the class registered for the database name that L<DBD::ODBC> reports,
or undef.

    my $class = DBIx::QuickORM::Registry::Dialect->class_for_odbc('Microsoft SQL Server');
    # 'DBIx::QuickORM::Dialect::SQLServer'

=item @keys = DBIx::QuickORM::Registry::Dialect->dialect_keys

Returns every registered dialect key, sorted. These are the keys allowed in a
per-database value, such as C<schema_sql> or C<db_type>. See
L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>.

    my @keys = DBIx::QuickORM::Registry::Dialect->dialect_keys;
    # ('any', 'any_mysql', 'duckdb', 'exasol', 'firebird', 'mariadb', 'mysql', 'oracle', 'postgresql',
    #  'sqlite', 'sqlserver')

=back

=cut

# Returns an error naming the first key that is not a dialect key, or undef. The caller croaks with it, so the error
# points at the caller's own caller.
sub _unknown_key {
    my $self = shift;
    my ($what, @keys) = @_;
    my %known = map { $_ => 1 } $self->dialect_keys;
    my ($bad) = sort grep { !$known{$_} } @keys;
    return undef unless defined $bad;
    return "$what got '$bad', which is not a dialect key (" . join(', ' => sort keys %known) . "). If it is the key of a dialect of your own, load that dialect's module first";
}

sub class_for_name   { $_[0]->load_core_dialects; $REGISTRY{name}{lc($_[1] // '')} }
sub class_for_driver { $_[0]->load_core_dialects; $REGISTRY{driver}{$_[1] // ''} }
sub class_for_odbc   { $_[0]->load_core_dialects; $REGISTRY{odbc}{$_[1]   // ''} }

sub _names       { $_[0]->load_core_dialects; sort keys %{$REGISTRY{name}} }
sub _drivers     { $_[0]->load_core_dialects; sort keys %{$REGISTRY{driver}} }
sub _odbc_names  { $_[0]->load_core_dialects; sort keys %{$REGISTRY{odbc}} }
sub dialect_keys { $_[0]->load_core_dialects; sort keys %{$REGISTRY{key}} }

=pod

=over 4

=item (\%sql, \%options) = DBIx::QuickORM::Registry::Dialect->dialect_pairs($what, \@args)

=item (\%sql, \%options) = DBIx::QuickORM::Registry::Dialect->dialect_pairs($what, \@args, options => \@names, code => $bool)

Splits C<< dialect => $sql >> pairs from named options, and checks them.

B<Arguments:>

=over 4

=item 1.

$what - Required: The caller's name, for errors.

=item 2.

\@args - Required: The pairs and options.

=back

=over 4

=item * options => \@names - Optional: The option names allowed among the pairs.

=item * code => $bool - Optional: When true, a value may also be a code reference. False by default.

=back

    my ($sql, $options) = DBIx::QuickORM::Registry::Dialect->dialect_pairs(
        'schema_sql',
        [
            postgresql => 'CREATE EXTENSION citext',
            any        => undef,
            depends    => ['users'],
        ],
        options => ['depends'],
    );

    my $pg      = $sql->{postgresql};     # 'CREATE EXTENSION citext'
    my $depends = $options->{depends};    # ['users']

B<NOTES:>

=over 4

=item 1.

Croaks if a dialect key is given twice.

=item 2.

A value must be a string, a reference to a string, or undef. With C<< code => 1 >> it may also be a code reference. Croaks for any other value, and for a key that is neither a dialect key nor one of the C<options>.

=back

=back

=cut

sub dialect_pairs {
    my $self = shift;
    my ($what, $args, %opts) = @_;
    my ($options, $code) = @opts{qw/options code/};
    my %ok = map { $_ => 1 } @{$options // []};
    $self->load_core_dialects;

    croak "$what takes dialect => \$sql pairs" . (@$args ? '' : ', and got none') unless @$args && !(@$args % 2);
    my (%sql, %given);
    my @list = @$args;
    while (my ($key, $value) = splice(@list, 0, 2)) {
        croak "$what got an undefined key" unless defined $key;
        if ($ok{$key}) {
            $given{$key} = $value;
            next;
        }
        croak "$what got '$key', which is not a dialect (" . join(', ' => $self->dialect_keys) . ")" . (%ok ? " or an option (" . join(', ' => sort keys %ok) . ")" : '') . ". If it is the key of a dialect of your own, load that dialect's module first" unless $REGISTRY{key}{$key};
        croak "$what has '$key' twice" if exists $sql{$key};
        my $type = ref($value);
        croak "$what: the '$key' entry must be SQL (a string or a reference to one)" . ($code ? ", a code reference," : '') . " or undef"
            unless !$type || $type eq 'SCALAR' || ($code && $type eq 'CODE');
        $sql{$key} = $value;
    }
    croak "$what has only options and no SQL. Add a dialect => \$sql pair" unless %sql;
    return (\%sql, \%given);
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
