package DBIx::QuickDB::Driver::Percona;
use strict;
use warnings;

our $VERSION = '0.000067';

use Capture::Tiny qw/capture/;

use parent 'DBIx::QuickDB::Driver::MySQLCom';
use DBIx::QuickDB::Util::HashBase;

sub provider { 'Percona Server' }

sub dbd_driver_order { my $class = shift; $class->SUPER::dbd_driver_order($ENV{QDB_PERCONA_DBD}) }

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickDB::Driver::Percona - Percona MySQL driver for DBIx::QuickDB.

=head1 DESCRIPTION

Percona MySQL driver for L<DBIx::QuickDB>.

=head1 SYNOPSIS

See L<DBIx::QuickDB>.

=head1 MYSQL SPECIFIC OPTIONS

=over 4

=item dbd_driver => $DRIVER

Either L<DBD::MariaDB> or L<DBD::mysql>. When given, only that DBD is used, and
C<viable()> reports the driver not viable if it cannot be loaded. When not
given, DBD::MariaDB is used if installed, otherwise DBD::mysql.

Without C<dbd_driver>, C<QDB_PERCONA_DBD> or C<QDB_MYSQLD_DBD> can name a DBD to
try first. See C<dbd_driver> in L<DBIx::QuickDB::Driver::MySQL>.

=back

=head1 ENVIRONMENT VARIABLES

=head2 QDB_MYSQL_SSL_FIPS

Set to 1 to enable, 0 to disable or enter any string accepted by the
C<ssl_fips_mode> mysqld config option. If this environment variable is not
defined then the C<ssl_fips_mode> option will not be included in the generated
config file at all by default.

This is mainly used to allow this dists test suite to pass on systems where
FIPS is required and enforced.

=head1 SOURCE

The source code repository for DBIx-QuickDB can be found at
F<https://github.com/exodist/DBIx-QuickDB/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 COPYRIGHT

Copyright 2020 Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See F<http://dev.perl.org/licenses/>

=cut
