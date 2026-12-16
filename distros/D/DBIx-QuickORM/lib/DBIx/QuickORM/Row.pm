package DBIx::QuickORM::Row;
use strict;
use warnings;

our $VERSION = '0.000038';

use Object::HashBase qw{
    <orm
    <table
    row_data
    <qorm_table
};

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Row';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Row - The default row class.

=head1 DESCRIPTION

The ORM builds rows with this class unless you choose another row class. It
stores the row in a hash, using L<Object::HashBase>, and provides the storage
methods listed below. All other methods come from L<DBIx::QuickORM::Role::Row>,
which documents them. Subclass it to add methods to a table's rows.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $bob = $orm->insert(users => {name => 'Bob'});

    my $name = $bob->field('name');
    $bob->update({email => 'bob@example.com'});

    my @posts = $bob->follow_fk('posts')->all;

Subclass it to add methods to a table's rows:

    package My::User;
    use parent 'DBIx::QuickORM::Row';

    sub display_name {
        my $self  = shift;
        my $email = $self->field('email');
        return $self->field('name') . (defined($email) ? " <$email>" : '');
    }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        row_classes => {users => 'My::User'},
    );

    my $who = $orm->insert(users => {name => 'Carol'})->display_name;    # 'Carol'

For more details see L<DBIx::QuickORM::Manual::RowClasses>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $orm = $row->orm

Returns the L<DBIx::QuickORM> object that built the row.

=item $table = $row->table

Returns the name of the row's table as a string, or undef if the row has no table.

=item \%data = $row->row_data

=item $row->set_row_data(\%data)

Returns the row's data as a hashref of field names to the values in database form. When given a hashref, C<set_row_data()> replaces the row's data with it.

B<NOTES:>

=over 4

=item 1.

C<update()>, C<refresh()>, and fetches of missing fields replace the hashref. You rarely need to set it yourself.

=item 2.

The hashref may be the row cache's canonical copy (L<DBIx::QuickORM::Manual::Glossary/"canonical copy">), shared with other row objects for the same row. Read it, never change it.

=back

=item $table_obj = $row->qorm_table

Returns the L<DBIx::QuickORM::Map::Table> the row was built with, or undef if
the row has no table. L<DBIx::QuickORM::Role::Row> reads fields through it.

    my $users = $bob->qorm_table;    # DBIx::QuickORM::Map::Table(users)

=item $bool = $class->fast_bless

Returns true when the ORM may build rows of the class with a plain bless,
skipping C<new()>. It returns true for this class, and false for a subclass
that defines C<init()>, HashBase init hooks, or its own C<new()>.

    my $fast = My::User->fast_bless;    # 1, because display_name does not change how rows are built

B<NOTES:>

=over 4

=item 1.

Each ORM calls C<fast_bless()> once per row class.

=back

=back

=cut

sub fast_bless {
    my $class = shift;
    $class = ref($class) || $class;

    return 0 if $class->can('init');
    return 0 unless ($class->can('new') // 0) == \&DBIx::QuickORM::Row::new;
    my @hooks = ($class->_pre_init, $class->_post_init);
    return @hooks ? 0 : 1;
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
