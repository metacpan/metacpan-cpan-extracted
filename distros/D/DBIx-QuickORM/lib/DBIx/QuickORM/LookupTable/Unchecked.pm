package DBIx::QuickORM::LookupTable::Unchecked;
use strict;
use warnings;

our $VERSION = '0.000035';

use Role::Tiny::With;

use parent 'DBIx::QuickORM::LookupTable';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable::Unchecked - No row cache and no canonical checks.

=head1 DESCRIPTION

This is the lookup table for C<< lookup => 'Unchecked' >>. It caches nothing
and checks nothing. It costs the least, for callers that keep their rows current
themselves.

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

Every read returns new row data, and all row data is canonical.

=item 2.

Writes never croak under C<enforce_canon>, not even in a transaction or for deleted rows.

=item 3.

Every method of L<DBIx::QuickORM::Role::LookupTable> does nothing. Reads and writes return the row data they are given, and C<lookup()> finds nothing.

=item 4.

Row state still applies. C<is_in_db()> and C<was_deleted()> still follow deletes and rolled-back inserts.

=item 5.

C<update()>, C<delete()>, and C<refresh()> still croak if the row is not in the database.

=item 6.

The ORM croaks if C<retain_cache> is set, and C<cache> options always miss.

=back

For more details see L<DBIx::QuickORM::Manual::Caching/"LOOKUP TABLES">.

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
