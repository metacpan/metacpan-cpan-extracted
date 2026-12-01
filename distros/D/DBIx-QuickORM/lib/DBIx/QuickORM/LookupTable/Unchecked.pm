package DBIx::QuickORM::LookupTable::Unchecked;
use strict;
use warnings;

our $VERSION = '0.000033';

use Role::Tiny::With;

use parent 'DBIx::QuickORM::LookupTable';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable::Unchecked - No row cache and no canonical checks.

=head1 DESCRIPTION

C<< lookup => 'Unchecked' >>. Every read gives new row data, nothing is
cached, and all row data is canonical, so C<enforce_canon> never croaks, not
even inside a transaction or for row data that is deleted or not in the
database. Keeping rows current, and keeping them inside their transactions,
is the caller's job. It costs the least.

It implements L<DBIx::QuickORM::Role::LookupTable> and inherits
L<DBIx::QuickORM::LookupTable>. Every method of the role does nothing:
C<ingest>, C<store>, and C<update_entry> return the row data given, C<lookup>
finds nothing, C<is_canon> is true, and C<canon_status> is undef.

Row state still applies: a row's C<is_in_db> and C<was_deleted> follow
deletes and rolled-back inserts, a row not in the database is not canonical
itself (C<< $row->is_canon >>), and the row methods that need a stored row
(C<update>, C<delete>, C<refresh>) still croak on one. Its C<canon_status>
stays undef even then: C<is_in_db> and C<was_deleted> are what tell.
C<retain_cache> croaks with this lookup table, and C<cache> options always
miss.

=head1 SYNOPSIS

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Unchecked');

    my $ann = $orm->insert(users => {name => 'Ann'});
    $ann->delete;

    my $status = $orm->canon_status(users => $ann);    # undef: all row data is canonical
    my $stored = $ann->is_in_db;                       # 0: this is what tells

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
