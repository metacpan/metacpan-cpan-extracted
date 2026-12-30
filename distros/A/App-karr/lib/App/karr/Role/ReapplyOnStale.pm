# ABSTRACT: Role running a command again when its push found the board moved

package App::karr::Role::ReapplyOnStale;
our $VERSION = '0.700';
use Moo::Role;
# Loaded without importing, for the reason App::karr::Role::SyncLifecycle gives:
# a role composes every sub in its package into its consumers, imported ones
# included.
use App::karr::Error ();

requires 'execute';

# Set by App::karr::Role::SyncLifecycle when it takes a stale push's writes back
# and wants the command to run again; read and cleared by the wrapper below.
has _stale_reapply => (
  is      => 'rw',
  default => 0,
);


use constant REAPPLY_RUNS => 3;

sub reapplies_after_stale_push { 1 }


around execute => sub {
  my ( $orig, $self, @args ) = @_;
  for my $run ( 1 .. REAPPLY_RUNS ) {
    $self->_stale_reapply(0);
    my @result;
    my $ok = eval { @result = $self->$orig(@args); 1 };
    return wantarray ? @result : $result[-1] if $ok;
    my $err = $@;
    die $err unless $self->_stale_reapply;
  }
  App::karr::Error::user_error(
      "The board kept changing underneath this command; it ran "
    . REAPPLY_RUNS . " times and published nothing.\n"
    . "Run it again once the board is quieter." );
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::karr::Role::ReapplyOnStale - Role running a command again when its push found the board moved

=head1 VERSION

version 0.700

=head1 DESCRIPTION

Composed by the commands that can decide again when their push finds that
another clone published in the window since their pull: C<create>, whose
card simply takes the next free id, and C<pick>, which moves on to the next
candidate when the card it claimed was claimed elsewhere first.

L<App::karr::Role::SyncLifecycle/sync_after> takes the command's own writes
back, pulls the other clone's version in, and asks for the run again; this role
wraps C<execute> and runs it once more from the top -- pull, decide, write,
push -- against the board as it is now. Every such command writes its output
after C<sync_after>, so a run that is taken back has printed nothing. Up to
three runs; a board that moves underneath every one of them ends the command
with exit 1 and nothing of it published.

Commands that print per card before their push, ask for confirmation, or
change a card the caller named (C<move>, C<edit>, C<handoff>, C<archive>,
C<delete>) do not compose this role. They stop with exit 1 and name the card
that changed: re-applying a person's change on top of somebody else's, unseen,
is the silent merge the guarded push exists to prevent.

=head2 reapplies_after_stale_push

Always true. L<App::karr::Role::SyncLifecycle> asks for it to know whether a
command whose push went stale can run again or has to stop.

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
