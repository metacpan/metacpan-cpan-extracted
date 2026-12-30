# ABSTRACT: Import a tasks/ file view back into the ref-backed board

package App::karr::Cmd::Import;
our $VERSION = '0.700';
use Moo;
use MooX::Cmd;
use MooX::Options (
  usage_string => 'USAGE: karr import DIR --yes [--dir PATH] [--json]',
);
use App::karr::Role::BoardAccess;
use App::karr::Role::Output;
use App::karr::Error qw( command_hint );
use Path::Tiny qw( path );

with 'App::karr::Role::BoardAccess', 'App::karr::Role::Output';


option yes => (
  is => 'ro',
  doc => 'Acknowledge destructive replacement of refs from the file view',
);

sub execute {
  my ($self, $args_ref, $chain_ref) = @_;

  $self->check_positional_args($args_ref, 1);

  my ($dir) = $self->positional_args($args_ref);
  die "Usage: karr import DIR --yes [--json]\n"
    . command_hint( 'import', '../board', '--yes' ) . "\n"
    unless defined $dir && length $dir;

  # A directory named -x would be read as an option in a suggested command.
  my $arg = $dir =~ /\A-/ ? "./$dir" : $dir;

  # "Re-run with --yes" left the caller to reassemble the command line; the line
  # itself costs nothing and survives a `tail -n` (ticket k263).
  die "Importing the file view replaces refs/karr/tasks/* and config from $dir:\n"
    . command_hint( 'import', $arg, '--yes' ) . "\n"
    unless $self->yes;

  # Guard against wiping every task ref when there is no view to import: a
  # missing tasks/ directory would make serialize_from delete all task refs.
  my $store     = $self->store;
  my $board_dir = path($dir);    # relative to the current directory
  my $tasks_dir = $board_dir->child('tasks');
  die "No materialized task view found at $board_dir (no tasks/ directory).\n"
    . "Place a tasks/ directory there before importing, or write the view first:\n"
    . command_hint( 'materialize', $arg ) . "\n"
    unless $tasks_dir->is_dir;

  # Ticket #50: the directory existing is not the same as there being a view.
  # serialize_from prunes every ref the view does not mention, so an empty
  # tasks/ imported zero tasks, deleted the whole board and reported success.
  # Empty input means "nothing to import", never "delete everything".
  my @cards = $tasks_dir->children(qr/\.md$/);
  # Two suggestions, because there are two intents behind an empty view and no
  # way to tell them apart from here: refresh what the refs actually hold, or
  # take cards off the board on purpose. Both go last, in the order a caller
  # who did not mean to delete anything would want them.
  die "No task cards found in $tasks_dir -- the file view is empty.\n"
    . "Importing it would delete every task on the board. Refresh the view, or\n"
    . "remove tasks deliberately:\n"
    . command_hint( 'materialize', $arg ) . "\n"
    . command_hint( 'delete', 'ID' ) . "\n"
    unless @cards;

  # Writing command: pull before, push after, with SyncGuard insurance.
  $self->sync_before;
  $store->serialize_from( $board_dir->stringify );
  $self->sync_after;

  my @tasks = $store->load_tasks;

  # The imported set is a task collection (like `list`), so --json always emits
  # an array -- never a bare object for a one-task board.
  return $self->print_json([ map { $_->to_json_hash } @tasks ]) if $self->json;

  printf STDERR "Imported %d task(s) from %s into refs/karr/*\n", scalar @tasks, $board_dir;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::karr::Cmd::Import - Import a tasks/ file view back into the ref-backed board

=head1 VERSION

version 0.700

=head1 SYNOPSIS

    karr import ../board --yes
    karr import ../board --yes --json
    karr import ../board --yes --dir path/to/repo

=head1 DESCRIPTION

Reads the file view in C<DIR> -- a F<config.yml> plus a F<tasks/> directory of
Markdown cards, as written by C<karr materialize> or by kanban-md tooling --
back into the canonical C<refs/karr/*> board. C<DIR> is required and relative
to the current directory; C<--dir> names the board's repository and does not
change what C<DIR> means. Original task timestamps are preserved verbatim, so
importing an unchanged view is a no-op on the C<updated> field.

This is the destructive inverse of C<karr materialize>: task refs are replaced
by the file view, and task refs with no matching file are deleted. It therefore
requires an explicit C<--yes> acknowledgement, and, because it mutates refs, it
pulls before and pushes after like the other writing commands.

The config is the one thing it does not replace. A F<config.yml> that has been
through another tool is not the whole board config any more -- kanban-md
rewrites the file as soon as it loads it and keeps only what its own schema
knows -- so the view is read as a set of changes rather than as the truth.
Keys it carries and karr models are adopted; keys it cannot express, C<foundation>
and C<lock_timeout> among them, keep what C<refs/karr/config> already said.
Without that, C<karr disable> was undone by a tool that never heard of it
(ticket #87). See L<App::karr::Config/reconcile_view_config>.

The task id counter moves forward across the bridge and never backwards: it
ends up at whichever is higher, one past the highest imported card or the
view's own C<next_id> (ticket #90).

Two things it will not do. A missing or empty F<tasks/> is refused rather than
read as "delete every task" -- deleting the whole board is what C<karr delete> is for.
Every card is parsed and its ID checked before any ref is written. A malformed
file, an ID that is not a canonical positive decimal integer, or duplicate IDs
aborts the import, naming the offending files without changing refs. This
preflight guarantee does not make later ref writes a transaction.

=head1 OPTIONS

=over 4

=item * C<--yes>

Required acknowledgement for the destructive replacement of refs from files.

=item * C<--json>

Print the imported tasks as a JSON array instead of a human-readable summary.

=back

=head1 SEE ALSO

L<karr>, L<App::karr>, L<App::karr::Cmd::Materialize>,
L<App::karr::Cmd::Restore>, L<App::karr::BoardStore>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/karr/issues>.

=head2 IRC

Join C<#langertha> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
