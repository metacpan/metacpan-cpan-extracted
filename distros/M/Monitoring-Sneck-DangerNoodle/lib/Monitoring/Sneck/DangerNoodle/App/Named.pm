package Monitoring::Sneck::DangerNoodle::App::Named;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Named - shared actions for the slug and group commands

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Mixed into L<Monitoring::Sneck::DangerNoodle::App::Command::slug> and
L<Monitoring::Sneck::DangerNoodle::App::Command::group>, which provide
C<kind>, returning C<slug> or C<group>.

=head1 METHODS

=cut

sub opt_spec {
	return ( [ 'description|d=s', 'description' ], [ 'new-name|n=s', 'new name, for edit' ], );
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	return { description => [ 'create', 'edit' ], 'new-name' => ['edit'] };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command. The kind is
# that of the command, slug or group.
sub arg_names {
	my ($self) = @_;

	my $kind = $self->kind;

	return {
		show    => $kind,
		edit    => $kind,
		delete  => $kind,
		history => $kind,
	};
} ## end sub arg_names

sub actions {
	return {
		list    => 'action_list',
		show    => 'action_show',
		create  => 'action_create',
		edit    => 'action_edit',
		delete  => 'action_delete',
		history => 'action_history',
	};
} ## end sub actions

=head2 action_list

Lists every slug or group with its ID, description, and times. Takes
the options, which it does not use.

=cut

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( $self->kind . '.list', {} );
	$self->print_table(
		columns => [ 'id', 'name', 'description', 'ctime', 'mtime' ],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_list

=head2 action_show

Shows one, with the count of instances in it. Takes the options and a
name.

=cut

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( $self->kind . '.show', { name => $self->need_arg( $name, 'name' ) } );
	$self->print_row( row => $result->{row}, order => [ 'id', 'name', 'description', 'instances', 'ctime', 'mtime' ] );

	return;
}

=head2 action_create

Creates one. Takes the options, C<--description> being used, and a
name.

=cut

sub action_create {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call(
		$self->kind . '.create',
		{
			name        => $self->need_arg( $name, 'name' ),
			description => $opt->{description},
		}
	);
	$self->print_row( row => $result->{row}, order => [ 'id', 'name', 'description', 'ctime', 'mtime' ] );

	return;
} ## end sub action_create

=head2 action_edit

Changes the description or name of one. Takes the options,
C<--description> and C<--new-name> being used, and a name.

=cut

sub action_edit {
	my ( $self, $opt, $name ) = @_;

	my %args = ( name => $self->need_arg( $name, 'name' ) );
	$args{description} = $opt->{description} if defined( $opt->{description} );
	$args{new_name}    = $opt->{new_name}    if defined( $opt->{new_name} );

	my $result = $self->call( $self->kind . '.edit', \%args );
	$self->print_row( row => $result->{row}, order => [ 'id', 'name', 'description', 'ctime', 'mtime' ] );

	return;
} ## end sub action_edit

=head2 action_delete

Deletes one. Takes the options, which it does not use, and a name.

=cut

sub action_delete {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( $self->kind . '.delete', { name => $self->need_arg( $name, 'name' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
	} else {
		print 'deleted ' . $self->kind . ' ' . $result->{deleted} . "\n";
	}

	return;
} ## end sub action_delete

=head2 action_history

Prints the history of one. Takes the options, which it does not use,
and a name, or an ID if the arg is all digits.

=cut

sub action_history {
	my ( $self, $opt, $name ) = @_;

	$self->need_arg( $name, 'name or ID' );
	my %args = ( name => $name );
	if ( $name =~ /\A[0-9]+\z/ ) {
		%args = ( id => $name );
	}

	$self->print_history( $self->call( $self->kind . '.history', \%args ) );

	return;
} ## end sub action_history

1;
