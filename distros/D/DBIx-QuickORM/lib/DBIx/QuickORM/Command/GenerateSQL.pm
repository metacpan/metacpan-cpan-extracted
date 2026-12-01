package DBIx::QuickORM::Command::GenerateSQL;
use strict;
use warnings;

our $VERSION = '0.000033';

use Getopt::Yath;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Command::GenerateSQL - The qorm-generate-sql command: print an ORM class's schema as SQL.

=head1 DESCRIPTION

What C<qorm-generate-sql> runs. It loads an ORM class and prints the SQL its
schema definitions create, through C<build_sql> (see
L<DBIx::QuickORM::ORM> and L<DBIx::QuickORM::Manual::SchemaBuilding>), with
no database.

=head1 SYNOPSIS

=for highlighter language=shell

    qorm-generate-sql -I lib --pretty --dialect postgresql My::App > schema.sql

=for highlighter language=perl

From Perl:

    my $exit = DBIx::QuickORM::Command::GenerateSQL->run('--pretty', '--dialect', 'postgresql', 'My::App');

=head1 OPTIONS

=cut

option_group {category => 'Options', group => 'generate'} => sub {
    option dialect => (
        type        => 'Scalar',
        short       => 'd',
        description => "The database to write SQL for: postgresql, mysql, mariadb, sqlite, or duckdb. Required.",
    );

    option version => (
        type        => 'Scalar',
        short       => 'V',
        description => "The server version to write for, such as 17 or 10.6. The newest is assumed without one.",
    );

    option table => (
        type        => 'List',
        short       => 't',
        description => "Write only this table or view. Repeat for more.",
    );

    option pretty => (
        type        => 'Bool',
        short       => 'p',
        description => "Write each table's columns and constraints on lines of their own, with blank lines between tables.",
    );

    option include => (
        type        => 'List',
        short       => 'I',
        description => "Add a directory to the module search path, as perl -I does. Repeat for more.",
    );

    option help => (
        type        => 'Bool',
        short       => 'h',
        description => "Print this help and exit.",
    );
};

=pod

=over 4

=item --dialect NAME, -d NAME

The database to write SQL for: C<postgresql>, C<mysql>, C<mariadb>,
C<sqlite>, or C<duckdb>. Required.

=item --version VERSION, -V VERSION

The server version to write for, such as C<17> or C<10.6>. Without one, the
newest is assumed.

=item --table NAME, -t NAME

Write only this table or view. Repeat for more. The settings, extensions,
SQL from the ORM's C<schema> block, and the named enums the tables use are
still written.

=item --pretty, -p

Lay the SQL out to read: each table's columns on lines of their own, lined
up in columns (name, type, default, C<NOT NULL>, the rest), the key and the
table constraints set apart by blank lines, and a blank line between the
statements before the tables, each table, each view, and the SQL after.

=item --include DIR, -I DIR

Add a directory to the module search path, as C<perl -I> does. Repeat for
more.

=item --help, -h

Print the usage and exit.

=back

=head1 PUBLIC METHODS

=over 4

=item $exit = DBIx::QuickORM::Command::GenerateSQL->run(@args)

A class method that runs the command on the command-line arguments given:
prints the SQL and returns the exit status.

    # the users table (and what goes around the tables), for PostgreSQL 13
    my $exit = DBIx::QuickORM::Command::GenerateSQL->run(
        '--pretty',
        '--dialect', 'postgresql',
        '--version', '13',
        '--table',   'users',
        'My::App',
    );

C<@args> is the command line: options and the ORM class name. The SQL goes
to standard output. The exit status is 0 on success, 1 for an error (printed
to standard error), and 2 for bad usage.

=back

=cut

sub run {
    my $class = shift;
    my @args  = @_;

    my $parsed   = eval { parse_options([@args], skip_non_opts => 1) } or return $class->_usage("$@");
    my $settings = $parsed->settings->generate;
    return $class->_usage() if $settings->help;

    my @classes = @{$parsed->skipped};
    return $class->_usage("Give one ORM class, such as My::App") unless @classes == 1;
    return $class->_usage("--dialect is required")               unless defined $settings->dialect;
    my ($orm) = @classes;
    return $class->_usage("'$orm' is not a package name") unless $orm =~ m/^\w+(?:::\w+)*\z/;

    my $sql = eval {
        local @INC = (@{$settings->include // []}, @INC);
        (my $file = "$orm.pm") =~ s{::}{/}g;
        require $file                                  unless $orm->can('build_sql');
        die "$orm is not a DBIx::QuickORM ORM class\n" unless $orm->isa('DBIx::QuickORM::ORM');
        scalar $orm->build_sql(
            dialect => $settings->dialect,
            (defined($settings->version) ? (version => $settings->version)    : ()),
            (@{$settings->table // []}   ? (tables  => [@{$settings->table}]) : ()),
            pretty => $settings->pretty ? 1 : 0,
        );
    };
    unless (defined $sql) {
        print STDERR $@;
        return 1;
    }

    print $sql;
    return 0;
}

=head1 PRIVATE METHODS

=over 4

=item $exit = $class->_usage($error)

Prints C<$error>, if any, and the usage to standard error (standard output
for C<--help>), and returns 2 for an error, 0 for help.

=back

=cut

sub _usage {
    my $class   = shift;
    my ($error) = @_;
    my $usage   = "Usage: qorm-generate-sql [options] ORM::Class > schema.sql\n\n" . options()->docs('cli');
    if (defined $error) {
        chomp $error;
        print STDERR "$error\n\n$usage";
        return 2;
    }
    print $usage;
    return 0;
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
