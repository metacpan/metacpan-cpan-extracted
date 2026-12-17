package Monitoring::Sneck::DangerNoodle::App::Command::files;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English      qw(-no_match_vars);
use JSON         ();
use MIME::Base64 qw(decode_base64);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::files - sync, show, and render the files and templates that files_deploy jobs hand out

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle files sync [--dry-run]
    dangernoodle files list
    dangernoodle files show <files/name|templates/name>
    dangernoodle files render <template> <slug:group:instance>

=head1 DESCRIPTION

Reads the static files and templates in C<files_dir>, which
C<files_deploy> jobs hand out as the C<files> var of each instance's
CMDB system says. See L<Monitoring::Sneck::DangerNoodle::ManagedFiles>.

sync reads C<files_dir/files> and C<files_dir/templates> into the
database, so what is handed out is what was last synced. Templates must
be UTF-8 and compile, and nothing may be a symlink or over 1 MiB. Those
that fail are listed and left as they were. --dry-run shows what would
change. The management daemon also syncs it along with the CMDB, see
C<cmdb_sync_interval>.

It also syncs the job templates under C<files_dir/jobs> and crons under
C<files_dir/crons>, listed as C<jobs/NAME> and C<crons/NAME>. Ones
edited with the CLI since the last sync are put back and listed as
C<overwritten>. Signatures committed with templates are checked and
listed as C<signed> or C<signature error>. See
L<Monitoring::Sneck::DangerNoodle::RepoJobs>.

list shows every synced source, by name, such as
C<templates/nginx/nginx.conf.tt>, with its size and hash. show prints a
C<files/> or C<templates/> source as it is.

render prints a template as an instance would get it, rendered with its
CMDB vars and C<dn>, which holds the instance's name, hostname, and OS.
Templates are only ever rendered on the server.

Only the rendered result of each template is pinned when a files_deploy
job is created, never the template itself, so signing a job signs the
exact files each instance gets. See
L<Monitoring::Sneck::DangerNoodle::ManagedFiles/Signing>.

=cut

sub abstract { return 'sync, show, and render the files and templates that files_deploy jobs hand out' }

sub usage_desc { return '%c files <sync|list|show|render> [name] [instance] %o' }

sub opt_spec {
	return ( [ 'dry-run', 'only show what would change, for sync' ], );
}

sub actions {
	return {
		sync   => 'action_sync',
		list   => 'action_list',
		show   => 'action_show',
		render => 'action_render',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	return { 'dry-run' => ['sync'] };
}

sub action_sync {
	my ( $self, $opt ) = @_;

	my %args;
	if ( $opt->{dry_run} ) {
		$args{dry_run} = JSON::true();
	}
	my $report = $self->call( 'files.sync', \%args );
	if ( $self->json_mode ) {
		$self->print_json($report);
		return;
	}

	if ( $report->{dry_run} ) {
		print "dry run, nothing changed...\n";
	} else {
		print "synced...\n";
	}
	my @rows;
	foreach my $list (qw(added changed removed)) {
		foreach my $file_name ( @{ $report->{$list} } ) {
			push( @rows, { name => $file_name, result => $list, detail => '' } );
		}
	}
	foreach my $error ( @{ $report->{errors} } ) {
		push( @rows, { name => $error->{name}, result => 'error', detail => $error->{error} } );
	}
	# Templates and crons from jobs and crons, named by their dirs.
	foreach my $kind ( [ 'templates', 'jobs/' ], [ 'crons', 'crons/' ] ) {
		my ( $key, $prefix ) = @{$kind};
		my $part = $report->{$key} // {};
		foreach my $list (qw(added changed overwritten removed)) {
			foreach my $name ( @{ $part->{$list} // [] } ) {
				push( @rows, { name => $prefix . $name, result => $list, detail => '' } );
			}
		}
		foreach my $error ( @{ $part->{errors} // [] } ) {
			push( @rows, { name => $prefix . $error->{name}, result => 'error', detail => $error->{error} } );
		}
		foreach my $signed ( @{ $part->{signed} // [] } ) {
			push( @rows, { name => $prefix . $signed->{name}, result => 'signed', detail => 'by ' . $signed->{user} } );
		}
		foreach my $signature_error ( @{ $part->{signature_errors} // [] } ) {
			push(
				@rows,
				{
					name   => $prefix . $signature_error->{name},
					result => 'signature error',
					detail => $signature_error->{user} . ', ' . $signature_error->{error}
				}
			);
		} ## end foreach my $signature_error ( @{ $part->{signature_errors...}})
	} ## end foreach my $kind ( [ 'templates', 'jobs/' ], [ ...])
	$self->print_table(
		columns => [ 'name', 'result', 'detail' ],
		rows    => [ sort { $a->{name} cmp $b->{name} } @rows ]
	);

	return;
} ## end sub action_sync

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'files.list', {} );
	$self->print_table(
		columns => [ 'name', 'size', 'sha256', 'mtime' ],
		rows    => $result->{rows},
		raw     => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'files.show', { name => $self->need_arg( $name, 'name' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	# As it is, so binary files come out unchanged.
	binmode( STDOUT, ':raw' );
	print decode_base64( $result->{row}{content} );

	return;
} ## end sub action_show

sub action_render {
	my ( $self, $opt, $template, $name ) = @_;

	my $result = $self->call(
		'files.render',
		{
			template => $self->need_arg( $template, 'template' ),
			name     => $self->need_arg( $name,     'full name' )
		}
	);
	$self->print_json_or( $result, $result->{content} );

	return;
} ## end sub action_render

1;
