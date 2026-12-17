package Monitoring::Sneck::DangerNoodle::Schema::ResultBase;

use strict;
use warnings;
use base 'DBIx::Class::Core';
use JSON;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::ResultBase - base class of the DangerNoodle result classes

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    package Monitoring::Sneck::DangerNoodle::Schema::Result::Example;

    use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

    __PACKAGE__->table('examples');
    __PACKAGE__->add_columns( id => { data_type => 'bigint' }, vars => { data_type => 'jsonb' } );
    __PACKAGE__->json_columns('vars');

=head1 DESCRIPTION

L<DBIx::Class::Core> plus what the result classes share. It is outside
the C<Result> namespace so C<load_namespaces> does not take it for a
table.

=head1 METHODS

=head2 json_columns

Inflates the columns named from JSON and deflates them back to it,
with keys sorted so the same data always gives the same text.

    __PACKAGE__->json_columns(qw(job_details var_targets));

=cut

my $json = JSON->new->canonical(1);

sub json_columns {
	my ( $class, @columns ) = @_;

	foreach my $column (@columns) {
		$class->inflate_column(
			$column => {
				inflate => sub { return $json->decode( $_[0] ) },
				deflate => sub { return $json->encode( $_[0] ) },
			}
		);
	}

	return;
} ## end sub json_columns

1;
