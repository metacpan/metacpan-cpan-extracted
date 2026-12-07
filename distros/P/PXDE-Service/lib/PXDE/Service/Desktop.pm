package PXDE::Service::Desktop;
use v5.36;
use Scalar::Util qw(weaken);
use JSON::PP ();

my %arity=(activate_window=>[1,2],minimize_window=>[1,1],close_window=>[1,2],
    switch_workspace=>[1,2],move_window=>[2,2]);
sub _uint ($v) {
    defined($v) && !ref($v) && $v =~ /\A(?:0|[1-9][0-9]{0,9})\z/ && $v<=4294967295;
}
sub new ($class,%args) {
    my $loop=delete($args{loop}) // die "loop is required\n";
    my $display=delete $args{display};
    my $timeout=delete($args{timeout}) // 5;
    my $change=delete($args{on_change}) // sub {};
    die "Unknown option: $_\n" for keys %args;
    die "Invalid callback\n" unless ref($change) eq 'CODE';
    require PXDE::X11::Client;
    PXDE::X11::Client->VERSION('0.004');
    my $self=bless {revision=>0,state=>'starting',pending=>{},on_change=>$change},$class;
    my $weak=$self; weaken($weak);
    $self->{worker}=PXDE::X11::Client->new(loop=>$loop,display=>$display,timeout=>$timeout,
        on_change=>sub ($c,$snapshot) {
            return unless $weak && $weak->{state} ne 'closed';
            $weak->{snapshot}=$snapshot;
            $weak->{state}='ready';
            $weak->_notify;
        },
        on_result=>sub ($c,$reply) { $weak->_result($reply) if $weak },
        on_error=>sub ($c,$error) {
            return unless $weak && $weak->{state} ne 'closed';
            warn "X11 worker: $error";
            delete $weak->{snapshot};
            $weak->{state}='failed';
            $weak->_notify;
        });
    return $self;
}
sub info ($self) {
    return {revision=>$self->{revision},state=>$self->{state},
        total=>scalar(@{$self->{snapshot}{windows}//[]})};
}
sub _notify ($self) {
    ++$self->{revision};
    $self->{on_change}->($self,$self->info);
}
sub snapshot ($self,$offset=0,$limit=128) {
    die "Invalid offset\n" unless _uint($offset);
    die "Invalid limit\n" unless _uint($limit) && $limit>=1 && $limit<=128;
    my $info=$self->info;
    my $s=$self->{snapshot};
    return {%$info,offset=>0+$offset,windows=>[]} unless $s;
    my $end=$offset+$limit-1;
    $end=$info->{total}-1 if $end >= $info->{total};
    my @page=$offset<$info->{total} ? @{$s->{windows}}[$offset..$end] : ();
    return {%$s,%$info,offset=>0+$offset,windows=>\@page};
}
sub control ($self,$method,$args,$done) {
    my $limits=$arity{$method};
    if (!$limits || @$args<$limits->[0] || @$args>$limits->[1] || grep {!_uint($_)} @$args) {
        $done->(undef,'invalid_args','Invalid desktop control arguments');
        return;
    }
    if ($self->{state} ne 'ready') {
        $done->(undef,'unavailable','X11 worker is not ready');
        return;
    }
    if (keys(%{$self->{pending}})>=64) {
        $done->(undef,'busy','Too many desktop control requests');
        return;
    }
    my $id=eval { $self->{worker}->$method(@$args) };
    if (!defined($id) || $self->{worker}->state ne 'ready') {
        $done->(undef,'outcome_unknown','Desktop control outcome is unknown');
        return;
    }
    $self->{pending}{$id}=$done;
}
sub _result ($self,$reply) {
    my $done=delete $self->{pending}{$reply->{id}} or return;
    if ($reply->{status} eq 'sent') {
        $done->({status=>'sent'},undef,undef);
    } elsif ($reply->{status} eq 'error') {
        $done->(undef,'desktop_error','Desktop control was rejected');
    } else {
        $done->(undef,'outcome_unknown','Desktop control outcome is unknown');
    }
}
sub pid ($self) { $self->{worker}->pid }
sub is_reaped ($self) { !$self->{worker} || $self->{worker}->is_reaped }
sub close ($self) {
    return if $self->{state} eq 'closed';
    $self->{state}='closed';
    delete $self->{snapshot};
    $self->{worker}->close if $self->{worker};
    $self->{pending}={};
}
sub DESTROY ($self) { local $@; eval { $self->close } }
1;
__END__

=head1 NAME

PXDE::Service::Desktop - Shared desktop state through an isolated X11 worker

=head1 DESCRIPTION

Internal service component. It uses one PXDE::X11::Client to run a
separate X11 worker. Blocking X11 calls stay outside the service loop.
The worker reports changes and replies using its private socket.

=head1 METHODS

=head2 new(loop => $loop, display => $display, timeout => 5, on_change => $callback)

Start the worker. The callback receives this component and its info
object when desktop state changes or the worker fails.

=head2 info

Return state (starting, ready, failed or closed), revision and total
window count.

=head2 snapshot($offset = 0, $limit = 128)

Return a page of windows plus desktop state, revision, total and offset.
The limit is 1 to 128. No windows are returned until the worker is ready.
Treat the returned data as read-only.

=head2 control($method, $args, $done)

Send an asynchronous desktop control request. The callback receives
a value, error code and error message. A sent result does not prove
that the window manager performed the operation. Do not replay an
unknown outcome.

=head2 pid, is_reaped

Return the worker PID and whether the loop has reaped the worker.

=head2 close

Close the worker. Keep driving the loop until is_reaped is true.
Does not stop the caller's loop.

=cut
