package TestAgent;
use strict;
use warnings;

# k402: a fake agent that only has to move a card, without a perl start. The
# test writes the finished version of every open card now, puts the refs back,
# and the agent's sh command switches one of them with `git update-ref`.
#
#     my $command = "echo done; " . mover($repo);          # first open card
#     my $command = mover( $repo, 'review', task => 1 );   # the $KARR_TASK card
#
# Call it after the cards exist: what it can move is fixed at the call. Without
# `task`, each run of the command moves the lowest-numbered card not moved yet.
# Blocked and terminal cards are left alone. The command ends in `true`.
#
# The switch writes no activity-log entry and runs none of karr's client code:
# right for a run judged by board state, wrong where engagement, the log or
# auto-blocking is the subject. Keep a perl agent there.

use Carp qw( croak );
use Exporter qw( import );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use TestEnv;    # the k369 guard, before anything opens a repository
use App::karr::Git;
use App::karr::BoardStore;

our @EXPORT_OK = qw( mover );

sub mover {
    my ( $repo, $status, %opt ) = @_;
    $status //= 'done';
    my $git   = App::karr::Git->new( dir => "$repo" );
    my $store = App::karr::BoardStore->new( git => $git );

    my @lines;
    for my $task ( sort { $a->id <=> $b->id } $store->load_tasks ) {
        next if $task->has_blocked || $store->is_terminal_status( $task->status );
        my $ref = 'refs/karr/tasks/' . $task->id . '/data';
        my ($old) = $git->read_ref_with_oid($ref);
        $task->status($status);
        $store->save_task($task);
        my ($new) = $git->read_ref_with_oid($ref);
        system( 'git', '-C', "$repo", 'update-ref', $ref, $old ) == 0
            or croak "git update-ref $ref failed";
        push @lines, "$ref $new $old\n";
    }
    croak "mover: no open card in $repo" unless @lines;

    my $list = path( tempdir( CLEANUP => 1 ) )->child('mover.list');
    $list->spew(@lines);

    my $only = $opt{task}
        ? '[ "$ref" = "refs/karr/tasks/$KARR_TASK/data" ] || continue; '
        : '';
    return "while read ref new old; do $only"
        . "git -C '$repo' update-ref \"\$ref\" \"\$new\" \"\$old\" 2>/dev/null && break; "
        . "done < '$list'; true";
}

1;
