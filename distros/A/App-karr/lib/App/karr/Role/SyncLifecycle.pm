# ABSTRACT: Role providing sync lifecycle with retry and guard insurance

package App::karr::Role::SyncLifecycle;
our $VERSION = '0.700';
use Moo::Role;
use MooX::Options;
# Loaded without importing, and every call below is qualified: a Moo::Role
# composes every sub in its package into its consumers, imported ones included,
# so an imported user_error would become a method on every syncing command
# (#38). App::karr::Role::Output and App::karr::Role::TaskMutation say the same.
use App::karr::Error ();
use App::karr::CloneState;
use App::karr::SyncGuard;

option quiet => (
    is  => 'ro',
    doc => 'Suppress sync progress and retry messages (errors are still shown)',
    # Every syncing command carries --quiet. Per-command help suppresses it for
    # the same reason --dir is hidden (ticket k276): the page should list what
    # is interesting about THIS command, and --quiet is the same on all of them.
    hidden => 1,
);

option local_only => (
    is  => 'ro',
    default => 0,
    doc => 'Write to the local board refs only; skip the fetch and the push',
    # Left visible where --quiet is hidden (k291). --quiet and --dir are hidden
    # because they are the same uninteresting plumbing on every command; this is
    # a per-invocation behaviour change -- it is exactly how you keep a `karr
    # move`/`edit`/`handoff`/`create` from blocking on an unreachable remote --
    # so the command's own help page is where an agent hitting a transport
    # timeout should find it.
);

# Holds the SyncGuard for the duration of a command so its DESTROY-insurance
# actually spans the command body. sync_before stashes it here; sync_after
# neutralises it after a successful push. Without this the guard returned by
# sync_before was discarded in void context and pushed prematurely (#28).
has _sync_guard => (
    is      => 'rw',
    default => sub { undef },
);



sub sync_pull {
    my ( $self, %opt ) = @_;
    my $git = $self->_sync_git;

    my ($ok) = $self->_sync_attempts( 'Pull', $git,
        sub { $git->pull( undef, %opt ) } );

    # The git error is not repeated here. It was printed above the moment it
    # happened, and embedding a copy in the terminal message meant one failed
    # sync showed the same multi-line git output twice -- under --quiet too,
    # which silences the retry banners and nothing else (#27, #77). This half
    # now matches sync_after, which has always ended on the verdict alone.
    App::karr::Error::user_error(
        "Pull failed after 3 attempts. Nothing was changed.\n"
      . "Run 'karr sync' to retry." ) unless $ok;

    return 1;
}

# The git handle every method here works through. The duck-typed doubles the
# sync tests drive this role with expose it directly; the commands get it from
# App::karr::Role::BoardDiscovery.
sub _sync_git {
    my ($self) = @_;
    return $self->can('git') ? $self->git : $self->store->git;
}

# The retry loop -- the only one. Three attempts, the first silent, the retries
# announced from the second, errors always on STDERR and --quiet silencing the
# announcements but never an error.
#
# $label is 'Pull' or 'Push' and appears in both the banner and the git error
# line, so the wording every existing test pins is produced here and nowhere
# else. Returns ( $ok, $rejected, $stale, $denied ); the last three are only
# ever true when check_rejection was asked for.
sub _sync_attempts {
    my ( $self, $label, $git, $attempt, %opt ) = @_;

    my $ok       = 0;
    my $err      = '';
    my $shown    = '';
    my $rejected = 0;
    my $stale    = 0;
    my $denied   = 0;
    for my $try ( 1 .. 3 ) {
        # Retry-only: attempt 1 is silent; only announce the actual retries.
        print STDERR "$label retry $try of 3...\n"
          if $try > 1 && !$self->quiet;
        $ok = $attempt->();
        if ($ok) {
            print STDERR "$label succeeded.\n" if $try > 1 && !$self->quiet;
            last;
        }

        # A stale push (k322) is not an error to show and not a failure to
        # try again: the remote moved underneath refs this push carried, the
        # same push can never land, and what it needs is a pull first. The
        # caller decides what follows (sync_after); nothing is printed here.
        if ( $opt{check_rejection} && $git->can('push_stale')
             && @{ $git->push_stale } ) {
            $stale = 1;
            last;
        }
        # Errors always reach STDERR, even under --quiet (#27). But the same
        # error once per attempt is not three pieces of information, and
        # last_error is multi-line now that a rejection lists a reason per ref
        # (#84) -- three copies of that buries the one thing worth reading. A
        # repeat of what was just printed is dropped; a *different* error still
        # gets its own line.
        $err = $self->_sync_error_line( $label, $git->last_error );
        print STDERR "  $err\n" if $err ne $shown;
        $shown = $err;

        if ( $opt{check_rejection} ) {
            # Write access denied is as final as a rejection (k333): no
            # credentials, a key the remote does not accept, a read-only key
            # are all still true a second later, so the other two attempts
            # would only collect the same denial. Asked first, because a
            # denied CLI push can list its refs as refused too.
            $denied = $self->_push_denied($git);
            last if $denied;

            # A per-ref rejection is final (#84): the remote was reached and
            # said no, so two more attempts would only collect the same
            # refusal twice more, at a second each, on every writing command.
            # The `can` is for the duck-typed git objects the sync tests drive
            # this role with.
            #
            # Except when the answer was "another push got to this ref first",
            # which is contention and not a refusal: the same refspec lands on
            # the next attempt. That is what the retry loop is for, and
            # skipping it turned a `karr create` that had already written its
            # card into a failed command on every parallel run (#181). Only a
            # push whose rejections are *all* contention is retried, so one
            # protected ref still ends it the way #84 requires.
            $rejected = $git->can('push_rejections')
                     && @{ $git->push_rejections } ? 1 : 0;
            $rejected = 0
              if $rejected && $git->can('push_contention') && $git->push_contention;
            last if $rejected;
        }

        sleep 1 if $try < 3;
    }
    return ( $ok, $rejected, $stale, $denied );
}

# "git push failed: <why>" -- unless <why> already says that much. The guarded
# board push reports its CLI failure as "git push failed: ...", a timed-out
# run as "git push timed out ...", and prefixing those again printed
# "git push failed: git push failed: fatal: ..." (k333).
sub _sync_error_line {
    my ( $self, $label, $why ) = @_;
    my $verb = lc $label;
    $why //= 'unknown error';
    return $why if $why =~ /\Agit \Q$verb\E\b/;
    return "git $verb failed: $why";
}

# The push just made was denied write access (App::karr::Git/push_failure).
# The `can` is for the duck-typed git objects the sync tests drive this role
# with, the same way push_rejections and push_stale are asked.
sub _push_denied {
    my ( $self, $git ) = @_;
    return 0 unless $git->can('push_failure');
    my $failure = $git->push_failure or return 0;
    return ( $failure->{class} // '' ) eq 'denied' ? 1 : 0;
}


sub refuse_if_read_only {
    my ($self) = @_;
    my $state = App::karr::CloneState->for_git( $self->_sync_git ) or return 1;
    return $state->refuse_writes;
}


sub sync_before {
    my ( $self, %opt ) = @_;
    my $writes = exists $opt{writes} ? delete $opt{writes} : 1;

    # --local-only writes to the board's local refs and never reaches the
    # remote, so the fetch is skipped. The command still writes, so a guard is
    # created for the callers that capture one (Backup/Repair/Unlock call ->done
    # on it), but it is spent immediately: with the push skipped in sync_after,
    # neither the guard's DESTROY nor bin/karr's END-block flush may turn that
    # skip into a push at process teardown.
    $self->sync_pull(%opt) unless $self->local_only;

    # The door (k333): a clone that cannot publish a board change refuses it
    # here, after the pull -- reading keeps working -- and before the first
    # ref write, so there is nothing to take back and nothing to push.
    $self->refuse_if_read_only if $writes;

    # Stash the guard on the object so it outlives sync_before's return and
    # covers the whole command body; sync_after neutralises it on success.
    my $git = $self->_sync_git;
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => $self->quiet );
    $guard->done if $self->local_only;
    $self->_sync_guard($guard);

    # From here on the command writes against the board this pull produced,
    # and a stale push has to be able to take exactly those writes back
    # (k322, sync_after). The `can` is for the duck-typed doubles.
    $git->start_journal if $git->can('start_journal');
    return $guard;
}


# How many times one command pulls in what another clone published and pushes
# again before it gives up. Every round is a clone pushing inside this
# command's window, so the third one in a row is a board too busy to go on
# guessing at, not a race.
use constant STALE_ROUNDS => 3;

sub sync_after {
    my ( $self, %opt ) = @_;
    # For the denial below, not for the push.
    my $kept_here = delete $opt{kept_here};

    # --local-only skipped the fetch and spent the guard in sync_before; skip
    # the push to match, so nothing here reaches the remote. The refs are on the
    # local board, and `karr sync` publishes them once the remote is reachable
    # again.
    return if $self->local_only;

    my $git = $self->_sync_git;

    my ( $ok, $rejected, $stale, $denied );
    for my $round ( 1 .. STALE_ROUNDS ) {
        ( $ok, $rejected, $stale, $denied ) = $self->_sync_attempts( 'Push', $git,
            sub { $git->push( undef, undef, %opt ) }, check_rejection => 1 );
        last unless $stale;
        $self->_pull_after_stale_push($git) if $round < STALE_ROUNDS;
    }

    # Neutralise the insurance guard on both outcomes.
    #
    # On success: so its DESTROY does not fire a second, redundant push once
    # the command body returns (#28).
    #
    # On failure: the three attempts the insurance would make have just been
    # made and the error below carries the same "run karr sync" guidance, so
    # leaving the guard armed would only make the END flush in bin/karr (#37)
    # repeat the identical failing push, doubling both the delay and the noise
    # on an already-failing command. On a per-ref rejection the attempts were
    # not spent, but the answer was given (#84), so it holds there too, and on
    # a denial (k333) for the same reason.
    $self->_release_guard;

    return $self->_push_landed($git) if $ok;

    # Write access denied (k333): nothing of this command may stay in a clone
    # that cannot publish it, and the clone is read-only from here on.
    App::karr::Error::user_error( App::karr::CloneState->denied_push(
        $git, take_back => 1, kept_here => $kept_here ) ) if $denied;

    my $saved = App::karr::CloneState->failed_push($git);

    App::karr::Error::user_error(
        "Push rejected by the remote.\n$saved\n"
      . "The refs above were refused, not lost in transit, so pushing again "
      . "would only be refused again." ) if $rejected;

    App::karr::Error::user_error(
        "The remote kept changing underneath this push: "
      . $self->_name_board_refs( @{ $git->push_stale } ) . ".\n"
      . "$saved\nRun 'karr sync' to retry." ) if $stale;

    App::karr::Error::user_error( $self->_push_failed_message( $git, 'Push', $saved ) );
}

# "Push failed after 3 attempts", and for an unreachable remote which remote
# and why, so the advice to wait for it is not a guess.
sub _push_failed_message {
    my ( $self, $git, $what, $saved ) = @_;
    my $failure = $git->can('push_failure') ? $git->push_failure : undef;
    unless ( $failure && ( $failure->{class} // '' ) eq 'unreachable' ) {
        return "$what failed after 3 attempts.\n$saved\nRun 'karr sync' to retry.";
    }
    my $remote = $failure->{remote} // 'origin';
    my $url    = $git->can('push_url') ? $git->push_url($remote) : undef;
    my $where  = defined $url ? "'$remote' ($url)" : "'$remote'";
    my $reason = defined $failure->{reason} ? " ($failure->{reason})" : '';
    return "$what failed after 3 attempts: the remote $where could not be "
      . "reached$reason.\n$saved\n"
      . "Run 'karr sync' to retry once the remote can be reached.";
}

# A push that went through: the failure remembered from an earlier one is
# history, and a clone read-only since a denied push may write again -- when
# this push sent something, or, with nothing to send, the remote says so
# (App::karr::Git/probe_push_access). Only `karr sync` gets here in a denied
# clone; every other writing command was refused at the door.
sub _push_landed {
    my ( $self, $git ) = @_;
    my $state = App::karr::CloneState->for_git($git) or return;
    my $ro    = $state->read_only;
    my $sent  = $git->can('push_sent') ? $git->push_sent : 0;

    my $denied = $ro->{applies} && $ro->{mode} eq 'denied';
    if ( $denied && !$sent ) {
        my $can = $git->can('probe_push_access') ? $git->probe_push_access : undef;
        App::karr::Error::user_error(
            App::karr::CloneState->denied_push( $git, take_back => 1 ) )
          if defined $can && !$can;
        unless ($can) {
            App::karr::CloneState->mark_reported;
            my $failure = $git->push_failure;
            my $why = $failure && defined $failure->{reason} ? " ($failure->{reason})" : '';
            App::karr::Error::user_error(
                "karr: could not tell whether this clone can write '$ro->{remote}' "
              . "again$why: it stays read-only for the board.\n"
              . "Run 'karr sync' again once the remote can be reached." );
        }
        $sent = 1;
    }

    print STDERR "Write access to '$ro->{remote}' works again: this clone is no "
      . "longer read-only for the board.\n"
      if $state->note_push_landed( sent => $sent );
    return;
}

# A guarded push came back stale (k322): another clone published refs this
# push carried, in the window since this command's pull. Nothing went out.
#
# When the stale refs are only refs this command did not write -- older local
# work, the id counter -- the other clone's versions are pulled in (a genuine
# conflict parked and reported, as every pull does) and the push goes again.
#
# When the command's own writes are among them, they were decided against a
# board that no longer exists. They are taken back first (App::karr::Git/
# take_back_journal), so that neither the card nor the activity log entry
# about it goes out with a later push, and then the pull brings the other
# clone's version in. A command that can decide again on the new board --
# App::karr::Role::ReapplyOnStale: create takes the next free id, pick the next
# candidate -- runs once more from the top. Every other command stops with
# exit 1 and says which card changed: re-applying a move or an edit on top of a
# card somebody else just changed, without the caller ever seeing that change,
# would be the silent merge this whole path exists to prevent.
sub _pull_after_stale_push {
    my ( $self, $git ) = @_;
    my @own = $git->can('stale_own_writes') ? $git->stale_own_writes : ();

    unless (@own) {
        print STDERR "The remote changed "
          . $self->_name_board_refs( @{ $git->push_stale } )
          . " since this clone last synced; pulling that in first.\n"
          unless $self->quiet;
        $self->sync_pull;
        return;
    }

    my $took = $git->take_back_journal;
    # What the guard would insure has just been withdrawn.
    $self->_release_guard;
    $self->sync_pull;

    my $what = $self->_name_board_refs(@own);
    if ( $self->can('reapplies_after_stale_push') ) {
        print STDERR "$what changed on the remote while this command ran; "
          . "running it again on top of that.\n" unless $self->quiet;
        $self->_stale_reapply(1);
        die "karr: $what changed on the remote while this command ran\n";
    }

    # A ref the take-back could not put back (App::karr::Git/take_back_journal)
    # still holds this clone's version unless the pull just brought the
    # remote's in; only the ones it did not are worth naming.
    my @left = @{ ( ref $took eq 'HASH' && $took->{left} ) || [] };
    my $unpublished;
    if ( $git->can('unpublished_refs') ) {
        my $remote = ( $git->can('push_failure') && $git->push_failure || {} )->{remote};
        $unpublished = $git->unpublished_refs( $remote // 'origin' ) || {};
        @left = grep { $unpublished->{$_} } @left;
    }

    # This refusal is the report on the push (App::karr::CloneState/reported),
    # so no lasting warning follows it; whatever else is only in this clone --
    # older --local-only work, the id counter, the log -- it names itself.
    # Named once: what the take-back left is on the line before.
    my %said = map { $_ => 1 } @left;
    my @still = App::karr::CloneState->short_ref_names(
        { map { $_ => $unpublished->{$_} } grep { !$said{$_} } keys %{ $unpublished || {} } } );
    my $saved = @still ? App::karr::CloneState->saved_here_line(@still) . "\n" : '';
    App::karr::CloneState->mark_reported;

    App::karr::Error::user_error(
        "$what changed on the remote while this command ran.\n"
      . "Nothing this command wrote was published, but not all of it could be "
      . "taken back here: " . $self->_name_board_refs(@left) . " still "
      . ( @left == 1 ? 'holds' : 'hold' ) . " this clone's version, not the "
      . "remote's, and would go out with the next push.\n"
      . $saved
      . "Run the command again if it still applies." ) if @left;

    App::karr::Error::user_error(
        "$what changed on the remote while this command ran.\n"
      . "Nothing this command wrote was published, and it was taken back here: "
      . "this clone now holds the remote's version.\n"
      . $saved
      . "Run the command again if it still applies." );
}

# "task 12", or the ref's path below refs/karr/ for anything that is not a card.
sub _name_board_refs {
    my ( $self, @refs ) = @_;
    return join ', ', map {
        m{\Arefs/karr/tasks/(\d+)/data\z} ? "task $1"
          : m{\Arefs/karr/(.+)\z}         ? $1
          : $_
    } @refs;
}


sub sync_pull_foundation {
    my ($self) = @_;
    my $git = $self->_sync_git;

    my ($ok) = $self->_sync_attempts( 'Pull', $git,
        sub { $git->pull_foundation } );

    App::karr::Error::user_error(
        "Pull of refs/karr-foundation/ failed after 3 attempts.\n"
      . "The board is synced; the fleet namespace is not.\n"
      . "Run 'karr sync' to retry." ) unless $ok;

    return 1;
}


sub sync_push_foundation {
    my ($self) = @_;
    my $git = $self->_sync_git;

    my ( $ok, $rejected, $stale, $denied ) = $self->_sync_attempts( 'Push', $git,
        sub { $git->push_foundation }, check_rejection => 1 );
    if ($ok) {
        my $state = App::karr::CloneState->for_git($git);
        $state->note_push_landed( sent => $git->push_sent ) if $state;
        return;
    }

    App::karr::Error::user_error( App::karr::CloneState->denied_push($git) )
      if $denied;

    my $saved = App::karr::CloneState->failed_push($git);

    App::karr::Error::user_error(
        'Stale push: ' . $git->last_error . ".\n$saved\n"
      . "Run 'karr sync' to reconcile the fleet before pushing again." ) if $stale;

    App::karr::Error::user_error(
        "Push of refs/karr-foundation/ was rejected by the remote.\n$saved\n"
      . "The refs above were refused, not lost in transit, so pushing again "
      . "would only be refused again." ) if $rejected;

    App::karr::Error::user_error(
        $self->_push_failed_message( $git, 'Push of refs/karr-foundation/', $saved ) );
}

sub _release_guard {
    my ($self) = @_;
    if ( my $guard = $self->_sync_guard ) {
        $guard->done;
        $self->_sync_guard(undef);
    }
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::karr::Role::SyncLifecycle - Role providing sync lifecycle with retry and guard insurance

=head1 VERSION

version 0.700

=head1 DESCRIPTION

This role provides C<sync_before> and C<sync_after> methods that wrap Git pull
and push operations with retry logic. C<sync_before> creates a
L<App::karr::SyncGuard> and retains it on the object as insurance: if the
command body dies or croaks before C<sync_after> runs, the guard's DESTROY
pushes with 3 retries. Because the guard is held by the role (not by the
caller), commands may call both methods in void context; C<sync_after>
neutralises the guard so it never pushes twice.

Holding the guard on the command object is also why the CLI cannot rely on
DESTROY alone: L<MooX::Cmd>'s command chain keeps that object alive past
F<bin/karr>'s error handler, so on the die path the guard is only reaped in
global destruction, where pushing is forbidden. F<bin/karr> therefore drains
L<App::karr::SyncGuard/flush_armed> from an C<END> block.

Commands that compose this role must also have a C<store> attribute (provided
by L<App::karr::Role::BoardDiscovery>) with a C<git> accessor.

L</sync_pull_foundation> and L</sync_push_foundation> are the same two halves
for C<refs/karr-foundation/*> (#190). They share the retry loop rather than
copying it -- there is exactly one in this file, and every attempt count, retry
banner and C<--quiet> rule is decided in it.

=head2 Local-only mode

The C<--local-only> option makes a writing command write to the board's
local C<refs/karr/*> and touch the remote in neither direction: L</sync_before>
skips the fetch and L</sync_after> skips the push. It exists for the
multi-board case where a mutating command (C<move>, C<edit>, C<handoff>,
C<create>, and every other command that composes this role) would otherwise
block in the caller's timeout on an unreachable or silent I<configured> remote,
because the fetch and push are inline and each is bounded only by
C<KARR_TRANSPORT_TIMEOUT> per attempt over three attempts.

A board with B<no> configured remote already syncs as a clean no-op -- both
L<App::karr::Git/pull> and L<App::karr::Git/push> return early on C<has_remote>
without a round trip -- so C<--local-only> is not needed there and changes
nothing. It is the reachable-but-slow or unreachable I<configured> remote that
it removes from the command's critical path. The default is unchanged: without
the option the fetch and push run exactly as before. The refs written under
C<--local-only> are canonical local board state; C<karr sync> publishes them
once the remote is reachable again.

=head2 Read-only clone

A clone whose remote denied it write access is read-only for the board
(L<App::karr::CloneState>): the first denied push takes the command's own
writes back, records the state in git config and ends on the denial message;
from then on L</sync_before> refuses every writing command after its pull and
before its first ref write, C<--local-only> included, so nothing is written
that could never be published. The same holds for a clone set read-only by
hand (C<karr readonly on>). Reading, and the pull, keep working.

=head1 METHODS

=head2 sync_pull

    $self->sync_pull;                          # the ordinary guarded pull
    $self->sync_pull( accept_wipe => 1 );      # karr sync --prune
    $self->sync_pull( accept_foreign => 1 );   # karr sync --accept-foreign-board

Pulls refs from remote with up to 3 attempts, and nothing else. Output is
retry-only: the first attempt is silent, retries are announced from attempt 2
("Pull retry 2 of 3..."), and errors always reach STDERR. C<--quiet>
additionally suppresses the retry announcements but never the errors. Each
distinct error is shown once: neither a repeat of the previous attempt's error
nor the message that ends the command prints it again.

Any named arguments are handed to L<App::karr::Git/pull> unchanged, on every
attempt. That is how C<karr sync>'s two safety valves reach the pull -- and
they are passed only when the caller passes them, so a command that calls this
(or L</sync_before>) bare still gets the wholesale-wipe and board-identity
refusals (#82, #95). Those refusals C<die> out of L<App::karr::Git/pull>
rather than returning false, so they end the pull on the first attempt instead
of being retried: they are the remote's state, not a transport failure.

This is L</sync_before> without the L<App::karr::SyncGuard>, for the one
caller that pulls and is not going to push -- C<karr sync --pull>, where an
armed guard would be a push at process teardown that the flag exists to
prevent. Everything that pulls in order to write calls C<sync_before>.

=head2 refuse_if_read_only

    $self->refuse_if_read_only;

Dies with the refusal (L<App::karr::CloneState/refuse_writes>, exit 1) when
this clone is read-only for the board, and returns true otherwise.
L</sync_before> calls it for every writing command; a command that writes
board refs without going through L</sync_before> calls it before its first
ref write.

=head2 sync_before

    $self->sync_before;
    $self->sync_before( accept_wipe => 1 );   # options reach Git::pull
    $self->sync_before( writes => 0 );        # a reader: never refused

L</sync_pull> plus the insurance: it runs the same retrying pull, forwarding
any named arguments to L<App::karr::Git/pull>, and then creates a
L<App::karr::SyncGuard>, retains it on the object (so it outlives the call and
covers the command body), and also returns it for callers that want to manage
it explicitly. C<sync_after> clears it on a successful push.

Between the pull and the guard it is the door every board write passes: in a
read-only clone (L</Read-only clone>) it refuses the command there, after the
pull and before anything is written, with exit 1 and the refusal
(L<App::karr::CloneState/refusal_message>). No push is attempted.
C<< writes => 0 >> is for the callers that take this lifecycle without
writing -- C<karr backup>, the dry run of C<karr repair>, the report of
C<karr unlock>, and C<karr sync>, which handles a read-only clone itself.

Under C<--local-only> (see L</Local-only mode>) the pull is skipped and the
returned guard is handed back already spent, so the callers that call
C<< $guard->done >> on it still get an object and no push can fire at teardown.
A read-only clone refuses it all the same: a change written there could never
be published.

=head2 sync_after

    $self->sync_after;                 # push with up to 3 attempts
    $self->sync_after( force => 1 );   # karr sync --push --force
    $self->sync_after( kept_here => 1 );   # karr unlock, after breaking a lock

Pushes refs to remote with up to 3 attempts, using the same retry-only output
convention as L</sync_before> (silent first attempt, retries announced from
attempt 2, errors always on STDERR, C<--quiet> silencing only the
announcements). It marks the retained guard done and clears it on both
outcomes: after a successful push there is nothing left to insure, and after a
failed one the guard's three attempts have just been spent, so re-running them
from L<App::karr::SyncGuard/flush_armed> would only repeat the failure.

A push the remote I<rejected> per ref (a pre-receive hook, a protected ref)
is not retried at all: the connection worked and the far side gave its answer,
which the error message carries ref by ref.

A push that was I<denied> write access (L<App::karr::Git/push_failure>: no
credentials for HTTPS, no SSH key the remote accepts, a read-only key, a
local repository this user cannot write) is not retried either: the git error
is shown once. Then the command's own writes are taken back -- the card, the
activity log entry and the id counter alike
(L<App::karr::Git/take_back_journal>) -- the clone becomes read-only for the
board (L<App::karr::CloneState>), and the command ends with exit 1 on
C<karr: write access to the remote 'origin' (URL) was denied: REASON.>,
C<Nothing was changed: this command's change was taken back, ...> and the way
to give this clone write access (L<App::karr::CloneState/denial_message>). A
ref the take-back could not put back -- another process wrote it since, or
the reset failed -- is named instead, as still in this clone and not on the
remote; the clone becomes read-only all the same.

Only a remote that could not be I<reached> -- the name did not resolve, the
connection was refused or timed out -- and a failure of no recognised kind get
all three attempts. Every failure but a denial ends on what is saved in this
clone and not on the remote (C<Saved in this clone, not on the remote: #12,
log, next-id.>, L<App::karr::CloneState/saved_here_line>) and is remembered in
git config, for the lasting warning later commands print
(L<App::karr::CloneState/warning_lines>).

A push that lands forgets that failure. One that really sent refs
(L<App::karr::Git/push_sent>) also lifts a C<denied> read-only state, which is
how C<karr sync> -- the one command that pushes in a denied clone -- finds out
that the clone can write again. When it has nothing to send, it asks the
remote instead (L<App::karr::Git/probe_push_access>): an empty push proves
nothing.

The board push is guarded (L<App::karr::Git/push>): each ref goes out
only while the remote still holds what this clone last saw there. When
another clone published one of them since this command's pull, the push is
I<stale> (L<App::karr::Git/push_stale>) and sending it again cannot help.
What happens instead depends on whose refs went stale:

=over 4

=item * Only refs this command did not write -- older local work, the id
counter: the other clone's versions are pulled in (a genuine conflict parked
and reported, as on every pull) and the push goes again, up to three rounds.

=item * Refs this command wrote: they were decided against a board that no
longer exists. They are taken back (L<App::karr::Git/take_back_journal> --
the card and the activity log entry alike, so neither goes out later), the
other clone's version is pulled in, and then a command composing
L<App::karr::Role::ReapplyOnStale> (C<create>, C<pick>) runs again from the
top; every other command stops with exit 1, naming the card that changed and
saying that nothing of it was published -- and, when the take-back could not
put a ref back and the pull did not replace it either, that this ref still
holds this clone's version and would go out with the next push. Whatever else
is only in this clone and not on the remote -- older C<--local-only> work, the
id counter, the log -- follows on the saved-here line
(L<App::karr::CloneState/saved_here_line>), each ref named once, before
C<Run the command again if it still applies.> Like every other push-failure
message this one counts as reported (L<App::karr::CloneState/reported>), so no
lasting warning repeats it.

=back

C<< force => 1 >> is handed to L<App::karr::Git/push>: the unguarded push of
every local board ref, for C<karr sync --push --force> alone.

C<< kept_here => 1 >> is for a command that also changed this clone where no
push goes, and the take-back does not reach: C<karr unlock>, which breaks a
lock under C<refs/karr-local/>. A denial then does not say C<Nothing was
changed> about it (L<App::karr::CloneState/denial_message>).

Under C<--local-only> (see L</Local-only mode>) this returns immediately without
pushing: the fetch was skipped and the guard already spent in L</sync_before>,
so the local refs stay put until C<karr sync>.

=head2 sync_pull_foundation

    $self->sync_pull_foundation;

L</sync_pull> for C<refs/karr-foundation/*> -- karr-foundation's shared chain,
run logs and question mailbox (L<App::karr::Foundation::ChainStore>). Same three
attempts, same retry-only output, same C<--quiet> contract, because it is the
same loop; only what it calls differs (L<App::karr::Git/pull_foundation>).

The terminal message is its own, and that is the point: this half runs behind
the board's, so "Nothing was changed" would be a lie about a board that has
just been synced. There are no C<accept_wipe>/C<accept_foreign> options to
forward, because the fleet namespace has neither guard -- see
L<App::karr::Git/pull_foundation>.

C<karr sync> is the only caller. The implicit sync every writing command makes
(L</sync_before>, L</sync_after>) stays board-only: a stale chain costs a
planning round, a stale board costs correctness, and nothing outside the fleet
should pay for a namespace it does not have.

=head2 sync_push_foundation

    $self->sync_push_foundation;

L</sync_after> for C<refs/karr-foundation/*>, minus the
L<App::karr::SyncGuard>: the guard insures a command body that wrote board refs
and died, and nothing in a command body writes this namespace. The rejection
and denial verdicts are the same ones L</sync_after> uses, contention
included, since it is the same remote answering. A denial takes nothing back
-- C<karr sync> wrote nothing of its own -- but the clone learns it all the
same (L<App::karr::CloneState>) and the message is the same one: the remote
denies this clone write access, whichever namespace asked.

The fleet push is guarded against the fleet's own remote mirror. A stale
expectation is reported separately from a remote rejection: this method stops
and asks the caller to reconcile with C<karr sync>, rather than retrying the
unchanged losing update. As with the board transport, a non-atomic route can
publish some refs before a different ref is refused.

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
