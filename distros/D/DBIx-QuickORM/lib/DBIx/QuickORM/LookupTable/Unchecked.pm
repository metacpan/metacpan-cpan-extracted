package DBIx::QuickORM::LookupTable::Unchecked;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny::With;

use parent 'DBIx::QuickORM::LookupTable';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable::Unchecked - No row cache and no canonical checks.

=head1 DESCRIPTION

This is the lookup table for C<< lookup => 'Unchecked' >>. It caches nothing and
does not check whether row data is current, so it has no safety net. Use it only
when your code keeps its own row objects current.

L<DBIx::QuickORM::Manual::Caching/"LOOKUP TABLES"> compares the speed and the
checks of the three lookup tables.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Unchecked');

    my $ann = $orm->insert(users => {name => 'Ann'});
    $ann->delete;

    my $status = $orm->canon_status(users => $ann);    # undef: all row data is canonical
    my $stored = $ann->is_in_db;                       # 0: row state still shows the delete

B<NOTES:>

=over 4

=item 1.

Every read returns new row data, and all row data is canonical. Because of that, C<find()>, C<find_many()>, and C<refresh_row()> may treat the row data of another table or ORM as a row of this table. They never do so with a row object.

=item 2.

C<enforce_canon> has no effect, not even in a transaction.

=item 3.

This lookup table keeps no rows. C<lookup()> returns undef, C<is_canon()> returns true, and C<canon_status()> returns undef. Reads and writes return the row data they are given. The methods that drop rows or track transactions do nothing.

=item 4.

The row object you act on still tracks what happened to its row. After C<< $row->delete >>, C<was_deleted()> returns true and C<is_in_db()> returns false for that row object. After its insert rolls back, C<is_in_db()> returns false. With C<< $h->delete(mark_deleted => 1) >>, C<was_deleted()> stays false for row objects you already fetched.

=item 5.

Rows read or updated in a transaction that rolled back can still be written, because this lookup table records nothing. Writes will still croak for rows inserted by that transaction.

=item 6.

A row object still refuses some calls. C<update()>, C<delete()>, and C<refresh()> croak if the row is not in the database, such as after C<< $row->delete >> or after its insert rolled back. They also croak if the key of the row is unknown.

=item 7.

C<new()> on the ORM croaks if C<retain_cache> is true. Reads always query the database, whatever their C<cache> option.

=back

=cut

sub caches { 0 }

sub lookup       { undef }
sub is_canon     { 1 }
sub canon_status { undef }

sub ingest       { $_[2] }
sub store        { $_[2] }
sub update_entry { $_[4] }
sub ingest_many  { $_[2] }

sub gone             { }
sub forget           { }
sub clear            { }
sub remove_table     { }
sub begin_root       { }
sub push_level       { }
sub commit_level     { }
sub rollback_level   { }
sub clear_txn_levels { }

with 'DBIx::QuickORM::Role::LookupTable';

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
