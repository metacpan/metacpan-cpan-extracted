package App::teai::Session;
use v5.36;
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Config ();
use App::teai::Lead ();
use App::teai::Presence ();

our $VERSION = '0.08';

sub _err ($code, $msg, %more) { eval { App::teai::Err::fail($code, $msg, %more) }; $@ }

sub peers ($bus, $ids, $cb) {
    App::teai::Presence::list($bus, sub ($peers, $err = undef) {
        my ($e) = $peers ? grep { defined } map { ($peers->{$_} // {})->{error} } @$ids : ($err);
        return $cb->($peers) unless defined $e;
        return $cb->(undef, _err(3, 'the hub has no teai_peers bucket: run teai init')) if App::teai::Bus::no_bucket($e);
        my $reason = 'cannot read presence (' . App::teai::Bus::_text($e) . ')';
        $cb->(undef, _err(3, "$reason; add --force to remove without the live check", reason => $reason));
    });
}

sub clear_runtime ($id, $lock = undef) {
    return undef unless lstat App::teai::Config::runtime_path();
    my $e = '';
    if (!$lock) {
        $lock = eval { App::teai::Config::reader_lock($id, 1) };
        $e = $@;
    }
    my $why = $lock ? undef
        : !$e ? 'another process holds its reader lock'
        : App::teai::Bus::_text($e);
    if (!defined $why) {
        my $dir = App::teai::Config::runtime_dir();
        for my $f (map { "$dir/$id.$_" } qw(wake wake.lock waiter reader)) {
            $why //= "cannot remove $f: $!" unless unlink $f or $!{ENOENT};
        }
    }
    return $why;
}

sub remove ($bus, $id, @args) {
    my $cb = pop @args;
    my %o = @args;
    my $force = $o{force};
    my $peers = $o{peers} // ($force ? {} : die "Session::remove needs peers without force\n");
    $bus->consumer_info($id, sub ($info, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->({ missing => 1 }) unless $info;
        my ($lock, $reader);
        if (!$force && lstat(App::teai::Config::runtime_path() . "/$id.reader")) {
            $lock = eval { App::teai::Config::reader_lock($id, 1) };
            $reader = !$lock && !length $@;
        }
        my $live = ($peers->{$id} // {})->{live} // [];
        my @busy = $force ? () : (
            ($info->{num_waiting} ? "waiting=$info->{num_waiting}" : ()),
            ($info->{num_ack_pending} ? "held=$info->{num_ack_pending}" : ()),
            (@$live ? 'live=' . join(',', @$live) : ()),
            ($reader ? 'reader' : ()),
        );
        return $cb->({ busy => \@busy }) if @busy;
        $bus->mark_removed($id, $o{by}, sub ($ok, $e = undef) {
            return $cb->(undef, App::teai::Bus::no_bucket($e)
                ? _err(3, 'the hub has no teai_removed bucket: run teai init') : $e) if defined $e;
            $bus->remove_session($id, sub ($gone, $e2 = undef) {
                return $cb->(undef, $e2) if defined $e2;
                my $left = clear_runtime($id, $lock);
                undef $lock;
                App::teai::Lead::release($bus, $id, sub ($ok, $e3 = undef) {
                    $cb->({ removed => 1, left => $left, leases => defined $e3 ? App::teai::Bus::_text($e3) : undef });
                });
            });
        });
    });
}

1;
__END__

=head1 NAME

App::teai::Session - remove a session and clear its runtime files

=head1 DESCRIPTION

The code behind L<App::teai/session rm>. Callers run in the event
loop; every sub calls back there and never runs a nested loop. Errors
are L<App::teai::Err> objects; code 3 for the hub.

=over 4

=item C<peers($bus, $ids, $cb)>

The live check: calls C<$cb> with the hash of C<Presence::list>.
Fails only with code 3: C<the hub has no teai_peers bucket: run teai
init>, or C<cannot read presence (ERROR); add --force to remove
without the live check> (field C<reason> holds the text before
C<;>).

=item C<remove($bus, $id, %o, $cb)>

Stores the removal mark, deletes the inbox, clears this host's runtime
files and releases the leases. Options: C<by>, C<force> (skip the
in-use check), C<peers> (required without C<force>; dies at once
without either). Calls back with C<{missing}> (no inbox), C<{busy =
E<gt> [PARTS]}> (C<waiting=N>, C<held=N>, C<live=K[,K]>, C<reader>),
or C<{removed, left, leases}> (why runtime files and leases were
left, when they were). A missing removal bucket fails with code 3
C<the hub has no teai_removed bucket: run teai init>.

=item C<clear_runtime($id, $lock = undef)>

Removes F<ID.wake>, F<ID.wake.lock>, F<ID.waiter> and F<ID.reader>
(reader file last) under C<$lock>, or a lock it takes without waiting.
Returns undef on success or without a runtime directory, else why the
files were left.

=back

=head1 AUTHOR

vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut
