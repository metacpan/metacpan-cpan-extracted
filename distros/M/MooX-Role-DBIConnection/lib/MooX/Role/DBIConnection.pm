package MooX::Role::DBIConnection 0.08;
use 5.020;
use experimental 'signatures';
use Moo::Role;
use DBI;

=head1 NAME

MooX::Role::DBIConnection - handy mixin for objects with a DB connection

=head1 SYNOPSIS

    { package My::Example;
      use Moo 2;
      with 'MooX::Role::DBIConnection';
    };

    # Lazily connect using the parameters
    my $writer = My::Example->new(
        dbh => {
            dsn  => '...',
            user => '...',
            password => '...',
            options => { RaiseError => 1, PrintError => 0 },
        },
    );

    # ... or alternatively if you have a connection already
    my $writer2 = My::Example->new(
        dbh => $dbh,
    );

This mixin adds a C<< ->dbh >> method to your class. It also
enhances your class constructor by allowing you to pass in either
a premade C<dbh> or the parameters needed to create one.

The C<dbh> method will return either the passed-in database handle or
try a connection to the database at the first use.

=head1 OPTIONS

The following options can be passed in the hashref to specify

=over 4

=item B<dsn>

L<DBI> dsn to connect to

=item B<user>

Database user to use when connecting to the database. This is the second
parameter used in the call to C<< DBI->connect(...) >>.

=item B<password>

Database password to use when connecting to the database. This is the third
parameter used in the call to C<< DBI->connect(...) >>.

=item B<options>

Database options to use when connecting to the database. This is the fourth
parameter used in the call to C<< DBI->connect(...) >>.

=item B<eager>

Whether to connect to the database immediately or upon the first call to the
the C<< ->dbh >>. The default is to make the connection lazily on first use.

=back

=cut

sub BUILD( $self, $args ) {
    if( my $_dbh = delete $args->{dbh}) {
        delete $self->{dbh};
        $self->{_dbh_options} = $_dbh;
        if(ref $_dbh eq 'HASH' && $_dbh->{eager}) {
            my $dummy = $self->dbh;
        };
    }
};

sub _connect_db( $self, $dbh=$self->{_dbh_options} ) {
    if( ref($dbh) eq 'HASH' ) {
        $dbh = DBI->connect( @{$dbh}{qw{dsn user password options}});
    }
    return $dbh
}

=head1 METHODS

The following methods are mixed in through this role:

=head2 C<< ->dbh >>

  my $dbh = $self->dbh;

Connects to the database if needed and returns the database handle

=cut

has dbh => (
    is => 'lazy',
    default => \&_connect_db,
    clearer => 'forget_dbh',
);

=head2 C<< ->forget_dbh >>

  if( my $child = fork ) {
      ...
  } else {
      # in child process
      # We need a fresh database connection
      $self->forget_dbh;
  }

Forgets the current database connection. If an old connection existed, it is
not closed. The next access to C<< ->dbh >> will create a fresh database
connection.

=cut

1;

=head1 REPOSITORY

The public repository of this module is
L<https://github.com/Corion/MooX-Role-DBIConnection>.

=head1 SUPPORT

The public support forum of this module is L<https://perlmonks.org/>.

=head1 BUG TRACKER

Please report bugs in this module via the RT CPAN bug queue at
L<https://rt.cpan.org/Public/Dist/Display.html?Name=MooX-Role-DBIConnection>
or via mail to L<MooX-Role-DBIConnection@rt.cpan.org|mailto:MooX-Role-DBIConnection@rt.cpan.org>.

=head1 AUTHOR

Max Maischein C<corion@cpan.org>

=head1 COPYRIGHT (c)

Copyright 2019-2026 by Max Maischein C<corion@cpan.org>.

=head1 LICENSE

This module is released under the same terms as Perl itself.

=cut
