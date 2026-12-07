package PXDE::Service::Catalog;
use v5.36;
use PXDE::DesktopEntry::Catalog 0.001;
use Scalar::Util qw(weaken);
use JSON::PP ();

my @categories = (
    [AudioVideo=>'Multimedia'], [Development=>'Development'],
    [Education=>'Education'], [Game=>'Games'], [Graphics=>'Graphics'],
    [Network=>'Internet'], [Office=>'Office'], [Science=>'Science'],
    [Settings=>'Settings'], [System=>'System'], [Utility=>'Accessories'],
    [Other=>'Other'],
);
my %labels = map { @$_ } @categories;

sub new ($class,%args) {
    my $loop = delete($args{loop}) // die "loop is required\n";
    my $options = delete($args{options}) // {};
    my $change = delete($args{on_change}) // sub {};
    die "Unknown option: $_\n" for keys %args;
    die "options must be a hash reference\n" unless ref($options) eq 'HASH';
    die "on_change must be a code reference\n" unless ref($change) eq 'CODE';
    my $catalog = PXDE::DesktopEntry::Catalog->new(%$options);
    my $self = bless { catalog=>$catalog, revision=>1, live=>1, on_change=>$change },$class;
    my $weak = $self;
    weaken($weak);
    $catalog->watch(loop=>$loop,
        on_change=>sub ($c,$changes) { $weak->_changed($changes) if $weak },
        on_error=>sub ($m,$error) { $weak->_failed($error) if $weak });
    # Monitor startup may have changed the catalog while adding watches.
    $self->_rebuild;
    return $self;
}

sub _groups ($entry) {
    my %has = map { $_=>1 } $entry->categories;
    $has{AudioVideo} = 1 if $has{Audio} || $has{Video};
    my @groups = grep { $_ ne 'Other' && $has{$_} } map { $_->[0] } @categories;
    return @groups ? @groups : ('Other');
}

sub _rebuild ($self) {
    my (@records,%used);
    for my $e ($self->{catalog}->applications) {
        my @groups = _groups($e);
        $used{$_}=1 for @groups;
        my $record = {
            id=>$e->id, name=>$e->name, generic_name=>$e->generic_name,
            comment=>$e->comment, icon=>$e->icon,
            categories=>[$e->categories], groups=>\@groups,
            keywords=>[$e->keywords], terminal=>$e->terminal ? JSON::PP::true : JSON::PP::false,
        };
        my $text = fc join ' ', grep { defined } ($e->name,$e->generic_name,
            $e->comment,$e->keywords,$e->categories);
        push @records, {record=>$record,search=>$text,sort=>fc($e->name)};
    }
    @records = sort { $a->{sort} cmp $b->{sort} || $a->{record}{id} cmp $b->{record}{id} } @records;
    $self->{records}=\@records;
    $self->{categories}=[map { +{id=>$_->[0],label=>$_->[1]} } grep { $used{$_->[0]} } @categories];
}

sub _changed ($self,$changes) {
    $self->_rebuild;
    ++$self->{revision};
    $self->{on_change}->($self,{%$changes,revision=>$self->{revision},live=>JSON::PP::true});
}

sub _failed ($self,$error) {
    $self->{live}=0;
    ++$self->{revision};
    warn "Desktop catalog monitor: $error\n";
    $self->{on_change}->($self,{added=>[],removed=>[],updated=>[],
        revision=>$self->{revision},live=>JSON::PP::false});
}

sub _state ($self) { (revision=>$self->{revision},live=>$self->{live} ? JSON::PP::true : JSON::PP::false) }
sub visible_entry ($self,$id) {
    my $catalog=$self->{catalog} or return;
    # Use current visibility checks before launching, not just the
    # cached display list. This also checks TryExec again.
    my $entry=$catalog->entry($id);
    return $entry && $catalog->visible($entry) ? $entry : undef;
}
sub icon_names ($self) {
    my %seen;
    return grep { defined($_) && length($_) && !$seen{$_}++ }
        map { $_->{record}{icon} } @{$self->{records}};
}
sub categories ($self) { return {$self->_state,categories=>$self->{categories}} }

sub applications ($self,$query='',$category='',$offset=0,$limit=256) {
    die "Invalid query\n" unless defined($query) && !ref($query) && length($query)<=1024;
    die "Invalid category\n" unless defined($category) && !ref($category)
        && ($category eq '' || exists $labels{$category});
    die "Invalid offset\n" unless defined($offset) && !ref($offset)
        && $offset =~ /\A(?:0|[1-9][0-9]{0,9})\z/ && $offset<=0x7fffffff;
    die "Invalid limit\n" unless defined($limit) && !ref($limit)
        && $limit =~ /\A[1-9][0-9]{0,2}\z/ && $limit<=256;
    my @words=grep {length} split /\s+/,fc($query);
    my @matching=grep {
        my $row=$_;
        (!length($category) || grep {$_ eq $category} @{$row->{record}{groups}})
            && !(grep {index($row->{search},$_)<0} @words)
    } @{$self->{records}};
    my $total=scalar @matching;
    my $end=$offset+$limit-1;
    $end=$total-1 if $end >= $total;
    my @page=$offset<$total ? map {$_->{record}} @matching[$offset..$end] : ();
    return {$self->_state,total=>$total,offset=>0+$offset,applications=>\@page};
}

sub close ($self) {
    if (my $c=delete $self->{catalog}) { $c->unwatch }
    $self->{live}=0;
}
sub DESTROY ($self) { local $@; eval { $self->close } }

1;
__END__

=head1 NAME

PXDE::Service::Catalog - Shared application catalog

=head1 DESCRIPTION

Internal service component. It uses PXDE::DesktopEntry to find visible
applications and watch for file changes. It builds a sorted list and
search text in memory. Requests use this list without reading desktop
files or checking executables again.

=head1 METHODS

=head2 new(loop => $loop, options => {}, on_change => $callback)

Load the catalog and start file monitoring. Options are passed to
PXDE::DesktopEntry::Catalog. The callback receives the component and a
change object with added, removed and updated desktop IDs, a revision
number and a live flag.

=head2 applications($query = '', $category = '', $offset = 0, $limit = 256)

Return matching applications sorted by name and desktop ID. Search
matches all words, ignoring case. Category is a main menu category ID
or an empty string. Offset starts at zero. Limit is 1 to 256.

The result contains applications, total, offset, revision and live.
Each application has id, name, generic_name, comment, icon, categories,
groups, keywords and terminal. Groups are the main menu categories.
Treat returned data as read-only.

=head2 visible_entry($id)

Return a desktop entry if it is currently visible. Used internally to launch it.

=head2 icon_names

Return the unique icon names from visible applications.

=head2 categories

Return the categories currently in use, along with revision and live.

=head2 close

Stop watching desktop files. If watching fails, live becomes false and
a change event is sent. The last known list remains available.

=cut
