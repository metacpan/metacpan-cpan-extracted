package PXDE::Service::Launcher;
use v5.36;
use Scalar::Util qw(weaken);
use PXDE::DesktopEntry::Launch  ();

use constant MAX_CHILDREN => 256;

sub _string ($value,$max) {
    return defined($value) && !ref($value) && length($value)
        && length($value)<=$max && $value !~ /\0/;
}
sub new ($class,%args) {
    my $loop=delete($args{loop}) // die "loop is required\n";
    my $catalog=delete($args{catalog}) // die "catalog is required\n";
    my $terminal=delete $args{terminal};
    my $event=delete($args{on_event}) // sub {};
    die "Unknown option: $_\n" for keys %args;
    die "Invalid terminal command\n" if defined($terminal) &&
        (ref($terminal) ne 'ARRAY' || !@$terminal || grep { !_string($_,4096) } @$terminal);
    die "on_event must be a code reference\n" unless ref($event) eq 'CODE';
    return bless {loop=>$loop,catalog=>$catalog,terminal=>$terminal,
        on_event=>$event,children=>{},next_id=>0,active=>1},$class;
}

sub _options ($opt) {
    die "Invalid launch options\n" unless ref($opt) eq 'HASH';
    my %copy;
    for my $key (keys %$opt) {
        my $v=$opt->{$key};
        if ($key eq 'action') {
            die "Invalid action\n" unless _string($v,256);
        } elsif ($key eq 'files' || $key eq 'urls') {
            die "Invalid launch inputs\n" unless ref($v) eq 'ARRAY' && @$v<=64
                && !grep { !_string($_,8192) } @$v;
            die "File paths must be absolute\n" if $key eq 'files' && grep { !m{\A/} } @$v;
        } else { die "Unknown launch option\n" }
        $copy{$key}=$v;
    }
    die "Supply files or URLs, not both\n" if @{$copy{files}//[]} && @{$copy{urls}//[]};
    return %copy;
}

sub launch ($self,$id,$opt={}) {
    return (undef,'unavailable','Application launcher is closed') unless $self->{active};
    return (undef,'invalid_args','Invalid desktop ID') unless _string($id,1024)
        && $id !~ m{[/\\]} && $id =~ /\.desktop\z/;
    my %options;
    my $valid=eval { %options=_options($opt); 1 };
    return (undef,'invalid_args','Invalid launch options') unless $valid;
    my $entry=$self->{catalog}->visible_entry($id);
    return (undef,'not_found','Application is not available') unless $entry;
    return (undef,'busy','Too many running child processes') if keys(%{$self->{children}})>=MAX_CHILDREN;
    return (undef,'busy','Launch ID limit reached') if $self->{next_id}>=0x7fffffff;
    my $launch_id=++$self->{next_id};
    my $weak=$self; weaken($weak);
    my $process=eval {
        $entry->launch(%options,loop=>$self->{loop},terminal=>$self->{terminal},
            exec_fallback=>1,stdin=>'null',stdout=>'null',stderr=>'null',
            on_exit=>sub ($p) { $weak->_exit($launch_id,$p) if $weak },
            on_error=>sub ($p,$error) { $weak->_error($launch_id,$p,$error) if $weak });
    };
    if (!$process) {
        warn "Launch $id: $@";
        return (undef,'launch_failed','Could not start application');
    }
    my $record={launch_id=>$launch_id,id=>$id,pid=>0+$process->pid};
    $self->{children}{$launch_id}={process=>$process,record=>$record};
    return ({%$record},undef,undef);
}

sub _exit ($self,$id,$p) {
    my $child=delete $self->{children}{$id} or return;
    return unless $self->{active};
    $self->{on_event}->($self,{%{$child->{record}},status=>'exited',
        exit_code=>$p->exit_code,signal=>$p->term_signal});
}

sub _error ($self,$id,$p,$error) {
    warn "Application process $id: $error\n";
    return unless $p->is_terminal;
    my $child=delete $self->{children}{$id} or return;
    return unless $self->{active};
    $self->{on_event}->($self,{%{$child->{record}},status=>'unknown',
        exit_code=>undef,signal=>undef});
}

sub running ($self) {
    return [map { +{%{$self->{children}{$_}{record}}} }
        sort {$a<=>$b} keys %{$self->{children}}];
}
sub close ($self) {
    $self->{active}=0;
    # Linux::Event retains running Process objects and reaps them while
    # the loop is running. Do not signal desktop applications on close.
    $self->{children}={};
    delete $self->{catalog};
    delete $self->{loop};
}
sub DESTROY ($self) { local $@; eval { $self->close } }
1;
__END__

=head1 NAME

PXDE::Service::Launcher - Start and track desktop applications

=head1 DESCRIPTION

Internal service component. It starts visible applications by desktop ID
using PXDE::DesktopEntry. Linux::Event tracks and reaps direct child
processes. There is no shell between the service and the command.

The service uses its own environment and the working directory from the
desktop entry. Standard input, output and error use /dev/null, so a
client or service exit cannot close a pipe used for application output.
D-Bus activation is not implemented; Exec fallback is enabled.

=head1 METHODS

=head2 new(loop => $loop, catalog => $catalog, terminal => $argv, on_event => $callback)

Create the launcher. The optional terminal command is an array of
arguments set by the service operator, not by clients.

=head2 launch($desktop_id, $options = {})

Start a visible application. Options may contain files (absolute local
paths), urls, or action (a desktop action ID). Supply files or URLs,
not both. Each list may contain up to 64 items.

Returns a list of three values: a record on success, then an error code
and message on failure. The record contains id, launch_id and pid.
The launch ID is unique during this service run. At most 256 direct
children are tracked. A successful launch means the process started,
not that a window opened.

=head2 running

Return records for direct children that have not yet exited. This
does not list every running desktop application.

=head2 close

Stop accepting launches and reporting exits. Running applications are
not killed. Linux::Event continues to reap them while its loop runs.
If the service process exits, the OS handles the remaining children.

=head1 EVENTS

The callback receives the component and a record with status (exited
or unknown), exit_code and signal in addition to the launch record.
A desktop app may hand work to another process and exit normally.
An exit event is not proof that all of its windows closed.

=cut
