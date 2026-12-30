# ABSTRACT: Write the ref-backed board out as a tasks/ file view

package App::karr::Cmd::Materialize;
our $VERSION = '0.700';
use Moo;
use MooX::Cmd;
use MooX::Options (
  usage_string => 'USAGE: karr materialize DIR [--dir PATH] [--force] [--json]',
);
use App::karr::Role::BoardAccess;
use App::karr::Role::Output;
use App::karr::Error qw( command_hint );

with 'App::karr::Role::BoardAccess', 'App::karr::Role::Output';


option force => (
  is => 'ro',
  doc => 'Replace config.yml and cards already in DIR',
);

sub execute {
  my ($self, $args_ref, $chain_ref) = @_;

  $self->check_positional_args($args_ref, 1);

  my ($dir) = $self->positional_args($args_ref);
  die "Usage: karr materialize DIR [--force] [--json]\n"
    . command_hint( 'materialize', '../board' ) . "\n"
    unless defined $dir && length $dir;

  # Read-only: materialize reflects the current local refs into files, so it
  # syncs nothing (matching the reading commands list/show/board).
  my $store = $self->store;
  # Same sentence as everywhere else, with the way out spelled as the command
  # instead of quoted inside the prose, and last (ticket k263).
  die "No karr board found:\n" . command_hint('init') . "\n"
    unless $store->has_board_refs;

  # DIR stays as typed: relative to the current directory, and named that way
  # in every message.
  my $view = $store->materialize_to( $dir, force => $self->force );

  my @tasks = $store->load_tasks;

  # The view is a task collection (like `list`), so --json always emits an
  # array -- never a bare object for a one-task board.
  return $self->print_json([ map { $_->to_json_hash } @tasks ]) if $self->json;

  printf STDERR "Materialized %d task(s) to %s\n", scalar @tasks, $view;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::karr::Cmd::Materialize - Write the ref-backed board out as a tasks/ file view

=head1 VERSION

version 0.700

=head1 SYNOPSIS

    karr materialize ../board
    karr materialize ../board --force
    karr materialize ../board --json
    karr materialize ../board --dir path/to/repo

=head1 DESCRIPTION

Writes the canonical C<refs/karr/*> board into C<DIR> as a kanban-md compatible
file view: a F<config.yml> plus a F<tasks/> directory of Markdown cards. C<DIR>
is required, is relative to the current directory and is created when needed;
C<--dir> names the board's repository and does not change what C<DIR> means. A
directory outside the repository is the usual choice. The view is disposable:
it is never the source of truth, and writing through it only takes effect via
C<karr import>.

The refs are read but never modified, so this command performs no remote sync.

When C<DIR> already holds a F<config.yml> or a card (F<tasks/NNN-slug.md>), the
command names them, writes nothing and exits 1. C<--force> replaces the
F<config.yml> and removes the old cards before writing the current ones. Any
other file is left alone, and no F<.gitignore> is read or written.

=head1 OPTIONS

=over 4

=item * C<--force>

Replace the F<config.yml> and cards already in C<DIR>.

=item * C<--json>

Print the materialized tasks as a JSON array instead of a human-readable
summary.

=back

=head1 SEE ALSO

L<karr>, L<App::karr>, L<App::karr::Cmd::Import>, L<App::karr::BoardStore>,
L<App::karr::Task>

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
