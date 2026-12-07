package PXDE::Launcher::Remote;
use v5.36;
use Scalar::Util qw(weaken);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

sub new ($class,%opts) {
    my $loop=delete($opts{loop}) // die "loop is required\n";
    my $dir=delete $opts{runtime_dir};
    die "Unknown option: $_\n" for keys %opts;
    require PXDE::Service::Client;
    my $self=bless {loop=>$loop,state=>'loading',entries=>[],categories=>[],
        paths=>{},generation=>0,loading=>0},$class;
    my $weak=$self; weaken($weak);
    $self->{client}=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
        on_ready=>sub ($c) {
            return unless $weak;
            $c->subscribe('applications.changed',sub ($c,$r) {
                return unless $weak;
                return $weak->_fail($r->{error}) unless $r->{status} eq 'ok';
                $c->subscribe('icons.changed',sub ($c,$r) {
                    return unless $weak;
                    return $weak->_fail($r->{error}) unless $r->{status} eq 'ok';
                    $weak->{subscribed}=1;
                    $weak->_reload;
                });
            });
        },
        on_event=>sub ($c,$e) {
            return unless $weak && $e->{topic}=~/\A(?:applications|icons)\.changed\z/;
            ++$weak->{generation};
            $weak->_reload if $weak->{subscribed};
        },
        on_error=>sub ($c,$e) { $weak->_fail($e) if $weak },
        on_close=>sub ($c) { $weak->_fail('Service connection closed') if $weak });
    return $self;
}
sub loop ($self) { $self->{loop} }
sub state ($self) { $self->{state} }
sub error ($self) { $self->{error} }
sub theme ($self) { $self->{theme} }
sub is_remote ($self) { 1 }
sub wait_ready ($self,$timeout=15) {
    my $end=clock_gettime(CLOCK_MONOTONIC)+$timeout;
    while ($self->{state} eq 'loading') {
        if (clock_gettime(CLOCK_MONOTONIC)>=$end) {
            $self->_fail('Timed out loading service catalog'); last;
        }
        $self->{loop}->run_once(50);
    }
    die(($self->{error}//'Service unavailable')."\n") unless $self->{state} eq 'ready';
    return $self;
}
sub _fail ($self,$error) {
    return if $self->{state} eq 'closed' || $self->{state} eq 'failed';
    $self->{state}='failed';
    $self->{error}=$error // 'Service request failed';
    $self->{loading}=0;
    $self->{on_change}->() if $self->{on_change};
}
sub _reload ($self) {
    return if !$self->{subscribed} || $self->{loading} || $self->{state} eq 'closed' || $self->{state} eq 'failed';
    $self->{loading}=1;
    my $job={generation=>$self->{generation},entries=>[],paths=>{}};
    $self->_page($job,0);
}
sub _restart ($self) { $self->{loading}=0; $self->_reload }
sub _valid ($self,$job,$reply) {
    return 0 if $self->{state} eq 'closed' || $self->{state} eq 'failed';
    if ($reply->{status} ne 'ok') { $self->_fail($reply->{error}); return 0 }
    if ($job->{generation}!=$self->{generation}) { $self->_restart; return 0 }
    return 1;
}
sub _page ($self,$job,$offset) {
    my $weak=$self; weaken($weak);
    $self->{client}->applications('','',$offset,256,sub ($c,$r) {
        return unless $weak && $weak->_valid($job,$r);
        my $v=$r->{value};
        return $weak->_fail('Application catalog is not live') unless $v->{live};
        $job->{revision}//=$v->{revision};
        return $weak->_restart if $job->{revision}!=$v->{revision};
        push @{$job->{entries}},@{$v->{applications}};
        my $next=@{$job->{entries}};
        return $weak->_fail('Invalid application page') if $next<$v->{total} && $next==$offset;
        return $weak->_page($job,$next) if $next<$v->{total};
        $weak->_categories($job);
    });
}
sub _categories ($self,$job) {
    my $weak=$self; weaken($weak);
    $self->{client}->categories(sub ($c,$r) {
        return unless $weak && $weak->_valid($job,$r);
        my $v=$r->{value};
        return $weak->_fail('Application catalog is not live') unless $v->{live};
        return $weak->_restart if $v->{revision}!=$job->{revision};
        $job->{categories}=$v->{categories};
        my %seen;
        $job->{names}=[grep {defined($_) && length($_) && !$seen{$_}++}
            map {$_->{icon}} @{$job->{entries}}];
        $weak->_icons($job);
    });
}
sub _icons ($self,$job) {
    my @names=splice @{$job->{names}},0,256;
    my $weak=$self; weaken($weak);
    $self->{client}->icons(\@names,sub ($c,$r) {
        return unless $weak && $weak->_valid($job,$r);
        my $v=$r->{value};
        return $weak->_fail('Icon monitor is not live') unless $v->{live};
        $job->{icon_revision}//=$v->{revision};
        return $weak->_restart if $job->{icon_revision}!=$v->{revision};
        @{$job->{paths}}{keys %{$v->{paths}}}=values %{$v->{paths}};
        $job->{theme}=$v->{theme};
        return $weak->_icons($job) if @{$job->{names}};
        $weak->{entries}=[map {bless $_,'PXDE::Launcher::Remote::Entry'} @{$job->{entries}}];
        $weak->{categories}=$job->{categories};
        $weak->{paths}=$job->{paths};
        $weak->{theme}=$job->{theme};
        $weak->{state}='ready';
        $weak->{loading}=0;
        $weak->{on_change}->() if $weak->{on_change};
    });
}
sub categories ($self) { @{$self->{categories}} }
sub applications ($self,%opt) {
    my $query=delete($opt{query})//'';
    my $category=delete($opt{category})//'';
    die "Unknown search options\n" if %opt;
    my @words=grep {length} split /\s+/,fc($query);
    return grep {
        my $e=$_;
        my $text=fc join ' ',grep {defined} ($e->name,$e->{generic_name},
            $e->comment,@{$e->{keywords}},@{$e->{categories}});
        (!length($category) || grep {$_ eq $category} @{$e->{groups}})
            && !(grep {index($text,$_)<0} @words)
    } @{$self->{entries}};
}
sub icon_path ($self,$entry) {
    my $name=$entry->icon;
    return defined($name) ? $self->{paths}{$name} : undef;
}
sub icon_paths ($self,$entries) { [map {scalar $self->icon_path($_)} @$entries] }
sub watch ($self,$cb) { $self->{on_change}=$cb }
sub unwatch ($self) { delete $self->{on_change} }
sub refresh ($self) { ++$self->{generation}; $self->_reload }
sub launch_async ($self,$id,$cb) {
    die "Service is not ready\n" unless $self->{state} eq 'ready' && !$self->{loading};
    $self->{client}->launch($id,{},sub ($c,$r) { $cb->($r) });
}
sub close ($self) {
    $self->{state}='closed';
    $self->unwatch;
    $self->{client}->close if $self->{client};
}
sub DESTROY ($self) { local $@; eval {$self->close} }

package PXDE::Launcher::Remote::Entry;
use v5.36;
sub id ($self) { $self->{id} }
sub name ($self) { $self->{name} }
sub comment ($self) { $self->{comment} }
sub icon ($self) { $self->{icon} }
1;
__END__

=head1 NAME

PXDE::Launcher::Remote - Launcher data from PXDE::Service

=head1 DESCRIPTION

Get application records and icon paths from the running service. Search
and filter a local copy so typing does not need an IPC request. Reload
the copy when a service change event arrives.

=head1 METHODS

=head2 new(loop => $loop, runtime_dir => $dir)

Connect asynchronously. Requires PXDE::Service. The runtime directory
defaults to XDG_RUNTIME_DIR.

=head2 wait_ready($timeout = 15)

Drive the loop until the first list is ready. Use only at startup,
not inside an event callback.

=head2 state, error, theme, loop

Report connection state, last error, theme and loop.

=head2 applications, categories, icon_path, icon_paths

Read the cached list and icon paths. Use the same filter options as
PXDE::Launcher.

=head2 watch($callback), unwatch, refresh

Set or clear a change callback or request fresh data asynchronously.

=head2 launch_async($id, $callback)

Ask the service to launch an application. The callback receives the
reply. Do not automatically retry an unknown result.

=head2 close

Close IPC without stopping launched apps.

=cut
