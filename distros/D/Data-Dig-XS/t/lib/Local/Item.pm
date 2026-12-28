package Local::Item;

# An object to walk, with accessors for its fields, and methods that do what
# could upset a walk in C

use strict;
use warnings;

use constant KIND => 'item';    ## no critic (ProhibitConstantPragma) a constant as a method

sub new {
    my ( $class, %fields ) = @_;

    return bless {%fields}, $class;
}

for my $field (qw(name next data parent)) {
    no strict 'refs';    ## no critic (ProhibitNoStrict) one accessor per field
    *{$field} = sub {
        my ($self) = @_;

        return $self->{$field};
    };
}

sub itself {
    my ($self) = @_;

    return $self;
}

sub numbers {
    my ($self) = @_;

    return @{ $self->{numbers} };
}

# Runs the test's code in the middle of a walk
sub visit {
    my ($self) = @_;

    $self->{on_visit}->();

    return $self;
}

# Walks from inside a walk, levels_left deep
sub nested_walk {
    my ($self) = @_;

    no warnings 'recursion';

    return 'the bottom' if !$self->{levels_left}--;

    return $self->{function}->( $self, qw(itself nested_walk) );
}

# The loop is the caller's, outside the walk
sub leave_by_last {    ## no critic (RequireFinalReturn) it never returns
    no warnings 'exiting';
    last ITEM;
}

sub leave_by_next {    ## no critic (RequireFinalReturn) it never returns
    no warnings 'exiting';
    next ITEM;
}

sub fail {
    die "failed in a method\n";
}

sub error_seen {
    return $@;
}

# Leaves $@ set, as code that forgets to localize it does
sub eval_fails {
    my ($self) = @_;

    my $lived = eval { die "an inner error\n" };

    return $self;
}

# Held by nothing but the walk
sub new_item {
    my ($self) = @_;

    return Local::Item->new( name => 'new', parent => $self, events => $self->{events} );
}

sub note_event {
    my ($self) = @_;

    push @{ $self->{events} }, 'later method';

    return;
}

sub DESTROY {
    my ($self) = @_;

    if ( $self->{events} ) {
        push @{ $self->{events} }, "destroyed $self->{name}";
    }

    return;
}

1;
