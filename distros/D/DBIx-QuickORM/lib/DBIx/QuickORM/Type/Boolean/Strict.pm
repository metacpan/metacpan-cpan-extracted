package DBIx::QuickORM::Type::Boolean::Strict;
use strict;
use warnings;

our $VERSION = '0.000035';

use parent 'DBIx::QuickORM::Type::Boolean';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Type::Boolean::Strict - The Boolean type, for boolean columns only.

=head1 DESCRIPTION

L<DBIx::QuickORM::Type::Boolean>, except that C<autotype> gives it only to
C<boolean> and C<bool> fields. MySQL and MariaDB C<tinyint(1)> fields stay
numbers.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        autotype    => ['UUID', 'JSON', 'DateTime', 'Boolean::Strict'],
    );

B<NOTES:>

=over 4

=item 1.

C<autotype> replaces the default list, so name the other types you want too.

=item 2.

Everything else works as in L<DBIx::QuickORM::Type::Boolean>.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $type->matches($field_name, \%field, $dialect)

Returns false, so the type claims no field by its name or C<db_type>.

B<Arguments:>

=over 4

=item 1.

$field_name, \%field, $dialect - Optional: Not used.

=back

    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my $flag  = DBIx::QuickORM::Type::Boolean::Strict->matches('active', {db_type => 'tinyint(1)'}, $mysql);    # 0

=back

=cut

sub matches { 0 }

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
