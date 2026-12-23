package Local::NamedArgs;

use strict;
use warnings;

use Carp qw(confess);

# Unpacks a test case or a helper's named arguments, one name per call, then
# confesses on any name left over.  Works on a copy: the case isn't changed.
#
#     my $args           = Local::NamedArgs->new(%$case);
#     my $test_name      = $args->get_r('test_name');
#     my $options        = $args->get_o( 'options', [] );
#     my $expected_error = $args->get_o('expected_error');
#     $args->done;
#
# Warns when the object goes away without done, so a forgotten done can't
# hide unrecognized names.

sub new {
    my ( $class, %pairs ) = @_;

    my ( undef, $file, $line ) = caller;

    my %named_args = (
        pairs      => \%pairs,
        created_at => "$file line $line",
    );

    return bless \%named_args, $class;
}

# Value of a name that must be given, even as undef
sub get_r {
    my ( $self, $name ) = @_;

    if ( !exists $self->{pairs}{$name} ) {
        $self->{is_abandoned} = 1;    # No DESTROY warning to bury this error
        confess "$name is required";
    }

    my $required_value = delete $self->{pairs}{$name};

    return $required_value;
}

# Value of a name, or the default when it isn't given
sub get_o {
    my ( $self, $name, $default ) = @_;

    my $optional_value
        = exists $self->{pairs}{$name}
        ? delete $self->{pairs}{$name}
        : $default;

    return $optional_value;
}

sub done {
    my ($self) = @_;

    $self->{is_done} = 1;

    if ( my @unrecognized = sort keys %{ $self->{pairs} } ) {
        confess "Unrecognized keys: @unrecognized";
    }

    return;
}

sub DESTROY {
    my ($self) = @_;

    return if $self->{is_done} || $self->{is_abandoned};

    warn "Local::NamedArgs created at $self->{created_at} was never checked with done\n";

    return;
}

1;
