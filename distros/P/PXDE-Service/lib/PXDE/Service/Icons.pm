package PXDE::Service::Icons;
use v5.36;
use PXDE::IconTheme 0.002;
use Scalar::Util qw(weaken);
use JSON::PP ();

use constant MAX_NAMES => 4096;

sub _name ($name) {
    return defined($name) && !ref($name) && length($name)
        && length($name)<=1024 && $name !~ /\0/;
}
sub new ($class,%args) {
    my $loop=delete($args{loop}) // die "loop is required\n";
    my $options=delete($args{options}) // {};
    my $size=delete($args{size}) // 32;
    my $names=delete($args{names}) // [];
    my $change=delete($args{on_change}) // sub {};
    die "Unknown option: $_\n" for keys %args;
    die "Invalid icon options\n" unless ref($options) eq 'HASH';
    die "Invalid icon size\n" unless defined($size) && !ref($size)
        && $size =~ /\A[1-9][0-9]{0,2}\z/ && $size<=512;
    die "Invalid callback\n" unless ref($change) eq 'CODE';
    my $theme=PXDE::IconTheme->new(%$options,formats=>[qw(png svg)]);
    my $self=bless {theme=>$theme,size=>0+$size,cache=>{},names=>[],
        revision=>1,live=>1,on_change=>$change},$class;
    my $weak=$self; weaken($weak);
    $theme->watch(loop=>$loop,
        on_change=>sub ($t) { $weak->_invalidate if $weak },
        on_error=>sub ($m,$e) { $weak->_failed($e) if $weak });
    $self->{names}=_catalog_names($names);
    $self->_warm;
    return $self;
}

sub _catalog_names ($names) {
    die "Invalid catalog icon names\n" unless ref($names) eq 'ARRAY';
    my %seen;
    my @names=sort grep { _name($_) && substr($_,0,1) ne '/' && !$seen{$_}++ } @$names;
    splice @names,MAX_NAMES if @names>MAX_NAMES;
    return \@names;
}
sub _resolve ($self,$names) {
    return {} unless @$names;
    my $t=$self->{theme};
    return $t->lookup_many($names,size=>$self->{size});
}
sub _fill ($self,$names) {
    my $found=$self->_resolve($names);
    @{$self->{cache}}{keys %$found}=values %$found;
}
sub _warm ($self) {
    $self->_fill($self->{names});
}
sub _info ($self) {
    return (theme=>$self->{theme}->theme,size=>$self->{size},
        revision=>$self->{revision},live=>$self->{live} ? JSON::PP::true : JSON::PP::false);
}
sub info ($self) {
    return {$self->_info,cached=>scalar(keys %{$self->{cache}})};
}
sub _notify ($self) {
    ++$self->{revision};
    $self->{on_change}->($self,$self->info);
}
sub _invalidate ($self) {
    return unless $self->{live};
    $self->{cache}={};
    # The IconTheme monitor has already invalidated the underlying resolver.
    my $ok=eval { $self->_warm; 1 };
    unless ($ok) { $self->_failed($@); return }
    $self->_notify;
}
sub _failed ($self,$error) {
    return unless $self->{live};
    $self->{live}=0;
    $self->{cache}={};
    $self->{theme}->unwatch;
    warn "Icon monitor: $error\n";
    $self->_notify;
}
sub update_names ($self,$names) {
    my $new=_catalog_names($names);
    return if join("\0",@$new) eq join("\0",@{$self->{names}});
    $self->{names}=$new;
    return unless $self->{live};
    # Reset both caches so removed applications do not accumulate forever.
    $self->{theme}->invalidate;
    $self->_invalidate;
}
sub lookup ($self,$names) {
    die "Invalid icon names\n" unless ref($names) eq 'ARRAY' && @$names<=256
        && !grep { !_name($_) } @$names;
    my %seen;
    my @unique=grep { !$seen{$_}++ } @$names;
    my @absolute=grep { substr($_,0,1) eq '/' } @unique;
    my @named=grep { substr($_,0,1) ne '/' } @unique;
    my @missing=grep { !exists $self->{cache}{$_} } @named;
    # Keep a fixed-size cache, including negative results. On capacity
    # exhaustion clear both caches rather than growing them without bound.
    if (!$self->{live} || keys(%{$self->{cache}})+@missing>MAX_NAMES) {
        $self->{theme}->invalidate;
        $self->{cache}={};
        @missing=@named;
    }
    $self->_fill(\@missing);
    my $direct=$self->_resolve(\@absolute);
    my %paths=(map { $_=>$self->{cache}{$_} } @named);
    @paths{keys %$direct}=values %$direct;
    return {$self->_info,paths=>\%paths};
}
sub close ($self) {
    return unless $self->{theme};
    $self->{live}=0;
    $self->{theme}->unwatch;
    delete $self->{theme};
    $self->{cache}={};
}
sub DESTROY ($self) { local $@; eval { $self->close } }
1;
__END__

=head1 NAME

PXDE::Service::Icons - Shared icon path cache

=head1 DESCRIPTION

Internal service component. It uses PXDE::IconTheme to find icon files
and watch the theme directories. It warms the cache with icon names from
the application catalog. It stores paths, not image data. Both hits and
misses are cached, with a limit of 4096 names.

One theme and one icon size are used per service. PNG and SVG are
supported. A change clears both caches, warms application icon paths
again, and sends a new revision to clients.

Absolute icon filenames are checked when requested, not cached or
watched by this component. If the monitor fails, live is false and
requests use a fresh lookup rather than trusting the old cache.

=head1 METHODS

=head2 new(loop => $loop, options => {}, size => 32, names => [], on_change => $callback)

Start monitoring and warm the cache. Options are passed to PXDE::IconTheme.
The callback receives the component and its info object after a change.

=head2 info

Return theme, size, revision, live and the number of cached names.

=head2 lookup($names)

Resolve up to 256 icon names. Return theme, size, revision, live and
a paths object mapping each requested name to a path or undef.

=head2 update_names($names)

Update the names to warm from the application catalog.

=head2 close

Stop file monitoring and clear the cache.

=cut
