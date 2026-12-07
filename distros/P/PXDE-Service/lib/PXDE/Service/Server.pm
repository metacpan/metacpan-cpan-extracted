package PXDE::Service::Server;
use v5.36;
use Linux::Event 0.120;
use Linux::Event::IO::Sock::Listener;
use Scalar::Util qw(weaken refaddr);
use JSON::PP ();
use PXDE::Service ();
use PXDE::Service::IPC;
use PXDE::Service::Catalog;
use PXDE::Service::Icons;
use PXDE::Service::Launcher;
use PXDE::Service::Desktop;
use PXDE::Service::Endpoint qw(socket_path acquire_lock peer_uid);
use PXDE::Service::Protocol qw(encode_message decode_message valid_request valid_topic event result error_result);

sub new ($class, %args) {
    die "Linux is required\n" unless $^O eq 'linux';
    my $loop = delete($args{loop}) // die "loop is required\n";
    my $path = socket_path(delete $args{runtime_dir});
    my $catalog_enabled = delete($args{catalog}) // 1;
    my $catalog_options = delete($args{catalog_options}) // {};
    my $icons_enabled = delete($args{icons}) // $catalog_enabled;
    my $icon_options = delete($args{icon_options}) // {};
    my $icon_size = delete($args{icon_size}) // 32;
    my $terminal = delete $args{terminal};
    my $x11 = delete($args{x11}) // 0;
    my $display = delete $args{display};
    my $x11_timeout = delete($args{x11_timeout}) // 5;
    die "Unknown option: $_\n" for keys %args;
    my $lock = acquire_lock($path);
    my $self = bless { path => $path, lock => $lock, clients => {}, topics => { 'service.status' => 1 }, owner => $$ }, $class;
    my $weak = $self;
    weaken($weak);
    if ($catalog_enabled) {
        $self->{topics}{'applications.changed'}=1;
        $self->{catalog}=PXDE::Service::Catalog->new(loop=>$loop,options=>$catalog_options,
            on_change=>sub ($catalog,$change) {
                return unless $weak && $weak->{listener};
                # A very large change can be represented as an invalidation.
                my $ok=eval { $weak->publish('applications.changed',$change); 1 };
                $weak->publish('applications.changed',{
                    revision=>$change->{revision},live=>$change->{live},
                    reset=>JSON::PP::true}) unless $ok;
                $weak->{icons}->update_names([$catalog->icon_names]) if $weak->{icons};
            });
    }
    if ($self->{catalog}) {
        $self->{topics}{'applications.exited'}=1;
        $self->{launcher}=PXDE::Service::Launcher->new(loop=>$loop,catalog=>$self->{catalog},
            terminal=>$terminal,on_event=>sub ($launcher,$record) {
                $weak->publish('applications.exited',$record) if $weak && $weak->{listener};
            });
    }
    if ($icons_enabled) {
        $self->{topics}{'icons.changed'}=1;
        my @names=$self->{catalog} ? $self->{catalog}->icon_names : ();
        $self->{icons}=PXDE::Service::Icons->new(loop=>$loop,options=>$icon_options,
            size=>$icon_size,names=>\@names,on_change=>sub ($icons,$info) {
                $weak->publish('icons.changed',$info) if $weak && $weak->{listener};
            });
    }
    if ($x11) {
        $self->{topics}{'desktop.changed'}=1;
        $self->{desktop}=PXDE::Service::Desktop->new(loop=>$loop,display=>$display,
            timeout=>$x11_timeout,on_change=>sub ($desktop,$info) {
                $weak->publish('desktop.changed',$info) if $weak && $weak->{listener};
            });
    }
    $self->{listener} = Linux::Event::IO::Sock::Listener->new(
        loop => $loop, unix => $path, permissions => 0600, unlink_on_close => 1,
        on_accept => sub ($listener, $s) {
            my $uid = peer_uid($s->fh);
            if (!$weak || !defined($uid) || $uid != $< || keys(%{$weak->{clients}}) >= 32) {
                $s->close;
                return;
            }
            $weak->{clients}{refaddr($s)} = { stream=>$s, subscriptions=>{}, pending=>{} };
        },
        on_error => sub ($listener, $error) { warn "Service listener: $error\n" },
        stream => {
            class => 'PXDE::Service::IPC',
            on_message => sub ($s, $bytes) {
                if ($weak) { $weak->_message($s, $bytes) }
                else { $s->close }
            },
            on_eof => sub ($s) { $s->close },
            on_error => sub ($s, $error) { $s->close },
            on_close => sub ($s) { delete $weak->{clients}{refaddr($s)} if $weak },
        },
    );
    return $self;
}

sub path ($self) { $self->{path} }
sub client_count ($self) { scalar keys %{$self->{clients}} }

sub _message ($self, $s, $bytes) {
    return $s->close unless exists $self->{clients}{refaddr($s)};
    my $m = eval { decode_message($bytes) };
    return $s->close unless $m && valid_request($m);
    my $client=$self->{clients}{refaddr($s)};
    return $s->close if exists $client->{pending}{$m->{id}};
    my $reply;
    if ($m->{method} eq 'ping') {
        $reply = @{$m->{args}}
            ? error_result($m->{id}, 'invalid_args', 'ping takes no arguments')
            : result($m->{id}, { pong => JSON::PP::true, version => $PXDE::Service::VERSION });
    } elsif ($m->{method} eq 'applications.list' || $m->{method} eq 'applications.categories') {
        if (!$self->{catalog}) {
            $reply=error_result($m->{id},'unavailable','Application catalog is disabled');
        } else {
            my $value;
            my $ok=eval {
                if ($m->{method} eq 'applications.list') {
                    die "Too many arguments\n" if @{$m->{args}}>4;
                    $value=$self->{catalog}->applications(@{$m->{args}});
                } else {
                    die "Unexpected arguments\n" if @{$m->{args}};
                    $value=$self->{catalog}->categories;
                }
                1;
            };
            $reply=$ok ? result($m->{id},$value)
                : error_result($m->{id},'invalid_args','Invalid application catalog arguments');
        }
    } elsif ($m->{method} eq 'applications.launch' || $m->{method} eq 'applications.running') {
        if (!$self->{launcher}) {
            $reply=error_result($m->{id},'unavailable','Application launcher is disabled');
        } elsif ($m->{method} eq 'applications.running') {
            $reply=@{$m->{args}} ? error_result($m->{id},'invalid_args','Unexpected arguments')
                : result($m->{id},$self->{launcher}->running);
        } elsif (@{$m->{args}}<1 || @{$m->{args}}>2) {
            $reply=error_result($m->{id},'invalid_args','Expected desktop ID and optional options');
        } else {
            my ($value,$code,$error)=$self->{launcher}->launch(@{$m->{args}});
            $reply=defined($value) ? result($m->{id},$value) : error_result($m->{id},$code,$error);
        }
    } elsif ($m->{method} eq 'icons.lookup' || $m->{method} eq 'icons.info') {
        if (!$self->{icons}) {
            $reply=error_result($m->{id},'unavailable','Icon cache is disabled');
        } else {
            my $value;
            my $ok=eval {
                if ($m->{method} eq 'icons.lookup') {
                    die "Expected one array argument\n" unless @{$m->{args}}==1;
                    $value=$self->{icons}->lookup($m->{args}[0]);
                } else {
                    die "Unexpected arguments\n" if @{$m->{args}};
                    $value=$self->{icons}->info;
                }
                1;
            };
            $reply=$ok ? result($m->{id},$value)
                : error_result($m->{id},'invalid_args','Invalid icon request');
        }
    } elsif ($m->{method} eq 'desktop.snapshot' || $m->{method} eq 'desktop.info') {
        if (!$self->{desktop}) {
            $reply=error_result($m->{id},'unavailable','X11 is disabled');
        } else {
            my $value;
            my $ok=eval {
                if ($m->{method} eq 'desktop.snapshot') {
                    die "Too many arguments\n" if @{$m->{args}}>2;
                    $value=$self->{desktop}->snapshot(@{$m->{args}});
                } else {
                    die "Unexpected arguments\n" if @{$m->{args}};
                    $value=$self->{desktop}->info;
                }
                1;
            };
            $reply=$ok ? result($m->{id},$value)
                : error_result($m->{id},'invalid_args','Invalid desktop arguments');
        }
    } elsif ($m->{method} =~ /\Adesktop\.(activate_window|minimize_window|close_window|switch_workspace|move_window)\z/) {
        my $method=$1;
        if (!$self->{desktop}) {
            $reply=error_result($m->{id},'unavailable','X11 is disabled');
        } else {
            my $id=$m->{id};
            $client->{pending}{$id}=1;
            my $weak=$self; weaken($weak);
            my $stream=$s; weaken($stream);
            $self->{desktop}->control($method,$m->{args},sub ($value,$code,$error) {
                return unless $weak && $stream;
                my $current=$weak->{clients}{refaddr($stream)} or return;
                return unless delete $current->{pending}{$id};
                $weak->_reply($stream,defined($value) ? result($id,$value)
                    : error_result($id,$code,$error));
            });
            return;
        }
    } elsif ($m->{method} eq 'subscribe' || $m->{method} eq 'unsubscribe') {
        my ($topic) = @{$m->{args}};
        if (@{$m->{args}} != 1 || !valid_topic($topic)) {
            $reply = error_result($m->{id}, 'invalid_args', 'One valid topic is required');
        } elsif (!$self->{topics}{$topic}) {
            $reply = error_result($m->{id}, 'unknown_topic', 'Unknown topic');
        } else {
            my $subs = $self->{clients}{refaddr($s)}{subscriptions};
            if ($m->{method} eq 'subscribe') { $subs->{$topic} = 1 }
            else { delete $subs->{$topic} }
            $reply = result($m->{id}, {topic=>$topic,
                subscribed=>$subs->{$topic} ? JSON::PP::true : JSON::PP::false});
        }
    } else {
        $reply = error_result($m->{id}, 'unknown_method', 'Unknown method');
    }
    $self->_reply($s,$reply);
}

sub _reply ($self,$s,$reply) {
    # The frame is accepted even when send returns false at the high
    # watermark. Disconnect slow clients rather than grow the queue.
    my $encoded=eval { encode_message($reply) };
    $encoded=encode_message(error_result($reply->{id},'response_too_large',
        'Response is too large; request a smaller page')) unless defined $encoded;
    my $ok = eval { $s->send($encoded) };
    $s->close unless $ok;
}

sub publish ($self,$topic,$value) {
    die "Server cannot cross fork\n" unless $$ == $self->{owner};
    die "Service is closed\n" unless $self->{listener};
    die "Unknown topic\n" unless valid_topic($topic) && $self->{topics}{$topic};
    my $bytes = encode_message(event($topic,$value));
    my $sent = 0;
    for my $client (values %{$self->{clients}}) {
        next unless $client->{subscriptions}{$topic};
        my $s = $client->{stream};
        my $ok = eval { $s->send($bytes) };
        if ($ok) { ++$sent }
        else { $s->close }
    }
    return $sent;
}

sub desktop_pid ($self) { $self->{desktop} ? $self->{desktop}->pid : undef }
sub desktop_reaped ($self) { !$self->{desktop} || $self->{desktop}->is_reaped }

sub close ($self) {
    return unless $$ == $self->{owner};
    if (my $listener = delete $self->{listener}) { $listener->close }
    if (my $launcher = delete $self->{launcher}) { $launcher->close }
    if (my $icons = delete $self->{icons}) { $icons->close }
    if (my $catalog = delete $self->{catalog}) { $catalog->close }
    my $clients = $self->{clients};
    $self->{clients} = {};
    $_->{stream}->close for values %$clients;
    $self->{desktop}->close if $self->{desktop};
    delete $self->{lock};
    return;
}

sub CLONE_SKIP { 1 }
sub DESTROY ($self) {
    local $@;
    eval { $self->close };
}

1;
__END__

=head1 NAME

PXDE::Service::Server - Headless local desktop service

=head1 SYNOPSIS

 use Linux::Event::Loop;
 use PXDE::Service::Server;
 my $loop = Linux::Event::Loop->new;
 my $server = PXDE::Service::Server->new(loop => $loop);
 $loop->run;
 $server->close;

=head1 DESCRIPTION

The server accepts local clients from the same user. It uses a Unix
socket in a private runtime directory. It does not run as root.

The server supports ping, subscriptions and application catalog requests.
It also provides shared icon lookup. Event topics are C<service.status>,
C<applications.changed>, C<icons.changed> and C<applications.exited>.
The service can also launch visible applications and report direct child exits. Up to 32 clients
may connect at once. Bad messages and clients with full output queues
are disconnected. Idle connections are allowed.

=head1 METHODS

=head2 new(loop => $loop, runtime_dir => $dir)

Start listening. The loop belongs to the caller. The optional directory
defaults to C<XDG_RUNTIME_DIR>. The application catalog starts by default.
Use C<catalog =E<gt> 0> to disable it for transport-only tests.
C<catalog_options> passes options to PXDE::DesktopEntry::Catalog.
Icons start by default when the catalog is enabled. Set C<icons> to
0 or 1 to control them separately. C<icon_options> passes theme and
path options to PXDE::IconTheme. C<icon_size> defaults to 32.
C<terminal> is an optional array of arguments used to start terminal apps.
Set C<x11 =E<gt> 1> to start an isolated desktop worker. Optional C<display>
and C<x11_timeout> select the X server and worker timeout (default 5 seconds).
Startup fails if another service owns
the endpoint or the directory is unsafe.

=head2 path

Return the Unix socket path.

=head2 client_count

Return the number of accepted clients.

=head2 publish($topic, $value)

Send an event to all clients subscribed to the topic. Returns the number
of clients that accepted the event without backpressure. Unknown topics
and oversized messages raise an exception. Clients cannot publish events.
This is an API for code running inside the service.

=head2 desktop_pid, desktop_reaped

Return the worker PID (undef if disabled) and whether it has been reaped.
After closing the server, keep driving the loop until desktop_reaped.

=head2 close

Stop listening, close clients and release the lock. This does not stop
the caller's loop. Safe to call more than once.

=cut
