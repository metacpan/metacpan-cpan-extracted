package PXDE::Panel::Remote;
use v5.36;
use Scalar::Util qw(weaken);

sub new ($class,%args) {
    my $loop=delete($args{loop}) // die "loop is required\n";
    my $dir=delete $args{runtime_dir};
    my %cb;
    for my $name (qw(on_change on_result on_error)) {
        $cb{$name}=delete($args{$name}) // sub {};
        die "$name must be a code reference\n" unless ref($cb{$name}) eq 'CODE';
    }
    die "Unknown option: $_\n" for keys %args;
    require PXDE::Service::Client;
    my $self=bless {state=>'starting',generation=>0,loading=>0,%cb},$class;
    my $weak=$self; weaken($weak);
    $self->{client}=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
        on_ready=>sub ($c) {
            return unless $weak;
            $c->subscribe('desktop.changed',sub ($c,$r) {
                return unless $weak;
                return $weak->_fail($r->{error}) unless $r->{status} eq 'ok';
                $weak->{subscribed}=1;
                $weak->_reload;
            });
        },
        on_event=>sub ($c,$e) {
            return unless $weak && $e->{topic} eq 'desktop.changed';
            ++$weak->{generation};
            $weak->_reload;
        },
        on_error=>sub ($c,$error) { $weak->_fail($error) if $weak },
        on_close=>sub ($c) { $weak->_fail('Service connection closed') if $weak });
    return $self;
}
sub state ($self) { $self->{state} }
sub is_reaped ($self) { 1 } # The service, not the panel, owns the worker.
sub _fail ($self,$error) {
    return if $self->{state} eq 'closed' || $self->{state} eq 'failed';
    $self->{state}='failed';
    $self->{loading}=0;
    $self->{on_error}->($self,$error // 'Desktop unavailable');
}
sub _reload ($self) {
    return if !$self->{subscribed} || $self->{loading} || $self->{state} eq 'closed' || $self->{state} eq 'failed';
    $self->{loading}=1;
    $self->_page({generation=>$self->{generation},windows=>[]},0);
}
sub _restart ($self) { $self->{loading}=0; $self->_reload }
sub _page ($self,$job,$offset) {
    my $weak=$self; weaken($weak);
    $self->{client}->desktop_snapshot($offset,128,sub ($c,$r) {
        return unless $weak && $weak->{state} ne 'closed' && $weak->{state} ne 'failed';
        return $weak->_fail($r->{error}) unless $r->{status} eq 'ok';
        return $weak->_restart if $job->{generation}!=$weak->{generation};
        my $v=$r->{value};
        if ($v->{state} eq 'starting') {
            $weak->{loading}=0;
            return;
        }
        return $weak->_fail('X11 worker unavailable') unless $v->{state} eq 'ready';
        $job->{revision}//=$v->{revision};
        return $weak->_restart if $job->{revision}!=$v->{revision};
        push @{$job->{windows}},@{$v->{windows}};
        my $next=@{$job->{windows}};
        return $weak->_fail('Invalid desktop page') if $next<$v->{total} && $next==$offset;
        return $weak->_page($job,$next) if $next<$v->{total};
        $weak->{loading}=0;
        $weak->{state}='ready';
        $weak->{on_change}->($weak,{%$v,windows=>$job->{windows},offset=>0});
    });
}
sub _request ($self,$method,@args) {
    die "Desktop client is not ready\n" unless $self->{state} eq 'ready' && !$self->{loading};
    my $weak=$self; weaken($weak);
    return $self->{client}->request("desktop.$method",\@args,sub ($c,$r) {
        return unless $weak && $weak->{state} ne 'closed';
        my $status=$r->{status} eq 'ok' ? $r->{value}{status}
            : ($r->{code}//'') eq 'outcome_unknown' || $r->{status} eq 'unknown' ? 'unknown' : 'error';
        $weak->{on_result}->($weak,{id=>$r->{id},status=>$status,error=>$r->{error}});
    });
}
sub activate_window ($self,$id,$time=0) { $self->_request('activate_window',$id,$time) }
sub minimize_window ($self,$id) { $self->_request('minimize_window',$id) }
sub close_window ($self,$id,$time=0) { $self->_request('close_window',$id,$time) }
sub switch_workspace ($self,$index,$time=0) { $self->_request('switch_workspace',$index,$time) }
sub move_window ($self,$id,$index) { $self->_request('move_window',$id,$index) }
sub close ($self) {
    return if $self->{state} eq 'closed';
    $self->{state}='closed';
    $self->{client}->close if $self->{client};
    delete @{$self}{qw(on_change on_result on_error)};
}
sub DESTROY ($self) { local $@; eval { $self->close } }
1;
__END__

=head1 NAME

PXDE::Panel::Remote - Use desktop state from PXDE::Service

=head1 DESCRIPTION

Connect to the running service instead of starting a private X11 worker.
The adapter receives desktop change events and loads a complete snapshot,
one page at a time. It restarts the read if the desktop changes between
pages. The panel only sees complete snapshots.

=head2 new(loop => $loop, runtime_dir => $dir, on_change => $cb, on_result => $cb, on_error => $cb)

Connect and subscribe asynchronously. Callback arguments match
PXDE::X11::Client. The runtime directory defaults to XDG_RUNTIME_DIR.

=head2 state

Return starting, ready, failed or closed.

=head2 activate_window, minimize_window, close_window, switch_workspace, move_window

Send asynchronous requests with the same arguments as PXDE::X11::Client.
A sent result does not mean the window manager acted on the request.
Unknown results are not retried.

=head2 close, is_reaped

Close only the IPC connection. The service owns its worker, so
is_reaped always returns true; the panel has no child to wait for.

=cut
