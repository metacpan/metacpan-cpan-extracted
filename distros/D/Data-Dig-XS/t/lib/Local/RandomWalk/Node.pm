package Local::RandomWalk::Node;

# An object for random walks: accessors for the values it holds, and methods
# that do what a walk has to survive. Each logs that it ran, and so does its
# destruction, so walks can be compared by what ran and in which order

use strict;
use warnings;

use Carp qw(croak longmess);

use Data::Dig ();

use Local::RandomWalk::TiedScalar;

use constant KIND => 'node';    ## no critic (ProhibitConstantPragma) a constant as a method

my @FIELD_NAMES = qw(first second third);

# Those that return the node, so a walk can go on from it
my @VISITOR_NAMES        = qw(frees_start frees_steps changes_steps);
my @RETURNS_ITSELF_NAMES = ( @VISITOR_NAMES, qw(itself sets_error eval_fails traces warns) );

my @OTHER_NAMES = qw(
    KIND
    context
    croaks
    error_seen
    fails
    fails_with_object
    list
    new_node
    nested_walk
    nothing
    takes_first
    tied_value
);

my %visitor_named;
my @events;

sub FIELD_NAMES {
    return @FIELD_NAMES;
}

sub METHOD_NAMES {
    return ( @FIELD_NAMES, @RETURNS_ITSELF_NAMES, @OTHER_NAMES );
}

# Code of the caller's, to run in the methods named for it
sub set_visitors {
    my ( $class, %visitors ) = @_;

    %visitor_named = %visitors;

    return;
}

# What has run since the last call, on nodes whose label starts with the walk's
# number. Carp can hold what an earlier walk was given until its next error
sub take_events {
    my ( $class, $walk_number ) = @_;

    my @taken = grep {/\Awalk [ ] $walk_number [ ]/x} @events;
    @events = ();

    return @taken;
}

sub new {
    my ( $class, $label, %fields ) = @_;

    # A step can call it with no label
    return bless { label => defined $label ? $label : 'unlabeled', %fields }, $class;
}

for my $name (@FIELD_NAMES) {
    no strict 'refs';    ## no critic (ProhibitNoStrict) one accessor per field
    *{$name} = sub {
        my ($self) = @_;

        $self->log_event($name);

        return $self->{$name};
    };
}

for my $name (@VISITOR_NAMES) {
    no strict 'refs';    ## no critic (ProhibitNoStrict) one method per visitor
    *{$name} = sub {
        my ($self) = @_;

        $self->log_event($name);
        $visitor_named{$name}->();

        return $self;
    };
}

# Declared, with no body
sub declared;

sub log_event {
    my ( $self, $event ) = @_;

    push @events, ref $self ? "$self->{label} $event" : "$self $event";

    return;
}

sub returns_itself {
    my ( $self, $name ) = @_;

    my $returns_itself = grep { $_ eq $name } @RETURNS_ITSELF_NAMES;

    return $returns_itself;
}

sub itself {
    my ($self) = @_;

    $self->log_event('itself');

    return $self;
}

sub sets_error {
    my ($self) = @_;

    $@ = "left behind\n";    ## no critic (RequireLocalizedPunctuationVars) what it is for

    return $self;
}

sub eval_fails {
    my ($self) = @_;

    my $lived = eval { die "an inner error\n" };

    return $self;
}

sub warns {
    my ($self) = @_;

    warn "a warning\n";

    return $self;
}

# Copies the arguments of every call it can see, even those freed since. The
# trace differs, as the calls do
sub traces {
    my ($self) = @_;

    my $trace = longmess('a trace');

    return $self;
}

sub error_seen {
    return $@;
}

sub fails {
    my ($self) = @_;

    $self->log_event('fails');

    die "failed in a method\n";
}

sub fails_with_object {
    die { code => 500 };
}

sub croaks {
    croak 'croaked in a method';
}

sub context {
    return wantarray ? 'list' : defined wantarray ? 'scalar' : 'void';
}

sub list {
    my ($self) = @_;

    $self->log_event( 'list, in context ' . context() );

    my @list = ( 1, undef, $self );

    return @list;
}

sub nothing {
    return;
}

# Held by nothing but the walk
sub new_node {
    my ($self) = @_;

    return ref $self ? Local::RandomWalk::Node->new( "$self->{label} new", first => $self->{first} ) : undef;
}

# No longer held by the node
sub takes_first {
    my ($self) = @_;

    return ref $self ? delete $self->{first} : undef;
}

sub tied_value {
    tie my $tied, 'Local::RandomWalk::TiedScalar', 'tied';    ## no critic (ProhibitTies) reading it runs code

    return $tied;
}

sub nested_walk {
    my ($self) = @_;

    return Data::Dig::dig( $self, qw(itself first itself) );
}

sub DESTROY {
    my ($self) = @_;

    $self->log_event('destroyed');

    return;
}

1;
